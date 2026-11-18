// Edge cases for installing mods, in the running app: odd names, folders
// that clash, files another program holds open, broken mod_info.json files,
// archives that try to write outside the mods folder, and installs that run
// side by side. Each step checks the mods folder, the mod list and the
// enabled mods file afterwards, not only that nothing threw.
//
// Run it with the trios-smoke skill, on a sandbox that has LazyLib:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh sandbox <sandbox> --game <game folder> --mod lw_lazylib
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <sandbox> integration_test/mod_install_edge_test.dart
//
// The test makes its own small mods, so nothing is downloaded.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:trios/compression/archive.dart';
import 'package:trios/compression/seven_zip/seven_zip.dart';
import 'package:trios/mod_manager/batch_installation/batch_installation_notifier.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/navigation.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:trios/trios/settings/settings.dart';
import 'package:trios/trios/activity_panel/batch_activity_tile.dart';
import 'package:trios/widgets/mod_icon.dart';

import 'support/smoke.dart';

void main() {
  smokeTest('mod install edge cases', (s) async {
    late Directory modsDir;
    late Directory workDir;
    late SevenZip sevenZip;
    late Set<String> tempBefore;
    var nextId = 0;

    String modInfoJson(String id, String? name, String version) => jsonEncode({
      'id': id,
      'name': ?name,
      'version': version,
      'gameVersion': '0.98a',
      'author': 'smoke',
    });

    Map<String, String> modFiles(
      String folder,
      String id,
      String? name,
      String version, {
      int extraFiles = 10,
    }) => {
      '$folder/mod_info.json': modInfoJson(id, name, version),
      for (var i = 0; i < extraFiles; i++)
        '$folder/data/file_$i.txt': 'file $i of $id $version',
    };

    Directory writeFiles(Map<String, String> files) {
      final folder = Directory(p.join(workDir.path, 'stage_${nextId++}'));
      for (final entry in files.entries) {
        File(p.join(folder.path, entry.key))
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      return folder;
    }

    Future<File> makeArchive(
      String name,
      Map<String, String> files, {
      List<String> extraArgs = const ['-mx1'],
    }) async {
      final staging = writeFiles(files);
      final archive = File(p.join(workDir.path, name));
      if (archive.existsSync()) archive.deleteSync();
      await sevenZip.createArchive(archive, [
        File(p.join(staging.path, '*')),
      ], extraArgs: extraArgs);
      return archive;
    }

    /// A zip written entry by entry, for names 7-Zip will not put in one.
    File makeRawZip(String name, Map<String, List<int>> entries) {
      final archive = zip.Archive();
      for (final entry in entries.entries) {
        archive.addFile(zip.ArchiveFile.bytes(entry.key, entry.value));
      }
      return File(p.join(workDir.path, name))
        ..writeAsBytesSync(zip.ZipEncoder().encodeBytes(archive));
    }

    final dialogs = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == 'AlertDialog',
    );

    /// The texts in the dialog on top, joined, for messages and checks.
    String dialogText() {
      if (dialogs.evaluate().isEmpty) return '';
      return find
          .descendant(of: dialogs.last, matching: find.byType(RichText))
          .evaluate()
          .map((e) => (e.widget as RichText).text.toPlainText())
          .join(' | ');
    }

    Future<void> closeDialogs() async {
      for (var i = 0; i < 5 && dialogs.evaluate().isNotEmpty; i++) {
        if (find.text('Cancel').evaluate().isNotEmpty) {
          await s.tap(find.text('Cancel').last);
        } else if (find.text('Close').evaluate().isNotEmpty) {
          await s.tap(find.text('Close').last);
        } else {
          await s.pressKey(LogicalKeyboardKey.escape);
        }
        await s.wait(const Duration(milliseconds: 400));
      }
    }

    /// Installs [sources] the way dropping them on TriOS does, and answers
    /// every dialog that opens until the install is over. [onDialog] gets the
    /// dialog's text and returns true when it answered the dialog itself.
    /// Dialogs it leaves are closed with Cancel or Close. [whileRunning] is
    /// called every 200 ms until the install ends. Returns the text of every
    /// dialog seen.
    Future<List<String>> install(
      List<FileSystemEntity> sources, {
      Future<bool> Function(String text)? onDialog,
      Future<void> Function()? whileRunning,
      String shotName = '',
    }) async {
      final seen = <String>[];
      var done = false;
      Object? error;
      unawaited(
        s
            .read(batchInstallationProvider.notifier)
            .create(sources)
            .then(
              (_) => done = true,
              onError: (Object e) {
                error = e;
                done = true;
              },
            ),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      var quietSince = DateTime.now();
      while (true) {
        await s.wait(const Duration(milliseconds: 200));
        if (dialogs.evaluate().isNotEmpty) {
          // Let it finish opening, so its text is all there.
          await s.wait(const Duration(milliseconds: 300));
          final text = dialogText();
          seen.add(text);
          if (shotName.isNotEmpty) {
            await s.shot('edge-$shotName-${seen.length}');
          }
          final handled = onDialog != null && await onDialog(text);
          if (!handled) await closeDialogs();
          quietSince = DateTime.now();
          continue;
        }
        if (!done) await whileRunning?.call();
        // The error dialog opens a moment after the install ends.
        if (done &&
            DateTime.now().difference(quietSince) >
                const Duration(milliseconds: 1500)) {
          break;
        }
        if (!done) quietSince = DateTime.now();
        if (DateTime.now().isAfter(deadline)) {
          fail('the install did not finish in 90 seconds; dialogs: $seen');
        }
      }
      expect(error, isNull, reason: 'the install threw');
      await s.waitUntilLogIsQuiet();
      return seen;
    }

    Future<void> setSettings(Settings Function(Settings) change) async {
      final want = change(s.read(appSettings));
      unawaited(s.read(appSettings.notifier).update(change));
      await s.waitUntil(
        () => s.read(appSettings) == want,
        what: 'the settings to change',
      );
    }

    List<String> modFolders() =>
        modsDir
            .listSync()
            .whereType<Directory>()
            .map((d) => p.basename(d.path))
            .toList()
          ..sort();

    List<ModVariant> variants() => s.read(AppState.modVariants).value ?? [];

    List<String> versionsOf(String id) =>
        variants()
            .where((v) => v.modInfo.id == id)
            .map((v) => v.modInfo.version.toString())
            .toList()
          ..sort();

    ModVariant? variantOf(String id, String version) => variants()
        .where(
          (v) => v.modInfo.id == id && v.modInfo.version.toString() == version,
        )
        .firstOrNull;

    String? enabledVersionOf(String id) => s
        .read(AppState.mods)
        .where((m) => m.id == id)
        .firstOrNull
        ?.findFirstEnabled
        ?.modInfo
        .version
        .toString();

    List<String> enabledModsOnDisk() {
      final file = File(p.join(modsDir.path, 'enabled_mods.json'));
      if (!file.existsSync()) return [];
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      return (json['enabledMods'] as List).cast<String>();
    }

    int fileCount(String folderName) => Directory(
      p.join(modsDir.path, folderName),
    ).listSync(recursive: true).whereType<File>().length;

    /// Folders that hold a mod_info.json with this id, enabled or not.
    List<String> foldersWithId(String id) => [
      for (final folder in modsDir.listSync().whereType<Directory>())
        for (final name in ['mod_info.json', 'mod_info.json.disabled'])
          if (File(p.join(folder.path, name)).existsSync() &&
              File(
                p.join(folder.path, name),
              ).readAsStringSync().contains('"$id"'))
            p.basename(folder.path),
    ];

    Future<void> enable(String id, String version) async {
      final mod = s.read(AppState.mods).firstWhere((m) => m.id == id);
      final variant = mod.modVariants.firstWhere(
        (v) => v.modInfo.version.toString() == version,
      );
      unawaited(
        s.read(modManager.notifier).changeActiveModVariant(mod, variant),
      );
      await s.waitUntil(
        () => enabledVersionOf(id) == version,
        what: '$id $version to be enabled',
      );
    }

    /// Nothing temporary in the mods folder, every listed mod is a folder in
    /// it, and no mod is listed twice.
    void expectTidy() {
      expect(
        modFolders().where(
          (name) => name.startsWith('TriOS-temp') || name == '.trios-replacing',
        ),
        isEmpty,
        reason: 'temporary folder left in the mods folder',
      );
      for (final variant in variants()) {
        expect(
          p.equals(variant.modFolder.parent.path, modsDir.path),
          isTrue,
          reason: 'mod listed from ${variant.modFolder.path}',
        );
        expect(
          variant.modFolder.existsSync(),
          isTrue,
          reason: '${variant.smolId} is listed but its folder is gone',
        );
      }
      final ids = variants().map((v) => v.smolId).toList();
      expect(ids.toSet().length, ids.length, reason: 'a mod is listed twice');
    }

    Set<String> tempFolders() => Directory.systemTemp
        .listSync()
        .whereType<Directory>()
        .map((d) => d.path)
        .toSet();

    await s.step('starts with LazyLib only', () async {
      await s.openTab(TriOSTools.modManager);
      await s.waitUntil(
        () => variants().any((v) => v.modInfo.id == 'lw_lazylib'),
        what: 'LazyLib in the mod list',
      );
      modsDir = s.read(AppState.modsFolder).value!;
      expect(modsDir.path, startsWith(s.dataDir.parent.path));
      workDir = Directory(p.join(s.dataDir.parent.path, 'edge-work'))
        ..createSync();
      sevenZip = s.read(archiveProvider).requireValue as SevenZip;
      expect(variants(), hasLength(1));
      tempBefore = tempFolders();
      await setSettings(
        (it) => it.copyWith(
          folderNamingSetting: FolderNamingSetting.allFoldersVersioned,
          keepLastNVersions: null,
          modUpdateBehavior: ModUpdateBehavior.switchToNewVersionIfWasEnabled,
        ),
      );
    });

    await s.step('a mod_info.json with no name', () async {
      await install([
        await makeArchive(
          'noname.zip',
          modFiles('No Name Folder', 'edge_noname', null, '1.0'),
        ),
      ], shotName: 'noname');
      expect(versionsOf('edge_noname'), ['1.0']);
      final folder = p.basename(variantOf('edge_noname', '1.0')!.modFolder.path);
      expect(
        folder.toLowerCase(),
        isNot(startsWith('null')),
        reason: 'folder named "$folder"',
      );
      expectTidy();
    });

    await s.step('a name and version with characters Windows forbids', () async {
      await install([
        await makeArchive(
          'forbidden.zip',
          modFiles(
            'Forbidden',
            'edge_forbidden',
            'Bad: <Name>? "quoted" | star*',
            '1.0/beta:2',
          ),
        ),
      ], shotName: 'forbidden');
      expect(versionsOf('edge_forbidden'), hasLength(1));
      final variant = variants().firstWhere(
        (v) => v.modInfo.id == 'edge_forbidden',
      );
      expect(fileCount(p.basename(variant.modFolder.path)), 11);
      expectTidy();
    });

    await s.step('Chinese and accented names, in the mod and its files', () async {
      final files = {
        ...modFiles('星际 Mod', 'edge_unicode', '星际舰队 Ünïcödé', '1.0'),
        '星际 Mod/data/飞船/舰船.csv': 'name,id\n护卫舰,frigate',
        '星际 Mod/data/strings/Ålesund ñ.txt': 'åäö',
      };
      await install([await makeArchive('unicode.zip', files)]);
      expect(versionsOf('edge_unicode'), ['1.0']);
      final folder = variantOf('edge_unicode', '1.0')!.modFolder;
      expect(fileCount(p.basename(folder.path)), 13);
      expect(
        File(p.join(folder.path, 'data', '飞船', '舰船.csv')).readAsStringSync(),
        'name,id\n护卫舰,frigate',
      );
      expectTidy();
    });

    await s.step('two different mods with the same name and version', () async {
      await install([
        await makeArchive(
          'twin_a.zip',
          modFiles('Twin', 'edge_twin_a', 'Twin', '1.0', extraFiles: 5),
        ),
      ]);
      expect(versionsOf('edge_twin_a'), ['1.0']);
      await install([
        await makeArchive('twin_b.zip', {
          ...modFiles('Twin', 'edge_twin_b', 'Twin', '1.0', extraFiles: 3),
          'Twin/data/only_in_b.txt': 'b',
        }),
      ], shotName: 'twin');

      expect(
        foldersWithId('edge_twin_a'),
        hasLength(1),
        reason: 'the first mod should still be there',
      );
      expect(foldersWithId('edge_twin_b'), hasLength(1));
      expect(versionsOf('edge_twin_a'), ['1.0']);
      expect(versionsOf('edge_twin_b'), ['1.0']);
      final aFolder = variantOf('edge_twin_a', '1.0')!.modFolder;
      expect(
        File(p.join(aFolder.path, 'data', 'only_in_b.txt')).existsSync(),
        isFalse,
        reason: "the second mod's files went into the first mod's folder",
      );
      expectTidy();
    });

    await s.step('replacing the enabled mod with the same version keeps it enabled', () async {
      await install([
        await makeArchive(
          'same_v.zip',
          modFiles('Same V', 'edge_samev', 'Same V', '1.0'),
        ),
      ]);
      await enable('edge_samev', '1.0');
      expect(enabledModsOnDisk(), contains('edge_samev'));

      final seen = await install(
        [
          await makeArchive(
            'same_v_again.zip',
            modFiles('Same V', 'edge_samev', 'Same V', '1.0', extraFiles: 12),
          ),
        ],
        onDialog: (text) async {
          if (!text.contains('Replace all already-present mods')) return false;
          await s.tap(s.text('Replace all already-present mods'));
          await s.tap(s.text('Install 1 mod'));
          return true;
        },
      );
      expect(seen, hasLength(1), reason: 'dialogs: $seen');
      expect(versionsOf('edge_samev'), ['1.0']);
      expect(fileCount('Same V-1.0'), 13);
      expect(enabledVersionOf('edge_samev'), '1.0');
      expect(enabledModsOnDisk(), contains('edge_samev'));
      expectTidy();
    });

    await s.step('replacing a mod with a damaged copy keeps the old copy', () async {
      s.ignoreLogErrors.addAll([
        'Error extracting file',
        'Error installing mod',
        'Error extracting',
        '7z extraction failed',
        'CRC Failed',
      ]);
      const marker = 'MARKERMARKERMARKER';
      final archive = await makeArchive('same_v_damaged.zip', {
        for (final entry in modFiles(
          'Same V',
          'edge_samev',
          'Same V',
          '1.0',
          extraFiles: 50,
        ).entries)
          entry.key: entry.key.endsWith('.txt')
              ? '$marker ${entry.value}'
              : entry.value,
      }, extraArgs: ['-mx0']);
      final bytes = archive.readAsBytesSync();
      final m = marker.codeUnits;
      for (var i = 0; i + m.length < bytes.length; i++) {
        var hit = true;
        for (var j = 0; j < m.length && hit; j++) {
          hit = bytes[i + j] == m[j];
        }
        if (hit) bytes[i] = 0x58;
      }
      archive.writeAsBytesSync(bytes);

      final seen = await install(
        [archive],
        shotName: 'damaged-replace',
        onDialog: (text) async {
          if (!text.contains('Replace all already-present mods')) return false;
          await s.tap(s.text('Replace all already-present mods'));
          await s.tap(s.text('Install 1 mod'));
          return true;
        },
      );
      expect(
        seen.any((t) => t.contains('error')),
        isTrue,
        reason: 'an error should be shown; dialogs: $seen',
      );
      expect(
        versionsOf('edge_samev'),
        ['1.0'],
        reason: 'the working copy should not be lost',
      );
      expect(
        Directory(p.join(modsDir.path, 'Same V-1.0')).existsSync() &&
            fileCount('Same V-1.0') == 13,
        isTrue,
        reason: 'the old copy should be whole',
      );
      expect(enabledVersionOf('edge_samev'), '1.0');
      expectTidy();
    });

    await s.step('installing a mod folder that is already in the mods folder', () async {
      await install([
        await makeArchive(
          'self.zip',
          modFiles('Self Mod', 'edge_self', 'Self Mod', '1.0'),
        ),
      ]);
      final folder = Directory(p.join(modsDir.path, 'Self Mod-1.0'));
      expect(fileCount('Self Mod-1.0'), 11);

      final seen = await install(
        [folder],
        shotName: 'self',
        onDialog: (text) async {
          if (!text.contains('Replace all already-present mods')) return false;
          await s.tap(s.text('Replace all already-present mods'));
          await s.tap(s.text('Install 1 mod'));
          return true;
        },
      );
      expect(
        folder.existsSync() && fileCount('Self Mod-1.0') == 11,
        isTrue,
        reason: 'the mod should still be whole; dialogs: $seen',
      );
      expect(versionsOf('edge_self'), ['1.0']);
      expectTidy();
    });

    await s.step('a folder source and an archive are left as they were', () async {
      final source = writeFiles(
        modFiles('Kept Source', 'edge_keptsrc', 'Kept Source', '1.0'),
      );
      final before = source
          .listSync(recursive: true)
          .whereType<File>()
          .length;
      await install([Directory(p.join(source.path, 'Kept Source'))]);
      expect(
        source.listSync(recursive: true).whereType<File>().length,
        before,
      );
      expect(versionsOf('edge_keptsrc'), ['1.0']);

      final archive = await makeArchive(
        'deletable.zip',
        modFiles('Deletable', 'edge_deletable', 'Deletable', '1.0'),
      );
      final size = archive.lengthSync();
      await install([archive]);
      expect(archive.lengthSync(), size);
      // TriOS should not keep the archive open after the install.
      archive.deleteSync();
      expect(archive.existsSync(), isFalse);
      expectTidy();
    });

    await s.step('an archive with no mod_info.json', () async {
      final before = modFolders();
      final seen = await install([
        await makeArchive('no_mod_info.zip', {
          'Not A Mod/readme.txt': 'hello',
          'Not A Mod/data/x.csv': 'a,b',
        }),
      ], shotName: 'nomodinfo');
      expect(seen, hasLength(1), reason: 'dialogs: $seen');
      expect(seen.single, contains("Unable to install this file"));
      expect(modFolders(), before);
      expectTidy();
    });

    await s.step('a mod_info.json that is not valid', () async {
      final before = modFolders();
      final seen = await install([
        await makeArchive('bad_json.zip', {
          'Bad Json/mod_info.json': '{"id": "edge_badjson", "name": ',
          'Bad Json/data/x.txt': 'x',
        }),
      ], shotName: 'badjson');
      expect(seen, hasLength(1), reason: 'dialogs: $seen');
      expect(seen.single, contains("Unable to install this file"));
      expect(modFolders(), before);
      expectTidy();
    });

    // Only "#" comments: the game's JSON reader strips those and nothing else,
    // so a "//" comment fails in the game too.
    await s.step('a mod_info.json with comments, trailing commas and a BOM', () async {
      const json =
          '﻿{\n'
          '  # a comment the game allows\n'
          '  "id": "edge_loose", # and after a value\n'
          '  "name": "Loose Json",\n'
          '  "version": "1.0",\n'
          '  "gameVersion": "0.98a",\n'
          '  "author": "smoke",\n'
          '}\n';
      await install([
        await makeArchive('loose.zip', {
          'Loose/mod_info.json': json,
          'Loose/data/x.txt': 'x',
        }),
      ], shotName: 'loose');
      expect(versionsOf('edge_loose'), ['1.0']);
      expectTidy();
    });

    await s.step('mod_info.json in capitals', () async {
      await install([
        await makeArchive('caps.zip', {
          'Caps/MOD_INFO.JSON': modInfoJson('edge_caps', 'Caps Mod', '1.0'),
          'Caps/data/x.txt': 'x',
        }),
      ], shotName: 'caps');
      expect(versionsOf('edge_caps'), ['1.0']);
      expectTidy();
    });

    await s.step('an archive cannot write outside the mods folder', () async {
      final info = utf8.encode(modInfoJson('edge_slip', 'Slip Mod', '1.0'));
      final archive = makeRawZip('slip.zip', {
        'Slip/mod_info.json': info,
        'Slip/data/ok.txt': utf8.encode('ok'),
        'Slip/../../escaped_1.txt': utf8.encode('escaped'),
        'Slip/../../../escaped_2.txt': utf8.encode('escaped'),
        'Slip/data/../../../../escaped_3.txt': utf8.encode('escaped'),
      });
      await install([archive], shotName: 'slip');

      final sandboxRoot = s.dataDir.parent;
      final escaped = [
        for (final dir in [
          modsDir,
          modsDir.parent,
          modsDir.parent.parent,
          sandboxRoot,
          sandboxRoot.parent,
        ])
          for (final name in ['escaped_1.txt', 'escaped_2.txt', 'escaped_3.txt'])
            if (File(p.join(dir.path, name)).existsSync()) p.join(dir.path, name),
      ];
      expect(escaped, isEmpty, reason: 'files written outside the mod folder');
      expectTidy();
    });

    await s.step('a file in the way of the new folder', () async {
      s.ignoreLogErrors.addAll(['Error extracting', 'Error installing']);
      final blocker = File(p.join(modsDir.path, 'Blocked Mod-1.0'))
        ..writeAsStringSync('a file, not a folder');
      final seen = await install([
        await makeArchive(
          'blocked.zip',
          modFiles('Blocked', 'edge_blocked', 'Blocked Mod', '1.0'),
        ),
      ], shotName: 'blocked');
      expect(
        blocker.existsSync() &&
            blocker.readAsStringSync() == 'a file, not a folder',
        isTrue,
        reason: 'the file in the way should be left alone; dialogs: $seen',
      );
      expect(
        seen.isNotEmpty || versionsOf('edge_blocked').isNotEmpty,
        isTrue,
        reason: 'either it installs somewhere else or says it could not',
      );
      blocker.deleteSync();
      expectTidy();
    });

    await s.step('read-only files in an old version', () async {
      await setSettings((it) => it.copyWith(keepLastNVersions: 1));
      await install([
        await makeArchive(
          'ro-1.0.zip',
          modFiles('Read Only', 'edge_ro', 'Read Only', '1.0'),
        ),
      ]);
      final old = Directory(p.join(modsDir.path, 'Read Only-1.0'));
      final attrib = await Process.run('attrib', [
        '+R',
        p.join(old.path, '*'),
        '/S',
      ]);
      expect(attrib.exitCode, 0, reason: '${attrib.stdout}${attrib.stderr}');

      await install([
        await makeArchive(
          'ro-2.0.zip',
          modFiles('Read Only', 'edge_ro', 'Read Only', '2.0'),
        ),
      ], shotName: 'readonly');
      await setSettings((it) => it.copyWith(keepLastNVersions: null));

      expect(versionsOf('edge_ro'), ['2.0']);
      expect(
        old.existsSync(),
        isFalse,
        reason: 'the old version should be removed with its read-only files',
      );
      expectTidy();
    });

    await s.step('replacing a mod while the game has one of its files open', () async {
      s.ignoreLogErrors.addAll([
        'Failed to delete existing variant',
        'Error extracting',
        'Error installing',
        'Unable to delete',
      ]);
      await install([
        await makeArchive(
          'locked.zip',
          modFiles('Locked', 'edge_lock', 'Locked', '1.0', extraFiles: 30),
        ),
      ]);
      final folder = Directory(p.join(modsDir.path, 'Locked-1.0'));
      // Dart opens files without letting others delete them, as the game's
      // Java does with a jar it has loaded.
      final held = File(p.join(folder.path, 'data', 'file_15.txt'))
          .openSync(mode: FileMode.append);
      List<String> seen;
      try {
        seen = await install(
          [
            await makeArchive(
              'locked_again.zip',
              modFiles('Locked', 'edge_lock', 'Locked', '1.0', extraFiles: 30),
            ),
          ],
          shotName: 'locked',
          onDialog: (text) async {
            if (!text.contains('Replace all already-present mods')) {
              return false;
            }
            await s.tap(s.text('Replace all already-present mods'));
            await s.tap(s.text('Install 1 mod'));
            return true;
          },
        );
      } finally {
        held.closeSync();
      }
      expect(versionsOf('edge_lock'), ['1.0'], reason: 'dialogs: $seen');
      expect(
        fileCount('Locked-1.0'),
        31,
        reason: 'the mod folder should be whole, old copy or new; '
            'dialogs: $seen',
      );
      expectTidy();
    });

    await s.step('keeping the folder name, an update while a file is open', () async {
      s.ignoreLogErrors.addAll([
        'Error moving files',
        'Unable to rename',
        'Error extracting',
        'Error installing',
      ]);
      await setSettings(
        (it) => it.copyWith(
          folderNamingSetting:
              FolderNamingSetting.doNotChangeNameForHighestVersion,
        ),
      );
      await install([
        await makeArchive(
          'held-1.0.zip',
          modFiles('Held', 'edge_held', 'Held', '1.0', extraFiles: 30),
        ),
      ]);
      final folder = Directory(p.join(modsDir.path, 'Held'));
      expect(fileCount('Held'), 31);
      final held = File(p.join(folder.path, 'data', 'file_15.txt'))
          .openSync(mode: FileMode.append);
      List<String> seen;
      try {
        seen = await install([
          await makeArchive(
            'held-2.0.zip',
            modFiles('Held', 'edge_held', 'Held', '2.0', extraFiles: 30),
          ),
        ], shotName: 'held');
      } finally {
        held.closeSync();
      }
      await s.shot('edge-held-after');
      // Whatever happened, version 1.0 must still be whole somewhere, and no
      // folder may hold a mix of the two.
      final v1 = variantOf('edge_held', '1.0');
      expect(v1, isNotNull, reason: 'version 1.0 lost; dialogs: $seen');
      expect(
        fileCount(p.basename(v1!.modFolder.path)),
        31,
        reason: 'version 1.0 is missing files; dialogs: $seen',
      );
      for (final name in foldersWithId('edge_held')) {
        final texts = Directory(p.join(modsDir.path, name))
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.txt'))
            .map((f) => f.readAsStringSync())
            .toList();
        expect(
          texts.any((t) => t.endsWith('1.0')) &&
              texts.any((t) => t.endsWith('2.0')),
          isFalse,
          reason: '$name holds files of both versions',
        );
      }
      await setSettings(
        (it) => it.copyWith(
          folderNamingSetting: FolderNamingSetting.allFoldersVersioned,
        ),
      );
      expectTidy();
    });

    await s.step('keeping the folder name, two updates in one batch', () async {
      await setSettings(
        (it) => it.copyWith(
          folderNamingSetting:
              FolderNamingSetting.doNotChangeNameForHighestVersion,
        ),
      );
      await install([
        await makeArchive(
          'race-1.0.zip',
          modFiles('Race', 'edge_race', 'Race', '1.0', extraFiles: 20),
        ),
      ]);
      expect(modFolders(), contains('Race'));

      final seen = await install(
        [
          await makeArchive(
            'race-2.0.zip',
            modFiles('Race', 'edge_race', 'Race', '2.0', extraFiles: 400),
          ),
          await makeArchive(
            'race-3.0.zip',
            modFiles('Race', 'edge_race', 'Race', '3.0', extraFiles: 400),
          ),
        ],
        shotName: 'race',
        onDialog: (text) async {
          if (!text.contains('Install 2 of 2 mods')) return false;
          await s.tap(s.text('Install 2 mods'));
          return true;
        },
      );
      await setSettings(
        (it) => it.copyWith(
          folderNamingSetting: FolderNamingSetting.allFoldersVersioned,
        ),
      );

      expect(
        seen.any((text) => text.contains('edge_race')),
        isFalse,
        reason: 'two versions of one mod need no id; dialogs: $seen',
      );
      expect(versionsOf('edge_race'), ['1.0', '2.0', '3.0'], reason: '$seen');
      for (final version in ['1.0', '2.0', '3.0']) {
        final v = variantOf('edge_race', version)!;
        final texts = v.modFolder
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.txt'))
            .map((f) => f.readAsStringSync())
            .toList();
        expect(
          texts.every((t) => t.endsWith(version)),
          isTrue,
          reason: '${v.modFolder.path} holds files of another version',
        );
      }
      expect(variantOf('edge_race', '3.0')!.modFolder.path, endsWith('Race'));
      expectTidy();
    });

    await s.step('two different mods with the same name in one batch', () async {
      final seen = await install(
        [
          await makeArchive(
            'clash_a.zip',
            modFiles('Clash', 'edge_clash_a', 'Clash', '1.0', extraFiles: 300),
          ),
          await makeArchive(
            'clash_b.zip',
            modFiles('Clash', 'edge_clash_b', 'Clash', '1.0', extraFiles: 300),
          ),
        ],
        shotName: 'clash',
        onDialog: (text) async {
          if (!text.contains('Install 2 of 2 mods')) return false;
          await s.tap(s.text('Install 2 mods'));
          return true;
        },
      );
      expect(
        seen.any(
          (text) =>
              text.contains('edge_clash_a') && text.contains('edge_clash_b'),
        ),
        isTrue,
        reason: 'the dialog should show each mod id; dialogs: $seen',
      );
      expect(foldersWithId('edge_clash_a'), hasLength(1), reason: '$seen');
      expect(foldersWithId('edge_clash_b'), hasLength(1), reason: '$seen');
      expect(versionsOf('edge_clash_a'), ['1.0']);
      expect(versionsOf('edge_clash_b'), ['1.0']);
      expectTidy();
    });

    await s.step('the same archive twice in one batch', () async {
      final archive = await makeArchive(
        'twice.zip',
        modFiles('Twice', 'edge_twice', 'Twice', '1.0'),
      );
      final seen = await install(
        [archive, archive],
        shotName: 'twice',
        onDialog: (text) async {
          if (!text.contains('Install 1 of 1 mods')) return false;
          await s.tap(s.text('Install 1 mod'));
          return true;
        },
      );
      expect(seen, hasLength(1), reason: 'dialogs: $seen');
      expect(versionsOf('edge_twice'), ['1.0']);
      expect(foldersWithId('edge_twice'), hasLength(1));
      expectTidy();
    });

    await s.step('unticking one of two mods installs only the other', () async {
      final seen = await install(
        [
          await makeArchive('pick.zip', {
            ...modFiles('Pack/Pick One', 'edge_pick_1', 'Pick One', '1.0'),
            ...modFiles('Pack/Pick Two', 'edge_pick_2', 'Pick Two', '1.0'),
          }),
        ],
        shotName: 'pick',
        onDialog: (text) async {
          if (!text.contains('Install 2 of 2 mods')) return false;
          await s.tap(s.text('Pick Two'));
          await s.waitFor(s.text('Install 1 of 2 mods'));
          await s.tap(s.text('Install 1 mod'));
          return true;
        },
      );
      expect(seen, hasLength(1), reason: 'dialogs: $seen');
      expect(versionsOf('edge_pick_1'), ['1.0']);
      expect(versionsOf('edge_pick_2'), isEmpty);
      expectTidy();
    });

    await s.step('a mod with another mod inside it', () async {
      final seen = await install(
        [
          await makeArchive('nested.zip', {
            ...modFiles('Outer', 'edge_outer', 'Outer', '1.0', extraFiles: 3),
            ...modFiles(
              'Outer/extras/Inner',
              'edge_inner',
              'Inner',
              '1.0',
              extraFiles: 3,
            ),
          }),
        ],
        shotName: 'nested',
        onDialog: (text) async {
          if (!text.contains('Install 2 of 2 mods')) return false;
          await s.tap(s.text('Install 2 mods'));
          return true;
        },
      );
      expect(versionsOf('edge_outer'), ['1.0'], reason: '$seen');
      expect(versionsOf('edge_inner'), ['1.0']);
      expect(fileCount('Inner-1.0'), 4);
      expectTidy();
    });

    await s.step('a second install starts while the first is running', () async {
      final big = await makeArchive(
        'first.zip',
        modFiles('First', 'edge_first', 'First', '1.0', extraFiles: 1500),
      );
      final small = await makeArchive(
        'second.zip',
        modFiles('Second', 'edge_second', 'Second', '1.0'),
      );
      final notifier = s.read(batchInstallationProvider.notifier);
      var firstDone = false;
      var secondDone = false;
      unawaited(notifier.create([big]).whenComplete(() => firstDone = true));
      await s.wait(const Duration(milliseconds: 300));
      unawaited(notifier.create([small]).whenComplete(() => secondDone = true));
      await s.waitUntil(
        () => (firstDone && secondDone) || dialogs.evaluate().isNotEmpty,
        timeout: const Duration(seconds: 90),
        what: 'both installs to finish',
      );
      final dialog = dialogText();
      if (dialog.isNotEmpty) await s.shot('edge-late-dialog');
      await closeDialogs();
      await s.waitUntil(
        () => firstDone && secondDone,
        timeout: const Duration(seconds: 90),
        what: 'both installs to finish',
      );
      await s.waitUntilLogIsQuiet();
      expect(dialog, isEmpty, reason: 'unexpected dialog');
      expect(versionsOf('edge_first'), ['1.0']);
      expect(versionsOf('edge_second'), ['1.0']);
      expect(fileCount('First-1.0'), 1501);
      expectTidy();
    });

    await s.step('installing an older version leaves the newer one enabled', () async {
      await install([
        await makeArchive(
          'down-2.0.zip',
          modFiles('Down', 'edge_down', 'Down', '2.0'),
        ),
      ]);
      await enable('edge_down', '2.0');
      await install([
        await makeArchive(
          'down-1.0.zip',
          modFiles('Down', 'edge_down', 'Down', '1.0'),
        ),
      ]);
      expect(versionsOf('edge_down'), ['1.0', '2.0']);
      expect(enabledVersionOf('edge_down'), '2.0');
      expect(foldersWithId('edge_down'), hasLength(2));
      expectTidy();
    });

    await s.step('the activity row shows the version, the icon and the file count', () async {
      // Version 1.0 has an icon, so the update has one to show while its own
      // files are still being unpacked.
      const onePixelPng =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      await install([
        makeRawZip('iconic-1.0.zip', {
          for (final file in modFiles(
            'Iconic',
            'edge_iconic',
            'Iconic',
            '1.0',
          ).entries)
            file.key: utf8.encode(file.value),
          'Iconic/icon.png': base64Decode(onePixelPng),
        }),
      ]);
      expect(versionsOf('edge_iconic'), ['1.0']);
      expect(variantOf('edge_iconic', '1.0')!.iconFilePath, isNotNull);

      final row = find.byType(BatchEntryTile);
      String? countText;
      var sawVersion = false;
      var sawIcon = false;
      await install(
        [
          await makeArchive(
            'iconic-2.0.zip',
            modFiles('Iconic', 'edge_iconic', 'Iconic', '2.0', extraFiles: 3000),
          ),
        ],
        whileRunning: () async {
          if (countText != null || row.evaluate().isEmpty) return;
          final texts = find
              .descendant(of: row, matching: find.byType(Text))
              .evaluate()
              .map((e) => (e.widget as Text).data ?? '')
              .toList();
          final count = texts
              .where((t) => t.startsWith('Extracting ') && t.endsWith(' files'))
              .firstOrNull;
          if (count == null) return;
          countText = count;
          sawVersion = texts.contains('2.0');
          sawIcon = find
              .descendant(of: row, matching: find.byType(ModIcon))
              .evaluate()
              .isNotEmpty;
          await s.shot('edge-activity-row');
        },
      );
      expect(
        countText,
        matches(RegExp(r'^Extracting [\d,]+ of 3,00\d files$')),
        reason: 'the row should count files while extracting',
      );
      expect(sawVersion, isTrue, reason: 'the row should show version 2.0');
      expect(sawIcon, isTrue, reason: "the row should show 1.0's icon");
      expect(versionsOf('edge_iconic'), ['1.0', '2.0']);
      expectTidy();
    });

    await s.step('one enabled mod_info.json per enabled mod after all this', () async {
      // An enabled mod must have exactly one folder with a mod_info.json, or
      // the game sees it twice. A disabled mod may have several.
      final enabledIds = enabledModsOnDisk().toSet();
      final active = <String, List<String>>{};
      for (final folder in modsDir.listSync().whereType<Directory>()) {
        final file = File(p.join(folder.path, 'mod_info.json'));
        if (!file.existsSync()) continue;
        final match = RegExp(
          r'"id"\s*:\s*"([^"]+)"',
        ).firstMatch(file.readAsStringSync());
        if (match == null || !enabledIds.contains(match.group(1))) continue;
        active.putIfAbsent(match.group(1)!, () => []).add(p.basename(folder.path));
      }
      final doubled = {
        for (final e in active.entries)
          if (e.value.length > 1) e.key: e.value,
      };
      expect(doubled, isEmpty, reason: 'mods with two active folders');
      // Every enabled mod in enabled_mods.json is installed.
      final ids = variants().map((v) => v.modInfo.id).toSet();
      expect(
        enabledModsOnDisk().where((id) => !ids.contains(id)),
        isEmpty,
        reason: 'enabled_mods.json names mods that are not installed',
      );
      await s.shot('edge-final-list');
    });

    await s.step('nothing left in the temp folder', () async {
      final leftovers = [
        for (final path in tempFolders().difference(tempBefore))
          if (Directory(path)
              .listSync(recursive: true)
              .whereType<File>()
              .any((f) => p.basename(f.path).toLowerCase() == 'mod_info.json'))
            path,
      ];
      expect(leftovers, isEmpty, reason: 'temp folders with mod files');
    });
  });
}
