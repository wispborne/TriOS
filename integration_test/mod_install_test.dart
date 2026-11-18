// Installs mods from archives and folders in the running app, and checks
// what lands in the mods folder and in the mod list. Run it with the
// trios-smoke skill, on a sandbox that has LazyLib:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh sandbox <sandbox> --game <game folder> --mod lw_lazylib
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <sandbox> integration_test/mod_install_test.dart
//
// The test makes its own small mods, so nothing is downloaded.

import 'dart:async';
import 'dart:io';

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
import 'package:trios/widgets/tooltip_frame.dart';
import 'package:window_manager/window_manager.dart';

import 'support/smoke.dart';

void main() {
  smokeTest('mods install from archives and folders', (s) async {
    late Directory modsDir;
    late Directory workDir;
    late SevenZip sevenZip;
    var nextId = 0;

    /// Files of a small mod, as "path in the archive" -> content.
    Map<String, String> modFiles(
      String folder,
      String id,
      String name,
      String version, {
      int extraFiles = 20,
    }) => {
      '$folder/mod_info.json':
          '{"id": "$id", "name": "$name", "version": "$version", '
          '"gameVersion": "0.98a", "author": "smoke"}',
      '$folder/data/hulls/ship_data.csv': 'name,id',
      for (var i = 0; i < extraFiles; i++)
        '$folder/data/file_$i.txt': 'file $i of $id $version',
    };

    /// Writes [files] to a new folder and returns it.
    Directory writeFiles(
      Map<String, String> files, {
      List<String> emptyFolders = const [],
    }) {
      final folder = Directory(p.join(workDir.path, 'stage_${nextId++}'));
      for (final entry in files.entries) {
        File(p.join(folder.path, entry.key))
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      for (final empty in emptyFolders) {
        Directory(p.join(folder.path, empty)).createSync(recursive: true);
      }
      return folder;
    }

    Future<File> makeArchive(
      String name,
      Map<String, String> files, {
      List<String> emptyFolders = const [],
      List<String> extraArgs = const ['-mx1'],
    }) async {
      final staging = writeFiles(files, emptyFolders: emptyFolders);
      final archive = File(p.join(workDir.path, name));
      await sevenZip.createArchive(archive, [
        File(p.join(staging.path, '*')),
      ], extraArgs: extraArgs);
      return archive;
    }

    /// Runs [work] to its end while the app keeps drawing.
    Future<void> finish(Future<void> work, String what) async {
      var done = false;
      Object? error;
      unawaited(
        work.then(
          (_) => done = true,
          onError: (Object e) {
            error = e;
            done = true;
          },
        ),
      );
      await s.waitUntil(
        () => done,
        timeout: const Duration(seconds: 90),
        what: what,
      );
      expect(error, isNull, reason: what);
    }

    /// Installs [sources]. [answer] deals with the dialog, when one opens.
    Future<void> install(
      List<FileSystemEntity> sources, {
      Future<void> Function()? answer,
    }) async {
      final installing = s
          .read(batchInstallationProvider.notifier)
          .create(sources);
      if (answer != null) await answer();
      await finish(installing, 'the install to finish');
      // The mods folder watcher reloads a moment after the last change.
      await s.waitUntilLogIsQuiet();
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

    int fileCount(String folderName) => Directory(
      p.join(modsDir.path, folderName),
    ).listSync(recursive: true).whereType<File>().length;

    /// Nothing temporary is left in the mods folder, and every mod in the
    /// list is a folder directly inside it.
    void expectTidy() {
      expect(
        modFolders().where((name) => name.startsWith('TriOS-temp')),
        isEmpty,
        reason: 'temporary folder left in the mods folder',
      );
      for (final variant in variants()) {
        expect(
          p.equals(variant.modFolder.parent.path, modsDir.path),
          isTrue,
          reason: 'mod listed from ${variant.modFolder.path}',
        );
        expect(variant.modFolder.existsSync(), isTrue);
      }
      final ids = variants().map((v) => v.smolId).toList();
      expect(ids.toSet().length, ids.length, reason: 'a mod is listed twice');
    }

    await s.step('starts with LazyLib only', () async {
      await s.openTab(TriOSTools.modManager);
      await s.waitUntil(
        () => variants().any((v) => v.modInfo.id == 'lw_lazylib'),
        what: 'LazyLib in the mod list',
      );
      modsDir = s.read(AppState.modsFolder).value!;
      expect(modsDir.path, startsWith(s.dataDir.parent.path));
      workDir = Directory(p.join(s.dataDir.parent.path, 'install-work'))
        ..createSync();
      sevenZip = s.read(archiveProvider).requireValue as SevenZip;
      expect(variants(), hasLength(1));
      // The "Mods installed" popup stays up for this long after the last
      // install. A minute keeps it up for the whole run, so it ends up with a
      // row for every mod installed here.
      //
      // Not awaited: TriOS saves other settings while it starts, and a save
      // that comes within 300 ms of this one leaves this one's future
      // unfinished forever. The setting itself changes at once.
      unawaited(
        s
            .read(appSettings.notifier)
            .update((settings) => settings.copyWith(toastDurationSeconds: 60)),
      );
      await s.waitUntil(
        () => s.read(appSettings).toastDurationSeconds == 60,
        what: 'the setting to change',
      );
    });

    await s.step('a new mod installs from a zip', () async {
      final archive = await makeArchive(
        'fake_a-1.0.zip',
        modFiles('Fake Mod A', 'fake_a', 'Fake Mod A', '1.0', extraFiles: 300),
        emptyFolders: ['Fake Mod A/saves/common'],
      );
      await install([archive]);

      expect(modFolders(), contains('Fake Mod A-1.0'));
      expect(fileCount('Fake Mod A-1.0'), 302);
      expect(
        Directory(
          p.join(modsDir.path, 'Fake Mod A-1.0', 'saves', 'common'),
        ).existsSync(),
        isTrue,
        reason: 'empty folder from the archive',
      );
      expect(versionsOf('fake_a'), ['1.0']);
      expect(variants(), hasLength(2));
      expectTidy();
      await s.waitFor(s.textHas('Fake Mod A'));
      await s.shot('install-01-new-mod');
    });

    await s.step('an update keeps both versions and switches to the new one', () async {
      final mod = s.read(AppState.mods).firstWhere((m) => m.id == 'fake_a');
      await finish(
        s
            .read(modManager.notifier)
            .changeActiveModVariant(mod, mod.modVariants.single),
        'Fake Mod A to be enabled',
      );
      await s.waitUntil(
        () =>
            s
                .read(AppState.mods)
                .firstWhere((m) => m.id == 'fake_a')
                .findFirstEnabled !=
            null,
        what: 'Fake Mod A enabled',
      );

      final archive = await makeArchive(
        'fake_a-2.0.zip',
        modFiles('Fake Mod A', 'fake_a', 'Fake Mod A', '2.0', extraFiles: 300),
      );
      await install([archive]);

      expect(versionsOf('fake_a'), ['1.0', '2.0']);
      expect(fileCount('Fake Mod A-1.0'), 302);
      expect(fileCount('Fake Mod A-2.0'), 302);
      final updated = s.read(AppState.mods).firstWhere((m) => m.id == 'fake_a');
      expect(updated.findFirstEnabled?.modInfo.version.toString(), '2.0');
      expectTidy();
    });

    await s.step('with one version kept, an update removes the old ones', () async {
      await finish(
        s
            .read(appSettings.notifier)
            .update((settings) => settings.copyWith(keepLastNVersions: 1)),
        'the setting to change',
      );
      final archive = await makeArchive(
        'fake_a-3.0.zip',
        modFiles('Fake Mod A', 'fake_a', 'Fake Mod A', '3.0', extraFiles: 300),
      );
      await install([archive]);

      expect(
        modFolders().where((name) => name.startsWith('Fake Mod A')),
        ['Fake Mod A-3.0'],
      );
      expect(versionsOf('fake_a'), ['3.0']);
      final updated = s.read(AppState.mods).firstWhere((m) => m.id == 'fake_a');
      expect(updated.findFirstEnabled?.modInfo.version.toString(), '3.0');
      expectTidy();
    });

    await s.step('mod_info.json at the archive root', () async {
      final files = modFiles('.', 'rootless', 'Rootless Mod', '1.0');
      final archive = await makeArchive('rootless-1.0.zip', {
        for (final entry in files.entries) entry.key.substring(2): entry.value,
      });
      await install([archive]);

      expect(modFolders(), contains('Rootless Mod-1.0'));
      expect(fileCount('Rootless Mod-1.0'), 22);
      expect(versionsOf('rootless'), ['1.0']);
      expectTidy();
    });

    await s.step('two mods in one archive ask first, then both install', () async {
      final archive = await makeArchive('two_mods.zip', {
        ...modFiles('Pack/Mod B', 'fake_b', 'Fake Mod B', '1.0'),
        ...modFiles('Pack/Mod C', 'fake_c', 'Fake Mod C', '1.0'),
      });
      await install(
        [archive],
        answer: () async {
          await s.waitFor(s.text('Install 2 of 2 mods'));
          await s.shot('install-02-two-mods-dialog');
          await s.tap(s.text('Install 2 mods'));
        },
      );

      expect(fileCount('Fake Mod B-1.0'), 22);
      expect(fileCount('Fake Mod C-1.0'), 22);
      expect(versionsOf('fake_b'), ['1.0']);
      expect(versionsOf('fake_c'), ['1.0']);
      expectTidy();
    });

    await s.step('installing the same version again replaces it', () async {
      File(
        p.join(modsDir.path, 'Fake Mod B-1.0', 'left_over.txt'),
      ).writeAsStringSync('from the old copy');
      final archive = await makeArchive(
        'fake_b-again.zip',
        modFiles('Mod B', 'fake_b', 'Fake Mod B', '1.0'),
      );
      await install(
        [archive],
        answer: () async {
          await s.waitFor(s.text('Replace all already-present mods'));
          await s.shot('install-03-replace-dialog');
          await s.tap(s.text('Replace all already-present mods'));
          await s.tap(s.text('Install 1 mod'));
        },
      );

      expect(versionsOf('fake_b'), ['1.0']);
      expect(fileCount('Fake Mod B-1.0'), 22);
      expect(
        File(
          p.join(modsDir.path, 'Fake Mod B-1.0', 'left_over.txt'),
        ).existsSync(),
        isFalse,
        reason: 'the old copy should be gone',
      );
      expectTidy();
    });

    await s.step('a file that is not an archive leaves nothing behind', () async {
      // TriOS logs this as an error on purpose: the file cannot be read.
      s.ignoreLogErrors.add('Error scanning source');
      final before = modFolders();
      final notAnArchive = File(p.join(workDir.path, 'broken.zip'))
        ..writeAsStringSync('<html><body>Not found</body></html>');
      await install(
        [notAnArchive],
        answer: () async {
          await s.waitFor(s.text("Unable to install this file"));
          await s.shot('install-04-broken-archive');
          await s.tap(s.text('Cancel'));
        },
      );

      expect(modFolders(), before);
      expectTidy();
    });

    await s.step('a password-protected archive reports an error', () async {
      final before = modFolders();
      final files = modFiles('Locked', 'fake_locked', 'Locked Mod', '1.0');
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
        await install(
          [archive],
          answer: () async {
            await s.waitFor(
              s.textHas('The archive is password-protected'),
              timeout: const Duration(seconds: 20),
            );
            await s.shot('install-04b-${p.basename(archive.path)}');
            await s.tap(s.text('Cancel'));
            await s.waitGone(s.text("Unable to install this file"));
          },
        );
      }

      expect(modFolders(), before);
      expectTidy();
    });

    await s.step('a mod installs from a folder', () async {
      final source = writeFiles(
        modFiles('Folder Mod', 'fake_folder', 'Folder Mod', '1.0'),
      );
      await install([Directory(p.join(source.path, 'Folder Mod'))]);

      expect(modFolders(), contains('Folder Mod-1.0'));
      expect(fileCount('Folder Mod-1.0'), 22);
      expect(versionsOf('fake_folder'), ['1.0']);
      expectTidy();
    });

    await s.step('keeping the folder name, an update moves the old version aside', () async {
      await finish(
        s
            .read(appSettings.notifier)
            .update(
              (settings) => settings.copyWith(
                keepLastNVersions: null,
                folderNamingSetting:
                    FolderNamingSetting.doNotChangeNameForHighestVersion,
              ),
            ),
        'the settings to change',
      );
      await install([
        await makeArchive(
          'keeper-1.0.7z',
          modFiles('Keeper', 'fake_keep', 'Keeper Mod', '1.0'),
        ),
      ]);
      expect(modFolders(), contains('Keeper'));
      expect(versionsOf('fake_keep'), ['1.0']);

      await install([
        await makeArchive('keeper-2.0.7z', {
          ...modFiles('Keeper', 'fake_keep', 'Keeper Mod', '2.0'),
          'Keeper/data/new_in_2.txt': 'new',
        }),
      ]);

      expect(versionsOf('fake_keep'), ['1.0', '2.0']);
      final newest = variants().firstWhere(
        (v) => v.modInfo.id == 'fake_keep' && '${v.modInfo.version}' == '2.0',
      );
      expect(p.basename(newest.modFolder.path), 'Keeper');
      expect(fileCount('Keeper'), 23);
      expect(fileCount('Keeper Mod-1.0'), 22);
      expectTidy();
    });

    await s.step('never changing folder names, an update goes over the old folder', () async {
      await finish(
        s
            .read(appSettings.notifier)
            .update(
              (settings) => settings.copyWith(
                folderNamingSetting: FolderNamingSetting.doNotChangeNamesEver,
              ),
            ),
        'the setting to change',
      );
      await install([
        await makeArchive(
          'same-1.0.zip',
          modFiles('Same Folder', 'fake_same', 'Same Mod', '1.0'),
        ),
      ]);
      expect(modFolders(), contains('Same Folder'));
      File(
        p.join(modsDir.path, 'Same Folder', 'my_notes.txt'),
      ).writeAsStringSync('mine');

      await install([
        await makeArchive('same-2.0.zip', {
          ...modFiles('Same Folder', 'fake_same', 'Same Mod', '2.0'),
          'Same Folder/data/new_in_2.txt': 'new',
        }),
      ]);

      // The new version is unzipped over the old one, as by hand: its files
      // replace the old ones, and other files in the folder stay.
      expect(versionsOf('fake_same'), ['2.0']);
      expect(fileCount('Same Folder'), 24);
      expect(
        File(p.join(modsDir.path, 'Same Folder', 'my_notes.txt')).existsSync(),
        isTrue,
      );
      expectTidy();
    });

    await s.step('six archives at once, each with a long list of files', () async {
      await finish(
        s
            .read(appSettings.notifier)
            .update(
              (settings) => settings.copyWith(
                concurrentExtractions: 6,
                folderNamingSetting: FolderNamingSetting.allFoldersVersioned,
              ),
            ),
        'the setting to change',
      );
      // 600 files is enough names that TriOS hands them to 7-Zip in a list
      // file and not on the command line.
      await install(
        [
          for (var mod = 0; mod < 6; mod++)
            await makeArchive(
              'crowd_$mod.zip',
              modFiles(
                'Crowd $mod',
                'fake_crowd_$mod',
                'Crowd Mod $mod',
                '1.0',
                extraFiles: 600,
              ),
            ),
        ],
        answer: () async {
          await s.waitFor(s.text('Install 6 of 6 mods'));
          await s.tap(s.text('Install 6 mods'));
        },
      );

      for (var mod = 0; mod < 6; mod++) {
        expect(versionsOf('fake_crowd_$mod'), ['1.0']);
        expect(fileCount('Crowd Mod $mod-1.0'), 602);
      }
      expectTidy();
    });

    await s.step('two versions of one mod in one batch are both kept', () async {
      await finish(
        s
            .read(appSettings.notifier)
            .update((settings) => settings.copyWith(keepLastNVersions: 1)),
        'the setting to change',
      );
      await install(
        [
          // The older version is the big one, so it finishes last.
          await makeArchive(
            'pair-1.0.zip',
            modFiles('Pair', 'fake_pair', 'Pair Mod', '1.0', extraFiles: 2500),
          ),
          await makeArchive(
            'pair-2.0.zip',
            modFiles('Pair', 'fake_pair', 'Pair Mod', '2.0', extraFiles: 10),
          ),
        ],
        answer: () async {
          await s.waitFor(s.text('Install 2 of 2 mods'));
          await s.tap(s.text('Install 2 mods'));
        },
      );

      expect(versionsOf('fake_pair'), ['1.0', '2.0']);
      expectTidy();
      await finish(
        s
            .read(appSettings.notifier)
            .update((settings) => settings.copyWith(keepLastNVersions: null)),
        'the setting to change',
      );
    });

    await s.step('the "Mods installed" popup fits in the window and scrolls', () async {
      final popup = find.ancestor(
        of: find.text('Mods installed'),
        matching: find.byType(TooltipFrame),
      );
      expect(popup, findsOneWidget);
      final popupRect = s.tester.getRect(popup);
      final windowHeight =
          s.tester.view.physicalSize.height / s.tester.view.devicePixelRatio;
      expect(popupRect.bottom, lessThanOrEqualTo(windowHeight));

      // By now it lists more mods than fit, so the rows have to scroll.
      final rows = s.tester
          .state<ScrollableState>(
            find.descendant(of: popup, matching: find.byType(Scrollable)),
          )
          .position;
      expect(
        rows.maxScrollExtent,
        greaterThan(0),
        reason: 'the popup should have more rows than fit',
      );
      expect(rows.pixels, 0);
      await s.shot('install-07-popup-top');

      await s.scrollAt(popupRect.center, 3000);
      await s.waitUntil(
        () => rows.pixels == rows.maxScrollExtent,
        what: 'the popup to scroll to its last row',
      );
      await s.shot('install-08-popup-scrolled');

      // In a shorter window the popup gets shorter with it, and grows back.
      double pageHeight() =>
          s.tester.view.physicalSize.height / s.tester.view.devicePixelRatio;
      final windowSize = await windowManager.getSize();
      await windowManager.setSize(Size(windowSize.width, 700));
      await s.waitUntil(
        () => pageHeight() < windowHeight,
        what: 'the window to get shorter',
      );
      await s.wait(const Duration(milliseconds: 300));
      expect(s.tester.getRect(popup).bottom, lessThanOrEqualTo(pageHeight()));
      await windowManager.setSize(windowSize);
      await s.waitUntil(
        () => pageHeight() == windowHeight,
        what: 'the window to get back to its size',
      );
      await s.wait(const Duration(milliseconds: 300));
      expect(s.tester.getRect(popup).bottom, popupRect.bottom);
      // Off the popup, so it does not show a tooltip in later pictures.
      await s.moveMouse(const Offset(600, 60));
    });

    await s.step('folder names 7-Zip or Windows cannot take as they are', () async {
      await finish(
        s
            .read(appSettings.notifier)
            .update(
              (settings) => settings.copyWith(
                folderNamingSetting: FolderNamingSetting.allFoldersVersioned,
              ),
            ),
        'the setting to change',
      );
      await install([
        await makeArchive(
          'dash.zip',
          modFiles('-Dash Mod', 'fake_dash', 'Dash Mod', '1.0'),
        ),
      ]);
      await install([
        await makeArchive(
          'at.zip',
          modFiles('@At Mod', 'fake_at', 'At Mod', '1.0'),
        ),
      ]);
      // A folder cannot be named "Dot Mod." on Windows, so it gets that
      // name inside the archive.
      final dotArchive = await makeArchive(
        'dot.zip',
        modFiles('Dot Mod', 'fake_dot', 'Dot Mod', '1.0'),
      );
      final renamed = await Process.run(sevenZip.sevenZipExecutable.path, [
        'rn',
        dotArchive.path,
        '--',
        'Dot Mod',
        'Dot Mod.',
      ]);
      expect(renamed.exitCode, 0);
      await install([dotArchive]);

      expect(fileCount('Dash Mod-1.0'), 22);
      expect(fileCount('At Mod-1.0'), 22);
      expect(fileCount('Dot Mod-1.0'), 22);
      expect(versionsOf('fake_dash'), ['1.0']);
      expect(versionsOf('fake_at'), ['1.0']);
      expect(versionsOf('fake_dot'), ['1.0']);
      expectTidy();
    });

    await s.step('a damaged archive reports an error and leaves nothing behind', () async {
      // TriOS logs these on purpose: the archive cannot be unpacked.
      s.ignoreLogErrors.addAll([
        'Error extracting file',
        'Error installing mod',
        '7z extraction failed',
        'CRC Failed',
      ]);
      // Stored without compression, so the marker text is in the archive as
      // it is. Changing it there breaks every file's checksum.
      const marker = 'MARKERMARKERMARKER';
      final archive = await makeArchive(
        'damaged.zip',
        {
          for (final entry in modFiles(
            'Damaged',
            'fake_damaged',
            'Damaged Mod',
            '1.0',
            extraFiles: 200,
          ).entries)
            entry.key: entry.key.endsWith('.txt')
                ? '$marker ${entry.value}'
                : entry.value,
        },
        extraArgs: ['-mx0'],
      );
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

      final before = modFolders();
      await install(
        [archive],
        answer: () async {
          await s.waitFor(
            s.textHas('There was an error while installing'),
            timeout: const Duration(seconds: 40),
          );
          // The error is hundreds of lines long. It scrolls in its own box,
          // so this line above it and the Close button below it stay in view.
          await s.waitFor(
            s.text('Check the TriOS logs for more information.'),
          );
          await s.waitFor(s.text('Close'));
          await s.shot('install-05-damaged-archive');
          await s.pressKey(LogicalKeyboardKey.escape);
        },
      );

      expect(modFolders(), before);
      expect(versionsOf('fake_damaged'), isEmpty);
      expectTidy();
      await s.shot('install-06-all-installed');
    });
  });
}
