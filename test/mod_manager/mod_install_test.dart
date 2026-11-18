import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:trios/compression/archive.dart';
import 'package:trios/mod_manager/batch_installation/batch_installation.dart';
import 'package:trios/mod_manager/batch_installation/batch_pre_scanner.dart';
import 'package:trios/mod_manager/mod_install_source.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/models/mod_info.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/models/version.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/constants.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:trios/trios/settings/settings.dart';

import '../riverpod_test_helpers.dart';
import '../save_archiver/seven_zip_for_tests.dart';

/// How long one install took, split by the step names the app shows.
class _InstallRun {
  final List<String> steps = [];
  final List<Directory> installedFolders = [];
  int lastProgressDone = 0;
  int lastProgressTotal = 0;
  Duration scanning = Duration.zero;
  Duration extracting = Duration.zero;
  Duration movingIntoPlace = Duration.zero;
  Duration total = Duration.zero;
}

/// Stands in for the real settings notifier so nothing touches the settings
/// file on disk.
class _FakeSettings extends AppSettingNotifier {
  _FakeSettings(this.initial);

  final Settings initial;

  @override
  Settings build() => initial;
}

/// Installs everything from [_real], then reports one file as missing, the
/// way the real source does when a file doesn't arrive.
class _SourceWithMissingFile extends ModInstallSource {
  _SourceWithMissingFile(this._real);

  final ModInstallSource _real;

  @override
  FileSystemEntity get entity => _real.entity;

  @override
  Future<List<String>> listFilePaths(ArchiveInterface archive) =>
      _real.listFilePaths(archive);

  @override
  Future<List<SourcedFile>> getActualFiles(
    List<String> filePaths,
    ArchiveInterface archive,
  ) => _real.getActualFiles(filePaths, archive);

  @override
  Future<List<SourcedFile>> createFilesAtDestination(
    String destinationPath,
    ArchiveInterface archive, {
    bool Function(String path)? fileFilter,
    String Function(String path)? pathTransform,
    bool Function(Object ex, StackTrace? st)? onError,
    void Function(int completed, int total)? onProgress,
    void Function(String phase)? onPhaseChanged,
  }) async {
    final files = await _real.createFilesAtDestination(
      destinationPath,
      archive,
      fileFilter: fileFilter,
      pathTransform: pathTransform,
      onError: onError,
      onProgress: onProgress,
      onPhaseChanged: onPhaseChanged,
    );
    onError?.call(ModInstallValidationException([File('missing.txt')]), null);
    return files;
  }
}

/// Installs mods from real archives with the bundled 7-Zip, and compares the
/// time against unzipping the same archive straight into a folder.
void main() {
  final sevenZip = sevenZipFromRepo();
  if (sevenZip == null) {
    return;
  }

  setUpAll(() {
    // The settings manager works out where its file is when it is created,
    // so point it at a throwaway folder, not the user's real settings.
    Constants.configDataFolderPath = Directory.systemTemp.createTempSync(
      'trios_install_test_settings_',
    );
  });

  late Directory root;
  late Directory modsFolder;
  var nextId = 0;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('trios_install_test_');
    modsFolder = Directory(p.join(root.path, 'mods'));
    await modsFolder.create();
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  /// A container with its game and mods folders under [root] and its settings
  /// in memory, so nothing touches the real settings or mods.
  ProviderContainer appFor(
    Settings settings, {
    List<String> enabledModIds = const [],
  }) {
    final coreFolder = Directory(p.join(root.path, 'starsector-core'))
      ..createSync();
    final app = createTestContainer(
      overrides: [
        appSettings.overrideWith(() => _FakeSettings(settings)),
        archiveProvider.overrideWith((ref) async => sevenZip),
        AppState.gameFolder.overrideWith((ref) => Future.value(root)),
        AppState.modsFolder.overrideWith((ref) => Future.value(modsFolder)),
        AppState.gameCoreFolder.overrideWith((ref) => Future.value(coreFolder)),
        AppState.enabledModIds.overrideWith((ref) async => enabledModIds),
      ],
    );
    // Runs before the container is disposed. Lets the mods-folder watcher's
    // debounce (250 ms) fire while the container is still alive.
    addTearDown(() => Future.delayed(const Duration(milliseconds: 400)));
    return app;
  }

  /// [appFor], once it has read the mods folder for the first time.
  Future<ProviderContainer> startApp(
    Settings settings, {
    List<String> enabledModIds = const [],
  }) async {
    final app = appFor(settings, enabledModIds: enabledModIds);
    await app.read(archiveProvider.future);
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!app.read(AppState.modVariants.notifier).hasScannedModsFolder ||
        !app.read(AppState.enabledModIds).hasValue) {
      app.read(AppState.modVariants);
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for the first read of the mods folder');
      }
      await Future.delayed(const Duration(milliseconds: 25));
    }
    return app;
  }

  String modInfoJson(String id) =>
      '{"id": "$id", "name": "$id", "version": "1.0.0", "gameVersion": "0.98a"}';

  /// Writes [files] (path inside the archive -> content) to a folder and
  /// packs that folder's contents into an archive named [archiveName].
  Future<File> makeArchive(
    String archiveName,
    Map<String, List<int>> files, {
    List<String> emptyFolders = const [],
    List<String> extraArgs = const ['-mx1'],
  }) async {
    final staging = Directory(p.join(root.path, 'staging_${nextId++}'));
    for (final entry in files.entries) {
      final file = File(p.join(staging.path, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(entry.value);
    }
    for (final folder in emptyFolders) {
      Directory(p.join(staging.path, folder)).createSync(recursive: true);
    }

    final archiveFile = File(p.join(root.path, archiveName));
    // The trailing "*" stores the folder's contents at the archive root.
    // "-mx1" is the fastest compression level; these tests don't measure it.
    await sevenZip.createArchive(archiveFile, [
      File(p.join(staging.path, '*')),
    ], extraArgs: extraArgs);
    await staging.delete(recursive: true);
    return archiveFile;
  }

  /// Installs every mod in [archiveFile] into [modsFolder], the way the batch
  /// installer does: scan for `mod_info.json`, then extract each mod's folder
  /// under a new folder name.
  ///
  /// The file filter and path transform are copied from
  /// `ModManagerNotifier.installMod`. That method can't be called here because
  /// it needs the app's settings and mod list.
  ///
  /// [folderName] is the folder each mod goes into. Without it, the folder is
  /// named after the mod's id.
  Future<_InstallRun> install(File archiveFile, {String? folderName}) async {
    final run = _InstallRun();
    final totalWatch = Stopwatch()..start();

    final entry = BatchEntry(id: '${nextId++}', source: archiveFile);
    await BatchPreScanner(
      archive: sevenZip,
      existingVariants: [],
    ).scanArchive(entry);
    expect(entry.status, BatchEntryStatus.scanned, reason: entry.errorDetail);
    run.scanning = totalWatch.elapsed;

    for (final mod in entry.scanResult!.allModInfos) {
      final modRootInArchive = mod.extractedFile.originalFile.parent;
      final targetFolderName = folderName ?? '${mod.modInfo.id}-installed';
      final stepWatch = Stopwatch();

      await entry.installSource!.createFilesAtDestination(
        modsFolder.path,
        sevenZip,
        fileFilter: (path) => p.isWithin(modRootInArchive.path, path),
        pathTransform: (path) => p.join(
          targetFolderName,
          p.relative(path, from: modRootInArchive.path),
        ),
        onError: (e, st) => fail('Error while installing: $e'),
        onProgress: (done, total) {
          run.lastProgressDone = done;
          run.lastProgressTotal = total;
        },
        onPhaseChanged: (step) {
          if (run.steps.isNotEmpty && run.steps.last == 'Extracting') {
            run.extracting += stepWatch.elapsed;
          }
          run.steps.add(step);
          stepWatch
            ..reset()
            ..start();
        },
      );
      // An install over a folder of the same name has no moving step.
      if (run.steps.last == 'Extracting') {
        run.extracting += stepWatch.elapsed;
      } else {
        run.movingIntoPlace += stepWatch.elapsed;
      }
      run.installedFolders.add(
        Directory(p.join(modsFolder.path, targetFolderName)),
      );
    }

    run.total = totalWatch.elapsed;
    return run;
  }

  /// Every file under [folder], as "relative/path" -> content.
  Map<String, List<int>> readTree(Directory folder) => {
    for (final file in folder.listSync(recursive: true).whereType<File>())
      p.relative(file.path, from: folder.path).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };

  group('Installing a mod from an archive', () {
    test('mod inside one top-level folder', () async {
      final files = {
        'CoolMod/mod_info.json': modInfoJson('cool_mod').codeUnits,
        'CoolMod/data/hulls/ship_data.csv': 'name,id\nFoo,foo'.codeUnits,
        'CoolMod/graphics/ships/foo.png': List.generate(5000, (i) => i % 256),
        'CoolMod/jars/cool.jar': List.generate(20000, (i) => (i * 7) % 256),
      };
      final archive = await makeArchive('CoolMod.zip', files);

      final run = await install(archive);

      expect(readTree(run.installedFolders.single), {
        for (final entry in files.entries)
          entry.key.substring('CoolMod/'.length): entry.value,
      });
    });

    test('mod_info.json at the archive root', () async {
      final files = {
        'mod_info.json': modInfoJson('rootless').codeUnits,
        'data/config/settings.json': '{}'.codeUnits,
        'sounds/boom.ogg': List.generate(3000, (i) => i % 256),
      };
      final archive = await makeArchive('rootless.zip', files);

      final run = await install(archive);

      expect(readTree(run.installedFolders.single), files);
    });

    test('mod nested two folders deep', () async {
      final files = {
        'Download/CoolMod 1.0/mod_info.json': modInfoJson('nested').codeUnits,
        'Download/CoolMod 1.0/data/a.csv': 'a'.codeUnits,
        'Download/readme.txt': 'not part of the mod'.codeUnits,
      };
      final archive = await makeArchive('nested.zip', files);

      final run = await install(archive);

      expect(readTree(run.installedFolders.single), {
        'mod_info.json': files['Download/CoolMod 1.0/mod_info.json'],
        'data/a.csv': files['Download/CoolMod 1.0/data/a.csv'],
      });
    });

    test('two mods in one archive each get only their own files', () async {
      final files = {
        'ModA/mod_info.json': modInfoJson('mod_a').codeUnits,
        'ModA/data/a.csv': 'a'.codeUnits,
        'ModB/mod_info.json': modInfoJson('mod_b').codeUnits,
        'ModB/data/b.csv': 'b'.codeUnits,
      };
      final archive = await makeArchive('two_mods.zip', files);

      final run = await install(archive);

      expect(run.installedFolders, hasLength(2));
      expect(readTree(Directory(p.join(modsFolder.path, 'mod_a-installed'))), {
        'mod_info.json': files['ModA/mod_info.json'],
        'data/a.csv': files['ModA/data/a.csv'],
      });
      expect(readTree(Directory(p.join(modsFolder.path, 'mod_b-installed'))), {
        'mod_info.json': files['ModB/mod_info.json'],
        'data/b.csv': files['ModB/data/b.csv'],
      });
    });

    test('file names with spaces, brackets and accented letters', () async {
      final files = {
        'Odd Mod [v2]/mod_info.json': modInfoJson('odd').codeUnits,
        'Odd Mod [v2]/data/my file (copy).csv': 'a'.codeUnits,
        'Odd Mod [v2]/graphics/café #1.png': [1, 2, 3],
        'Odd Mod [v2]/graphics/100% done & dusted.png': [4, 5, 6],
      };
      final archive = await makeArchive('odd.zip', files);

      final run = await install(archive);

      expect(readTree(run.installedFolders.single), {
        for (final entry in files.entries)
          entry.key.substring('Odd Mod [v2]/'.length): entry.value,
      });
    });

    test('paths longer than 260 characters', () async {
      // Windows needs special handling past 260 characters, and Dart cannot
      // list folders that deep.
      final deepFolder = List.filled(12, 'a_fairly_long_folder_name').join('/');
      final files = {
        'LongMod/mod_info.json': modInfoJson('long').codeUnits,
        'LongMod/$deepFolder/file.txt': 'deep'.codeUnits,
      };
      final archive = await makeArchive('long.zip', files);

      final run = await install(archive);

      final deepFile = File(
        p.join(run.installedFolders.single.path, deepFolder, 'file.txt'),
      );
      expect(deepFile.path.length, greaterThan(260));
      expect(deepFile.readAsStringSync(), 'deep');
    });

    test('long paths into a folder that already exists', () async {
      final deepFolder = List.filled(12, 'a_fairly_long_folder_name').join('/');
      File(p.join(modsFolder.path, 'long-installed', 'notes.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
      final archive = await makeArchive('long.zip', {
        'LongMod/mod_info.json': modInfoJson('long').codeUnits,
        'LongMod/$deepFolder/file.txt': 'deep'.codeUnits,
      });

      final run = await install(archive);

      final installed = run.installedFolders.single.path;
      expect(
        File(p.join(installed, deepFolder, 'file.txt')).readAsStringSync(),
        'deep',
      );
      expect(File(p.join(installed, 'notes.txt')).readAsStringSync(), 'mine');
    });

    for (final folderName in ['-Dash Mod', '@At Mod']) {
      test('top folder named "$folderName"', () async {
        final files = {
          '$folderName/mod_info.json': modInfoJson('odd').codeUnits,
          '$folderName/data/a.csv': 'a'.codeUnits,
        };
        final archive = await makeArchive('odd.zip', files);

        final run = await install(archive);

        expect(readTree(run.installedFolders.single), {
          'mod_info.json': files['$folderName/mod_info.json'],
          'data/a.csv': files['$folderName/data/a.csv'],
        });
      });
    }

    // Windows cannot use these names. 7-Zip writes "DotMod_" in their place.
    for (final folderName in ['DotMod.', 'DotMod ', 'DotMod. .']) {
      test('top folder named "$folderName"', () async {
        final files = {
          'DotMod/mod_info.json': modInfoJson('dot').codeUnits,
          'DotMod/data/a.csv': 'a'.codeUnits,
        };
        final archive = await makeArchive('dot.zip', files);
        // A folder with such a name cannot be made on Windows to archive it,
        // so it gets the name inside the archive.
        final renamed = await Process.run(sevenZip.sevenZipExecutable.path, [
          'rn',
          archive.path,
          '--',
          'DotMod',
          folderName,
        ]);
        expect(renamed.exitCode, 0, reason: '${renamed.stderr}');

        final run = await install(archive);

        expect(readTree(run.installedFolders.single), {
          'mod_info.json': files['DotMod/mod_info.json'],
          'data/a.csv': files['DotMod/data/a.csv'],
        });
      });
    }

    test('an archive full of damaged files fails instead of hanging', () async {
      // Stored without compression, so the marker text is in the archive as
      // it is. Changing it there breaks every file's checksum.
      const marker = 'MARKERMARKERMARKER';
      final archive = await makeArchive('damaged.zip', {
        'Damaged/mod_info.json': modInfoJson('damaged').codeUnits,
        for (var i = 0; i < 200; i++)
          'Damaged/data/file_number_$i.txt': '$marker $i'.codeUnits,
      }, extraArgs: ['-mx0']);
      final bytes = archive.readAsBytesSync();
      final markerBytes = marker.codeUnits;
      for (var i = 0; i + markerBytes.length < bytes.length; i++) {
        if (Iterable<int>.generate(
          markerBytes.length,
        ).every((j) => bytes[i + j] == markerBytes[j])) {
          bytes[i] = 0x58;
        }
      }
      archive.writeAsBytesSync(bytes);

      final entry = BatchEntry(id: 'damaged', source: archive);
      await BatchPreScanner(
        archive: sevenZip,
        existingVariants: [],
      ).scanArchive(entry);
      expect(entry.status, BatchEntryStatus.scanned);

      await expectLater(
        entry.installSource!
            .createFilesAtDestination(
              modsFolder.path,
              sevenZip,
              fileFilter: (path) => p.isWithin('Damaged', path),
              pathTransform: (path) =>
                  p.join('damaged-installed', p.relative(path, from: 'Damaged')),
            )
            .timeout(
              const Duration(seconds: 30),
              onTimeout: () => fail('the install never finished'),
            ),
        throwsA(
          isA<Exception>().having(
            (e) => '$e',
            'message',
            allOf(
              contains('7z extraction failed'),
              contains('CRC Failed'),
              // The archive opens fine. Its files are what is damaged.
              isNot(contains('valid archive')),
              isNot(contains('File size')),
            ),
          ),
        ),
      );
      expect(modsFolder.listSync(), isEmpty);
    });

    test('a file that is not an archive says what it is', () async {
      Future<String?> scanError(File file) async {
        final entry = BatchEntry(id: '${nextId++}', source: file);
        await BatchPreScanner(
          archive: sevenZip,
          existingVariants: [],
        ).scanArchive(entry);
        expect(entry.status, BatchEntryStatus.failed);
        return entry.errorDetail;
      }

      final random = Random(4);
      List<int> payload(int length) =>
          List.generate(length, (_) => random.nextInt(256));

      final notAnArchive = 'The file does not appear to be a valid archive.';
      final randomBytes = File(p.join(root.path, 'random.zip'))
        ..writeAsBytesSync(payload(5000));
      final webPage = File(p.join(root.path, 'page.zip'))
        ..writeAsStringSync('<html><body>Not found</body></html>');
      final whole = await makeArchive('whole.7z', {
        'Cut/mod_info.json': modInfoJson('cut').codeUnits,
        'Cut/data/a.bin': payload(20000),
      });
      final cutOff = File(p.join(root.path, 'cut.7z'))
        ..writeAsBytesSync(whole.readAsBytesSync().sublist(0, 10000));

      expect(await scanError(randomBytes), notAnArchive);
      expect(await scanError(cutOff), contains(notAnArchive));
      expect(
        await scanError(webPage),
        allOf(
          contains('The file appears to be a web page (HTML), not an archive.'),
          isNot(contains(notAnArchive)),
        ),
      );
    });

    test('a folder 7-Zip cannot write to is not blamed on the archive', () async {
      final archive = await makeArchive('blocked.zip', {
        'Blocked/mod_info.json': modInfoJson('blocked').codeUnits,
        'Blocked/data/a.csv': 'a'.codeUnits,
      });
      // A file where the archive has a folder, so 7-Zip cannot create it.
      File(p.join(modsFolder.path, 'Blocked', 'data'))
        ..createSync(recursive: true)
        ..writeAsStringSync('in the way');

      final entry = BatchEntry(id: '${nextId++}', source: archive);
      await BatchPreScanner(
        archive: sevenZip,
        existingVariants: [],
      ).scanArchive(entry);

      await expectLater(
        entry.installSource!.createFilesAtDestination(
          modsFolder.path,
          sevenZip,
          fileFilter: (path) => p.isWithin('Blocked', path),
          pathTransform: (path) => path,
        ),
        throwsA(
          isA<Exception>().having(
            (e) => '$e',
            'message',
            allOf(
              contains('7z extraction failed'),
              isNot(contains('valid archive')),
            ),
          ),
        ),
      );
    });

    /// The ids of the mods the scan finds in [archive].
    Future<List<String>> modIdsFoundIn(File archive) async {
      final entry = BatchEntry(id: '${nextId++}', source: archive);
      await BatchPreScanner(
        archive: sevenZip,
        existingVariants: [],
      ).scanArchive(entry);
      expect(entry.status, BatchEntryStatus.scanned, reason: entry.errorDetail);
      return entry.scanResult!.allModInfos.map((it) => it.modInfo.id).toList();
    }

    test('files that only look like mod_info.json are not mods', () async {
      final archive = await makeArchive('lookalikes.zip', {
        'Real/mod_info.json': modInfoJson('real').codeUnits,
        'Real/mod_info.json.bak': modInfoJson('backup').codeUnits,
        'Real/old_mod_info.json': modInfoJson('old').codeUnits,
        'Real/docs/mod_info.json.txt': modInfoJson('text').codeUnits,
        // A folder with the name, holding some other file.
        'Real/data/mod_info.json/notes.json': modInfoJson('folder').codeUnits,
      });

      expect(await modIdsFoundIn(archive), ['real']);
    });

    test('a disabled mod is found by its disabled file name', () async {
      for (final name in [
        'mod_info.json.disabled',
        'mod_info.json.disabled-by-TriOS',
        'MOD_INFO.JSON',
      ]) {
        final archive = await makeArchive('disabled_${nextId++}.zip', {
          'Off/$name': modInfoJson('off').codeUnits,
          'Off/data/a.csv': 'a'.codeUnits,
        });

        expect(await modIdsFoundIn(archive), ['off'], reason: name);
      }
    });

    /// Scans [source] with the system temp folder pointed at an empty folder,
    /// and returns what the scan left in it.
    Future<List<String>> leftInTempFolderByScanning(
      FileSystemEntity source, {
      required BatchEntryStatus expectedStatus,
    }) async {
      final tempFolder = Directory(p.join(root.path, 'temp_${nextId++}'))
        ..createSync();
      await IOOverrides.runZoned(() async {
        final entry = BatchEntry(id: '${nextId++}', source: source);
        await BatchPreScanner(
          archive: sevenZip,
          existingVariants: [],
        ).scanArchive(entry);
        expect(entry.status, expectedStatus, reason: entry.errorDetail);
      }, getSystemTempDirectory: () => tempFolder);
      return tempFolder.listSync().map((it) => p.basename(it.path)).toList();
    }

    test('scanning an archive leaves nothing in the temp folder', () async {
      final files = {
        'Scanned/mod_info.json': modInfoJson('scanned').codeUnits,
        'Scanned/data/a.csv': 'a'.codeUnits,
      };

      expect(
        await leftInTempFolderByScanning(
          await makeArchive('scanned.zip', files),
          expectedStatus: BatchEntryStatus.scanned,
        ),
        isEmpty,
      );
      // The scan of a password-protected archive fails partway.
      expect(
        await leftInTempFolderByScanning(
          await makeArchive(
            'scanned_locked.zip',
            files,
            extraArgs: ['-mx1', '-pSecret'],
          ),
          expectedStatus: BatchEntryStatus.failed,
        ),
        isEmpty,
      );
    });

    test('scanning a folder leaves its mod_info.json where it is', () async {
      final modInfoFile = File(
        p.join(root.path, 'source', 'Folder Mod', 'mod_info.json'),
      );
      modInfoFile
        ..createSync(recursive: true)
        ..writeAsStringSync(modInfoJson('from_folder'));

      await leftInTempFolderByScanning(
        modInfoFile.parent,
        expectedStatus: BatchEntryStatus.scanned,
      );

      expect(modInfoFile.existsSync(), isTrue);
    });

    test('six installs at once, each with a long list of files', () async {
      // Enough names that TriOS hands them to 7-Zip in a list file and not
      // on the command line.
      final archives = [
        for (var mod = 0; mod < 6; mod++)
          await makeArchive('many_$mod.zip', {
            'Many$mod/mod_info.json': modInfoJson('many$mod').codeUnits,
            for (var i = 0; i < 300; i++)
              'Many$mod/data/a_fairly_long_file_name_number_$i.txt':
                  '$i'.codeUnits,
          }),
      ];

      final runs = await Future.wait(archives.map(install));

      for (final run in runs) {
        expect(
          run.installedFolders.single
              .listSync(recursive: true)
              .whereType<File>()
              .length,
          301,
        );
      }
    });

    test('a password-protected archive fails instead of waiting for a '
        'password', () async {
      final files = {
        'Locked/mod_info.json': modInfoJson('locked').codeUnits,
        'Locked/data/a.csv': 'a'.codeUnits,
      };
      final archives = [
        await makeArchive(
          'locked.zip',
          files,
          extraArgs: ['-mx1', '-pSecret'],
        ),
        // "-mhe=on" hides the file names too, so even listing the archive
        // needs the password.
        await makeArchive(
          'locked_names.7z',
          files,
          extraArgs: ['-mx1', '-pSecret', '-mhe=on'],
        ),
      ];

      for (final archive in archives) {
        final entry = BatchEntry(id: '${nextId++}', source: archive);
        await BatchPreScanner(archive: sevenZip, existingVariants: [])
            .scanArchive(entry)
            .timeout(
              const Duration(seconds: 30),
              onTimeout: () => fail('the scan never finished'),
            );

        expect(entry.status, BatchEntryStatus.failed);
        expect(
          entry.errorDetail,
          contains('The archive is password-protected.'),
        );
        expect(
          entry.errorDetail,
          isNot(contains('does not appear to be a valid archive')),
        );
        // 7-Zip's own output is kept apart from the one-line message.
        expect(entry.errorDetail, isNot(contains('7z')));
        expect(entry.errorOutput, contains('Wrong password'));
      }
    });

    test('7z archive', () async {
      final files = {
        'SevenMod/mod_info.json': modInfoJson('seven').codeUnits,
        'SevenMod/data/a.csv': 'a'.codeUnits,
      };
      final archive = await makeArchive('seven.7z', files);

      final run = await install(archive);

      expect(readTree(run.installedFolders.single), {
        'mod_info.json': files['SevenMod/mod_info.json'],
        'data/a.csv': files['SevenMod/data/a.csv'],
      });
    });

    test('empty folders in the archive are installed too', () async {
      final archive = await makeArchive(
        'empty_folder.zip',
        {'EmptyMod/mod_info.json': modInfoJson('empty').codeUnits},
        emptyFolders: ['EmptyMod/saves/common'],
      );

      final run = await install(archive);

      expect(
        Directory(
          p.join(run.installedFolders.single.path, 'saves', 'common'),
        ).existsSync(),
        isTrue,
      );
    });

    test('installing into a folder that already exists', () async {
      final existing = Directory(p.join(modsFolder.path, 'merge-installed'));
      File(p.join(existing.path, 'data', 'a.csv'))
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      File(p.join(existing.path, 'notes.txt')).writeAsStringSync('mine');

      final archive = await makeArchive(
        'merge.zip',
        {
          'MergeMod/mod_info.json': modInfoJson('merge').codeUnits,
          'MergeMod/data/a.csv': 'new'.codeUnits,
          'MergeMod/data/b.csv': 'b'.codeUnits,
        },
        emptyFolders: ['MergeMod/saves/common'],
      );

      final run = await install(archive);

      expect(
        Directory(
          p.join(run.installedFolders.single.path, 'saves', 'common'),
        ).existsSync(),
        isTrue,
      );

      expect(readTree(run.installedFolders.single), {
        'mod_info.json': modInfoJson('merge').codeUnits,
        'data/a.csv': 'new'.codeUnits,
        'data/b.csv': 'b'.codeUnits,
        'notes.txt': 'mine'.codeUnits,
      });
    });

    test('over an existing folder of the same name', () async {
      // Nothing is moved here: 7-Zip extracts straight over the folder.
      final existing = Directory(p.join(modsFolder.path, 'SameMod'));
      File(p.join(existing.path, 'data', 'a.csv'))
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      File(p.join(existing.path, 'notes.txt')).writeAsStringSync('mine');

      final archive = await makeArchive(
        'same.zip',
        {
          'SameMod/mod_info.json': modInfoJson('same').codeUnits,
          'SameMod/data/a.csv': 'new'.codeUnits,
          'SameMod/data/b.csv': 'b'.codeUnits,
        },
        emptyFolders: ['SameMod/saves/common'],
      );

      final run = await install(archive, folderName: 'SameMod');

      expect(run.steps, ['Extracting']);
      expect(readTree(existing), {
        'mod_info.json': modInfoJson('same').codeUnits,
        'data/a.csv': 'new'.codeUnits,
        'data/b.csv': 'b'.codeUnits,
        'notes.txt': 'mine'.codeUnits,
      });
      expect(
        Directory(p.join(existing.path, 'saves', 'common')).existsSync(),
        isTrue,
      );
      expect(modsFolder.listSync().map((e) => p.basename(e.path)), ['SameMod']);
    });

    test('an archive that cannot be extracted leaves a folder of the same '
        'name as it was', () async {
      // The mod that is already installed.
      final existing = Directory(p.join(modsFolder.path, 'SameMod'));
      final oldFiles = {
        'mod_info.json': modInfoJson('same_old').codeUnits,
        for (var i = 0; i < 20; i++) 'data/file_$i.txt': 'old $i'.codeUnits,
      };
      for (final entry in oldFiles.entries) {
        File(p.join(existing.path, entry.key))
          ..createSync(recursive: true)
          ..writeAsBytesSync(entry.value);
      }

      // Stored without compression, so the marker text is in the archive as
      // it is. Changing it there breaks every data file's checksum.
      const marker = 'MARKERMARKERMARKER';
      final damaged = await makeArchive('same_damaged.zip', {
        'SameMod/mod_info.json': modInfoJson('same_new').codeUnits,
        for (var i = 0; i < 20; i++)
          'SameMod/data/file_$i.txt': '$marker $i'.codeUnits,
      }, extraArgs: ['-mx0']);
      final bytes = damaged.readAsBytesSync();
      for (var i = 0; i + marker.length < bytes.length; i++) {
        if (String.fromCharCodes(bytes, i, i + marker.length) == marker) {
          bytes[i] = 0x58;
        }
      }
      damaged.writeAsBytesSync(bytes);

      // mod_info.json can be read, the data files need a password.
      final partlyProtected = await makeArchive('same_protected.zip', {
        'SameMod/mod_info.json': modInfoJson('same_new').codeUnits,
      });
      final protectedFiles = Directory(p.join(root.path, 'protected_files'));
      for (var i = 0; i < 20; i++) {
        File(p.join(protectedFiles.path, 'SameMod', 'data', 'file_$i.txt'))
          ..createSync(recursive: true)
          ..writeAsStringSync('new $i');
      }
      await sevenZip.createArchive(partlyProtected, [
        File(p.join(protectedFiles.path, '*')),
      ], extraArgs: ['-mx1', '-pSecret']);

      for (final archive in [damaged, partlyProtected]) {
        final entry = BatchEntry(id: '${nextId++}', source: archive);
        await BatchPreScanner(
          archive: sevenZip,
          existingVariants: [],
        ).scanArchive(entry);
        expect(entry.status, BatchEntryStatus.scanned);

        await expectLater(
          entry.installSource!.createFilesAtDestination(
            modsFolder.path,
            sevenZip,
            fileFilter: (path) => p.isWithin('SameMod', path),
            pathTransform: (path) => path,
          ),
          throwsException,
          reason: p.basename(archive.path),
        );
        expect(
          readTree(existing),
          oldFiles,
          reason: '${p.basename(archive.path)} changed the installed mod',
        );
      }
    });

    test('files sent to unrelated places are moved one by one', () async {
      final archive = await makeArchive('scatter.zip', {
        'Mod/mod_info.json': modInfoJson('scatter').codeUnits,
        'Mod/data/a.csv': 'a'.codeUnits,
        'Mod/graphics/b.png': [1, 2, 3],
      });

      final extracted = await sevenZip.extractEntriesInArchive(
        archive,
        modsFolder.path,
        fileFilter: (entry) => p.extension(entry.path).isNotEmpty,
        pathTransform: (entry) =>
            p.join(p.extension(entry.path).substring(1), p.basename(entry.path)),
      );

      expect(extracted, hasLength(3));
      expect(readTree(modsFolder), {
        'json/mod_info.json': modInfoJson('scatter').codeUnits,
        'csv/a.csv': 'a'.codeUnits,
        'png/b.png': [1, 2, 3],
      });
    });

    test('reports each step and counts every file', () async {
      final files = {
        'StepMod/mod_info.json': modInfoJson('steps').codeUnits,
        for (var i = 0; i < 50; i++) 'StepMod/data/file_$i.csv': [i],
      };
      final archive = await makeArchive('steps.zip', files);

      final run = await install(archive);

      expect(run.steps, ['Extracting', 'Moving into place']);
      expect(run.lastProgressDone, run.lastProgressTotal);
      expect(run.lastProgressDone, greaterThanOrEqualTo(files.length));
    });

    test('leaves no temporary folder behind', () async {
      final archive = await makeArchive('tidy.zip', {
        'TidyMod/mod_info.json': modInfoJson('tidy').codeUnits,
        'TidyMod/data/a.csv': 'a'.codeUnits,
      });

      await install(archive);

      expect(modsFolder.listSync().map((e) => p.basename(e.path)), [
        'tidy-installed',
      ]);
    });
  });

  group('Updating a mod that keeps its folder name', () {
    test('the old version moves to a versioned folder in one go', () async {
      final oldFolder = Directory(p.join(modsFolder.path, 'Keeper'));
      for (var i = 0; i < 2000; i++) {
        File(p.join(oldFolder.path, 'data', 'folder_${i % 40}', 'file_$i.txt'))
          ..createSync(recursive: true)
          ..writeAsStringSync('$i');
      }
      final oldVersion = ModVariant(
        modInfo: ModInfo(
          id: 'keeper',
          name: 'Keeper Mod',
          version: Version.parse('1.0'),
        ),
        versionCheckerInfo: null,
        modFolder: oldFolder,
        hasNonBrickedModInfo: true,
        gameCoreFolder: Directory('.'),
      );

      final watch = Stopwatch()..start();
      final folderForNewVersion = await appFor(Settings())
          .read(modManager.notifier)
          .setUpNewHighestModVersionFolder(
            ModInfo(
              id: 'keeper',
              name: 'Keeper Mod',
              version: Version.parse('2.0'),
            ),
            'Keeper',
            FolderNamingSetting.doNotChangeNameForHighestVersion,
            [
              Mod(
                id: 'keeper',
                isEnabledInGame: false,
                modVariants: [oldVersion],
              ),
            ],
            modsFolder,
          );
      // ignore: avoid_print
      print('moving the old version aside: ${watch.elapsedMilliseconds} ms');

      expect(folderForNewVersion, 'Keeper');
      // Renamed whole, so the folder is free for the new version. Moving the
      // files one by one would leave its empty folders behind.
      expect(oldFolder.existsSync(), isFalse);
      expect(
        Directory(p.join(modsFolder.path, 'Keeper Mod-1.0'))
            .listSync(recursive: true)
            .whereType<File>()
            .length,
        2000,
      );
    });
  });

  group('Installing with a limit on how many versions are kept', () {
    String modInfoFor(String version) =>
        '{"id": "limit", "name": "Limit Mod", "version": "$version", "gameVersion": "0.98a"}';

    Future<File> archiveOf(String version) =>
        makeArchive('limit-$version.zip', {
          'Limit Mod/mod_info.json': modInfoFor(version).codeUnits,
          'Limit Mod/data/a.csv': version.codeUnits,
        });

    /// Installs the one mod in [archive] the way the batch installer does.
    /// [source] stands in for the archive when a test needs the install to
    /// go wrong.
    Future<InstallModResult> installWithApp(
      ProviderContainer app,
      File archive, {
      ModInstallSource Function(ModInstallSource real)? source,
      List<String> versionsInSameBatch = const [],
    }) async {
      final entry = BatchEntry(id: '${nextId++}', source: archive);
      await BatchPreScanner(
        archive: sevenZip,
        existingVariants: [],
      ).scanArchive(entry);
      final mod = entry.scanResult!.allModInfos.single;
      final notifier = app.read(modManager.notifier);
      // The app reloads the mod list at the end of every batch of installs.
      await app.read(AppState.modVariants.notifier).reloadModVariants();
      final currentMods = app.read(AppState.mods);

      final folderName = await notifier.setUpNewHighestModVersionFolder(
        mod.modInfo,
        p.basename(mod.extractedFile.originalFile.parent.path),
        app.read(appSettings).folderNamingSetting,
        currentMods,
        modsFolder,
      );
      return notifier.installMod(
        mod,
        currentMods,
        entry.scanResult!.archiveFileList ?? const [],
        source?.call(entry.installSource!) ?? entry.installSource!,
        modsFolder,
        folderName,
        dryRun: false,
        alsoKeepSmolIds: [
          for (final version in versionsInSameBatch)
            ModInfo(
              id: 'limit',
              name: 'Limit Mod',
              version: Version.parse(version),
            ).smolId,
        ],
      );
    }

    /// The mod as it is on disk after a full reload of the mods folder.
    Future<Mod> modOnDisk(ProviderContainer app) async {
      await app.read(AppState.modVariants.notifier).reloadModVariants();
      return app.read(AppState.mods).single;
    }

    List<String> versionsOf(Mod mod) =>
        mod.modVariants.map((it) => '${it.modInfo.version}').toList()..sort();

    List<String> modFolders() => modsFolder
        .listSync()
        .whereType<Directory>()
        .map((it) => p.basename(it.path))
        .toList();

    test('keeping one version, an update removes the old one', () async {
      final app = await startApp(Settings(keepLastNVersions: 1));

      for (final version in ['1.0', '2.0', '3.0']) {
        expect((await installWithApp(app, await archiveOf(version))).err, null);
      }

      // Read before the full reload, to check the list was kept up to date.
      expect(versionsOf(app.read(AppState.mods).single), ['3.0']);
      expect(versionsOf(await modOnDisk(app)), ['3.0']);
      expect(modFolders(), hasLength(1));
    });

    test('keeping two versions, an update removes the oldest', () async {
      final app = await startApp(Settings(keepLastNVersions: 2));

      for (final version in ['1.0', '2.0', '3.0']) {
        expect((await installWithApp(app, await archiveOf(version))).err, null);
      }

      expect(versionsOf(await modOnDisk(app)), ['2.0', '3.0']);
      expect(modFolders(), hasLength(2));
    });

    test('installing an older version keeps it and removes the newer', () async {
      final app = await startApp(Settings(keepLastNVersions: 1));

      await installWithApp(app, await archiveOf('2.0'));
      await installWithApp(app, await archiveOf('1.0'));

      expect(versionsOf(await modOnDisk(app)), ['1.0']);
    });

    test('versions installed in the same batch are all kept, whichever '
        'finishes last', () async {
      final app = await startApp(Settings(keepLastNVersions: 1));
      await installWithApp(app, await archiveOf('1.0'));

      // 3.0 finishes first and 2.0 last.
      for (final version in ['3.0', '2.0']) {
        await installWithApp(
          app,
          await archiveOf(version),
          versionsInSameBatch: ['2.0', '3.0'],
        );
      }

      // 1.0 is from before the batch, so the limit removes it.
      expect(versionsOf(await modOnDisk(app)), ['2.0', '3.0']);

      // The next install on its own brings it back down to the limit.
      await installWithApp(app, await archiveOf('4.0'));
      expect(versionsOf(await modOnDisk(app)), ['4.0']);
    });

    test('a new version with missing files leaves the old ones alone', () async {
      // Two old versions with a limit of one, so one is due to be removed.
      for (final version in ['1.0', '2.0']) {
        File(p.join(modsFolder.path, 'Limit Mod-$version', 'mod_info.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync(modInfoFor(version));
      }
      final app = await startApp(Settings(keepLastNVersions: 1));

      final result = await installWithApp(
        app,
        await archiveOf('3.0'),
        source: _SourceWithMissingFile.new,
      );

      expect(result.err, isA<ModInstallValidationException>());
      expect(versionsOf(await modOnDisk(app)), ['1.0', '2.0', '3.0']);
    });

    test('the new version is enabled when the limit removes the enabled one', () async {
      final app = await startApp(
        Settings(keepLastNVersions: 1),
        enabledModIds: ['limit'],
      );
      await installWithApp(app, await archiveOf('1.0'));
      expect(
        '${app.read(AppState.mods).single.findFirstEnabled?.modInfo.version}',
        '1.0',
      );

      await installWithApp(app, await archiveOf('2.0'));

      final mod = await modOnDisk(app);
      expect(versionsOf(mod), ['2.0']);
      expect('${mod.findFirstEnabled?.modInfo.version}', '2.0');
    });

    test('the enabled version stays enabled when the limit keeps it', () async {
      final app = await startApp(
        Settings(keepLastNVersions: 2),
        enabledModIds: ['limit'],
      );
      await installWithApp(app, await archiveOf('1.0'));
      await installWithApp(app, await archiveOf('2.0'));

      final mod = await modOnDisk(app);
      expect(versionsOf(mod), ['1.0', '2.0']);
      expect(mod.enabledVariants.map((it) => '${it.modInfo.version}'), ['1.0']);
    });

    test('never changing folder names, the updated folder is kept', () async {
      final app = await startApp(
        Settings(
          keepLastNVersions: 1,
          folderNamingSetting: FolderNamingSetting.doNotChangeNamesEver,
        ),
      );
      await installWithApp(app, await archiveOf('1.0'));
      await installWithApp(app, await archiveOf('2.0'));

      expect(versionsOf(await modOnDisk(app)), ['2.0']);
      expect(modFolders(), ['Limit Mod']);
    });

    test('keeping the highest version\'s folder name, the old version is '
        'removed from the folder it was moved to', () async {
      final app = await startApp(
        Settings(
          keepLastNVersions: 1,
          folderNamingSetting:
              FolderNamingSetting.doNotChangeNameForHighestVersion,
        ),
      );
      await installWithApp(app, await archiveOf('1.0'));
      await installWithApp(app, await archiveOf('2.0'));

      expect(versionsOf(await modOnDisk(app)), ['2.0']);
      expect(modFolders(), ['Limit Mod']);
    });

    test('a folder name ending in a dot is installed without the dot', () async {
      final app = await startApp(
        Settings(folderNamingSetting: FolderNamingSetting.doNotChangeNamesEver),
      );
      final archive = await makeArchive('dot_name.zip', {
        'DotMod/mod_info.json': modInfoFor('1.0').codeUnits,
        'DotMod/data/a.csv': 'a'.codeUnits,
      });
      // Windows cannot make a folder with such a name to archive it, so the
      // folder gets the name inside the archive.
      final renamed = await Process.run(sevenZip.sevenZipExecutable.path, [
        'rn',
        archive.path,
        '--',
        'DotMod',
        'DotMod.',
      ]);
      expect(renamed.exitCode, 0, reason: '${renamed.stderr}');

      expect((await installWithApp(app, archive)).err, null);

      // The mod list has it in the folder it is really in.
      final listed = app.read(AppState.mods).single.modVariants.single;
      expect(p.basename(listed.modFolder.path), 'DotMod');
      expect(modFolders(), ['DotMod']);
      expect(versionsOf(await modOnDisk(app)), ['1.0']);
    });
  });

  // Timings on shared build machines swing too much to compare, so these
  // run only on a developer's computer.
  group('Install speed compared to unzipping straight into a folder', () {
    /// Installs and plainly unzips [archive] in turn, [rounds] times, and
    /// keeps the fastest of each. Taking turns keeps disk caching fair.
    Future<void> compare(
      File archive, {
      required double allowedSlowdown,
      int rounds = 2,
    }) async {
      _InstallRun? bestInstall;
      Duration? bestUnzip;

      for (var round = 0; round < rounds; round++) {
        final unzipTarget = Directory(p.join(root.path, 'unzip_$round'));
        final unzipWatch = Stopwatch()..start();
        await sevenZip.extractAll(archive, unzipTarget);
        unzipWatch.stop();
        if (bestUnzip == null || unzipWatch.elapsed < bestUnzip) {
          bestUnzip = unzipWatch.elapsed;
        }
        await unzipTarget.delete(recursive: true);

        final run = await install(archive);
        if (bestInstall == null || run.total < bestInstall.total) {
          bestInstall = run;
        }
        for (final folder in run.installedFolders) {
          await folder.delete(recursive: true);
        }
      }

      final slowdown =
          bestInstall!.total.inMicroseconds / bestUnzip!.inMicroseconds;
      // ignore: avoid_print
      print(
        '${p.basename(archive.path)}: '
        'plain unzip ${bestUnzip.inMilliseconds} ms, '
        'install ${bestInstall.total.inMilliseconds} ms '
        '(${slowdown.toStringAsFixed(1)}x). '
        'Scanning ${bestInstall.scanning.inMilliseconds} ms, '
        'extracting ${bestInstall.extracting.inMilliseconds} ms, '
        'moving into place ${bestInstall.movingIntoPlace.inMilliseconds} ms.',
      );

      // An install also has to find and read mod_info.json first. That costs
      // a few 7-Zip launches however big the mod is.
      const scanAllowance = Duration(milliseconds: 500);
      expect(
        bestInstall.total,
        lessThan(bestUnzip * allowedSlowdown + scanAllowance),
        reason:
            'Installing took ${bestInstall.total.inMilliseconds} ms. '
            'Unzipping the same archive took ${bestUnzip.inMilliseconds} ms.',
      );
    }

    test('mod with thousands of small files', () async {
      final random = Random(1);
      final archive = await makeArchive('many_small_files.zip', {
        'BigMod/mod_info.json': modInfoJson('many_small').codeUnits,
        for (var folder = 0; folder < 60; folder++)
          for (var file = 0; file < 50; file++)
            'BigMod/data/group_${folder % 6}/folder_$folder/file_$file.variant':
                Uint8List.fromList(
                  List.generate(1500, (_) => random.nextInt(256)),
                ),
      });

      await compare(archive, allowedSlowdown: 1.5);
    }, timeout: const Timeout(Duration(minutes: 5)), tags: 'local-only');

    test('thousands of small files over a folder of the same name', () async {
      final random = Random(3);
      final archive = await makeArchive('over_existing.zip', {
        'BigMod/mod_info.json': modInfoJson('over_existing').codeUnits,
        for (var folder = 0; folder < 60; folder++)
          for (var file = 0; file < 50; file++)
            'BigMod/data/group_${folder % 6}/folder_$folder/file_$file.variant':
                Uint8List.fromList(
                  List.generate(1500, (_) => random.nextInt(256)),
                ),
      });

      final unzipTarget = Directory(p.join(root.path, 'unzip'));
      final unzipWatch = Stopwatch()..start();
      await sevenZip.extractAll(archive, unzipTarget);
      unzipWatch.stop();

      await install(archive, folderName: 'BigMod');
      final run = await install(archive, folderName: 'BigMod');

      // ignore: avoid_print
      print(
        'over an existing folder of the same name: plain unzip '
        '${unzipWatch.elapsedMilliseconds} ms, '
        'install ${run.total.inMilliseconds} ms. '
        'Extracting ${run.extracting.inMilliseconds} ms, '
        'moving into place ${run.movingIntoPlace.inMilliseconds} ms.',
      );
      expect(
        readTree(run.installedFolders.single).length,
        readTree(unzipTarget).length,
      );
      // Twice the plain unzip, not 1.5 times as elsewhere. Before it writes
      // over the installed mod, the install reads the whole archive to check
      // it, and replacing files is slower than writing into an empty folder.
      expect(
        run.total,
        lessThan(unzipWatch.elapsed * 2 + const Duration(milliseconds: 500)),
      );
    }, timeout: const Timeout(Duration(minutes: 5)), tags: 'local-only');

    test('mod with a few large files', () async {
      final random = Random(2);
      final archive = await makeArchive('few_large_files.zip', {
        'ArtMod/mod_info.json': modInfoJson('few_large').codeUnits,
        for (var file = 0; file < 12; file++)
          'ArtMod/graphics/backgrounds/background_$file.png':
              Uint8List.fromList(
                List.generate(6 * 1024 * 1024, (_) => random.nextInt(256)),
              ),
      });

      await compare(archive, allowedSlowdown: 1.5);
    }, timeout: const Timeout(Duration(minutes: 5)), tags: 'local-only');
  });
}
