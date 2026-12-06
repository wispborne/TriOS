// A wide pass over mod installation, done the way users do it: drag-drop of
// archives, folders and loose files, Add Mod(s) with a mod_info.json, and
// download links. Each step records what TriOS did (dialogs, folders, mod
// list, enabled mods, log errors) into out/blind-report.txt, and fails only
// on things that are wrong whatever the design: temporary folders left
// behind, a mod listed twice, a source the user dropped being damaged.
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh sandbox <box> --game <game folder> --mod lw_lazylib
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <box> integration_test/mod_install_blind_test.dart
//
// Downloads come from a server on this computer, so nothing leaves it.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:trios/compression/archive.dart';
import 'package:trios/compression/seven_zip/seven_zip.dart';
import 'package:trios/mod_manager/batch_installation/batch_installation_notifier.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/download_manager/download_manager.dart';
import 'package:trios/trios/download_manager/download_status.dart';
import 'package:trios/trios/navigation.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';

import 'support/smoke.dart';

const gameVersion = '0.98.5a-RC4';

/// What to do with a dialog: gets its number (0 for the first) and its text.
typedef DialogAnswer = Future<void> Function(int index, String text);

void main() {
  smokeTest('mod installation, wide pass', (s) async {
    late Directory modsDir;
    late Directory workDir;
    late SevenZip sevenZip;
    late File report;
    late HttpServer server;
    late ProviderContainer container;
    final served = <String, File>{};
    var nextId = 0;

    void note(String line) {
      report.writeAsStringSync('$line\n', mode: FileMode.append);
      print('BLIND $line');
    }

    // ------------------------------------------------------------ helpers

    Map<String, String> modInfo(
      String folder,
      String id,
      String name,
      String version, {
      int extraFiles = 5,
    }) => {
      '${folder.isEmpty ? '' : '$folder/'}mod_info.json':
          '{"id": "$id", "name": "$name", "version": "$version", '
          '"gameVersion": "$gameVersion", "author": "smoke", '
          '"description": "test mod"}',
      for (var i = 0; i < extraFiles; i++)
        '${folder.isEmpty ? '' : '$folder/'}data/file_$i.txt':
            'file $i of $id $version',
    };

    Directory writeFiles(
      Map<String, Object> files, {
      String? name,
      List<String> emptyFolders = const [],
    }) {
      final folder = Directory(
        p.join(workDir.path, name ?? 'stage_${nextId++}'),
      )..createSync(recursive: true);
      for (final entry in files.entries) {
        final file = File(p.join(folder.path, entry.key))
          ..createSync(recursive: true);
        final value = entry.value;
        if (value is List<int>) {
          file.writeAsBytesSync(value);
        } else {
          file.writeAsStringSync(value as String);
        }
      }
      for (final empty in emptyFolders) {
        Directory(p.join(folder.path, empty)).createSync(recursive: true);
      }
      return folder;
    }

    Future<File> makeArchive(
      String name,
      Map<String, Object> files, {
      List<String> extraArgs = const ['-mx1'],
    }) async {
      final staging = writeFiles(files);
      final dir = Directory(p.join(workDir.path, 'archives_${nextId++}'))
        ..createSync();
      final archive = File(p.join(dir.path, name));
      await sevenZip.createArchive(archive, [
        File(p.join(staging.path, '*')),
      ], extraArgs: extraArgs);
      return archive;
    }

    List<String> modFolders() =>
        modsDir
            .listSync()
            .whereType<Directory>()
            .map((d) => p.basename(d.path))
            .toList()
          ..sort();

    List<ModVariant> variants() => s.read(AppState.modVariants).value ?? [];

    List<String> enabledIds() =>
        (s.read(AppState.enabledModsFile).value?.enabledMods.toList() ?? [])
          ..sort();

    String enabledVariantOf(String id) {
      final mod = s.read(AppState.mods).where((m) => m.id == id).firstOrNull;
      return mod?.findFirstEnabled?.modInfo.version.toString() ?? '(none)';
    }

    List<String> versionsOf(String id) =>
        variants()
            .where((v) => v.modInfo.id == id)
            .map((v) => v.modInfo.version.toString())
            .toList()
          ..sort();

    int fileCount(Directory dir) => dir.existsSync()
        ? dir.listSync(recursive: true).whereType<File>().length
        : -1;

    // find.byType(Dialog) matches nothing in this test, though the app's
    // dialogs are Dialog widgets. Matching by the type's name works.
    Finder named(Set<String> types) => find.byWidgetPredicate(
      (w) => types.contains(w.runtimeType.toString()),
    );

    Finder dialogs() => named({'Dialog'});

    bool dialogOpen() => s.exists(dialogs());

    /// Text of what is on top: the open dialog, plus any popup.
    String topText() => s
        .screen()
        .where((i) => i.reachable && i.text.trim().isNotEmpty)
        .map((i) => '${i.kind}: ${i.text.replaceAll('\n', ' / ')}')
        .join('\n      ');

    Finder dialogButtons() => find.descendant(
      of: dialogs().last,
      matching: named({
        'TextButton',
        'FilledButton',
        'ElevatedButton',
        'OutlinedButton',
      }),
    );

    /// Presses the main button: the filled one when it is enabled, otherwise
    /// the last button.
    Future<void> pressMain() async {
      final filled = find.descendant(
        of: dialogs().last,
        matching: named({'FilledButton', 'ElevatedButton'}),
      );
      if (s.exists(filled)) {
        final dynamic button = filled.evaluate().first.widget;
        if (button.onPressed != null) {
          await s.tap(filled.first);
          return;
        }
      }
      final enabled = dialogButtons()
          .evaluate()
          .where((e) => (e.widget as dynamic).onPressed != null)
          .toList();
      if (enabled.isNotEmpty) {
        final box = enabled.last.renderObject! as RenderBox;
        await s.clickAt(box.localToGlobal(box.size.center(Offset.zero)));
      } else {
        await s.pressKey(LogicalKeyboardKey.escape);
      }
    }

    Future<void> pressText(String text) async {
      final f = find.descendant(of: dialogs().last, matching: s.text(text));
      if (s.exists(f)) {
        await s.tap(f.first);
      } else {
        note('    (no "$text" button; pressing the main button)');
        await pressMain();
      }
    }

    Future<void> answerMain(int i, String text) => pressMain();
    Future<void> answerCancel(int i, String text) => pressText('Cancel');

    /// Ticks "Replace all already-present mods" when it is shown and not
    /// ticked, then presses the main button.
    Future<void> answerReplace(int i, String text) async {
      final box = named({'CheckboxWithLabel'});
      bool? value() => (box.evaluate().first.widget as dynamic).value as bool?;
      if (s.exists(box)) {
        for (var tries = 0; tries < 3; tries++) {
          if (value() == true) break;
          await s.tap(s.text('Replace all already-present mods'));
          await s.wait(const Duration(milliseconds: 200));
        }
        note('    replace box now: ${value()}');
      } else {
        note('    (no replace box shown)');
      }
      await pressMain();
    }

    Future<void> closeEverything() async {
      for (var i = 0; i < 5 && dialogOpen(); i++) {
        await s.pressKey(LogicalKeyboardKey.escape);
        await s.wait(const Duration(milliseconds: 300));
      }
    }

    /// Starts [work], answers each dialog with [answer], and waits until the
    /// work is done and no dialog is left. Records every dialog.
    Future<void> drive(
      String id,
      Future<void> Function() work, {
      DialogAnswer? answer,
      Duration timeout = const Duration(seconds: 45),
      bool Function()? doneWhen,
    }) async {
      answer ??= answerMain;
      var done = false;
      Object? error;
      final timer = Stopwatch()..start();
      unawaited(
        Future.sync(work).then(
          (_) => done = true,
          onError: (Object e) {
            error = e;
            done = true;
          },
        ),
      );
      var dialogCount = 0;
      var quietSince = -1;
      while (timer.elapsed < timeout) {
        await s.wait(const Duration(milliseconds: 250));
        if (dialogOpen()) {
          // Let it finish opening before reading it.
          await s.wait(const Duration(milliseconds: 400));
          if (!dialogOpen()) continue;
          final text = topText();
          note('  dialog ${dialogCount + 1} at ${timer.elapsed.inSeconds}s:');
          note('      $text');
          await s.shot('$id-dialog${dialogCount + 1}');
          final answered = dialogs().evaluate().last.widget;
          await answer(dialogCount, text);
          dialogCount++;
          // Done when the answered dialog is gone, even if another one has
          // already opened in its place.
          final closeBy = DateTime.now().add(const Duration(seconds: 10));
          while (dialogOpen() &&
              dialogs().evaluate().any((e) => identical(e.widget, answered)) &&
              DateTime.now().isBefore(closeBy)) {
            await s.wait(const Duration(milliseconds: 100));
          }
          if (DateTime.now().isAfter(closeBy)) {
            note('  dialog still open 10s after the answer. On top:');
            note('      ${topText()}');
            await s.shot('$id-stuck');
            break;
          }
          quietSince = -1;
          continue;
        }
        final finished = doneWhen?.call() ?? done;
        if (finished) {
          // Give a late dialog (an error report) a moment to appear.
          if (quietSince < 0) quietSince = timer.elapsed.inMilliseconds;
          if (timer.elapsed.inMilliseconds - quietSince > 1500) break;
        }
      }
      if (timer.elapsed >= timeout) note('  TIMED OUT after $timeout');
      note(
        '  finished in ${(timer.elapsed.inMilliseconds / 1000).toStringAsFixed(1)}s, '
        '$dialogCount dialog(s)${error != null ? ', work threw: $error' : ''}',
      );
      await s.waitUntilLogIsQuiet();
    }

    /// What a drop does: files go to the batch together, each folder is its
    /// own install (lib/trios/drag_drop_handler.dart).
    Future<void> drop(List<FileSystemEntity> items) async {
      final files = items.whereType<File>().toList();
      final dirs = items.whereType<Directory>().toList();
      final futures = <Future<void>>[];
      // s.read goes through the tester, which must not be used while the
      // drive loop is pumping, so read through the container directly.
      final c = container;
      if (files.isNotEmpty) {
        futures.add(c.read(batchInstallationProvider.notifier).create(files));
      }
      for (final dir in dirs) {
        final download = c
            .read(downloadManager.notifier)
            .addInstallation(p.basename(dir.path), dir.path);
        futures.add(
          c
              .read(batchInstallationProvider.notifier)
              .create([dir], download: download),
        );
      }
      await Future.wait(futures);
    }

    /// What Add Mod(s) does with a picked mod_info.json
    /// (lib/widgets/add_new_mods_button.dart).
    Future<void> pickModInfo(File modInfoFile) async {
      final download = container
          .read(downloadManager.notifier)
          .addInstallation('mod_info.json', modInfoFile.path);
      await container
          .read(batchInstallationProvider.notifier)
          .create([modInfoFile.parent], download: download);
    }

    late List<String> foldersBefore;
    late List<String> enabledBefore;

    void before() {
      foldersBefore = modFolders();
      enabledBefore = enabledIds();
      s.takeNewLogErrors();
      s.takeUncaughtErrors();
    }

    /// Records the result, and fails on things that are always wrong.
    Future<void> after(String id) async {
      final now = modFolders();
      final added = now.where((f) => !foldersBefore.contains(f)).toList();
      final removed = foldersBefore.where((f) => !now.contains(f)).toList();
      note('  folders added: $added');
      if (removed.isNotEmpty) note('  folders REMOVED: $removed');
      final enabled = enabledIds();
      if (enabled.join() != enabledBefore.join()) {
        note('  enabled before: $enabledBefore');
        note('  enabled now:    $enabled');
      }
      final errors = s.takeNewLogErrors();
      for (final e in errors) {
        note('  log error: ${e.split('\n').take(3).join(' | ')}');
      }
      for (final e in s.takeUncaughtErrors()) {
        note('  UNCAUGHT: ${e.split('\n').first}');
      }
      await s.shot('$id-after');

      // Always wrong.
      final temp = now
          .where((n) => n.toLowerCase().contains('trios-temp'))
          .toList();
      s.check('$id: no temporary folder left', temp.isEmpty, detail: '$temp');
      // The mod list catches up with the folder a moment later.
      await s.waitUntil(() {
        final listed = variants().map((v) => v.modFolder.path).toSet();
        return variants().every((v) => v.modFolder.existsSync()) &&
            listed.length == variants().length;
      }, what: 'the mod list to match the mods folder');
      final ids = variants().map((v) => v.smolId).toList();
      s.check(
        '$id: no mod listed twice',
        ids.toSet().length == ids.length,
        detail: '$ids',
      );
      final strays = variants()
          .where((v) => !p.equals(v.modFolder.parent.path, modsDir.path))
          .map((v) => v.modFolder.path)
          .toList();
      s.check(
        '$id: every listed mod is directly in the mods folder',
        strays.isEmpty,
        detail: '$strays',
      );
    }

    /// One scenario: a heading in the report, the work, the result.
    Future<void> scenario(
      String id,
      String title,
      Future<void> Function() body,
    ) => s.step('$id $title', () async {
      await closeEverything();
      note('');
      note('== $id $title');
      before();
      try {
        await body();
      } finally {
        await closeEverything();
        await after(id);
      }
    });

    // --------------------------------------------------------------- setup

    await s.step('B-00 sandbox has only LazyLib', () async {
      await s.openTab(TriOSTools.modManager);
      await s.waitUntil(
        () => variants().any((v) => v.modInfo.id == 'lw_lazylib'),
        what: 'LazyLib in the mod list',
      );
      modsDir = s.read(AppState.modsFolder).value!;
      container = s.container;
      expect(modsDir.path, startsWith(s.dataDir.parent.path));
      expect(variants(), hasLength(1));
      workDir = Directory(p.join(s.dataDir.parent.path, 'install-work'));
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
      workDir.createSync();
      sevenZip = s.read(archiveProvider).requireValue as SevenZip;
      report = File(p.join(s.dataDir.parent.path, 'out', 'blind-report.txt'))
        ..writeAsStringSync('Mod install wide pass\n');
      unawaited(
        s
            .read(appSettings.notifier)
            .update((st) => st.copyWith(toastDurationSeconds: 4)),
      );

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final res = req.response;
        if (path.startsWith('/cd/')) {
          final file = served[path.substring(4)];
          res.headers.set(
            'content-disposition',
            'attachment; filename="${p.basename(file!.path)}"',
          );
          res.headers.contentType = ContentType.binary;
          await res.addStream(file.openRead());
        } else if (path.startsWith('/plain/')) {
          final file = served[p.basename(path)];
          if (file == null) {
            res.statusCode = 404;
          } else {
            res.headers.contentType = ContentType.binary;
            await res.addStream(file.openRead());
          }
        } else if (path == '/html') {
          res.headers.contentType = ContentType.html;
          res.write(
            '<html><body><h1>Download page</h1>'
            '<a href="x.zip">Click here</a></body></html>',
          );
        } else {
          res.statusCode = 404;
          res.write('not found');
        }
        await res.close();
      });
    });

    // ------------------------------------------------ archive layouts

    await scenario('B-01', 'zip, mod in one top folder', () async {
      final a = await makeArchive(
        'Alpha-1.0.zip',
        modInfo('Alpha', 'b_alpha', 'Alpha', '1.0'),
      );
      await drive('B-01', () => drop([a]));
      note('  alpha versions: ${versionsOf('b_alpha')}');
      s.check('B-01: Alpha installed', versionsOf('b_alpha').contains('1.0'));
      s.check('B-01: archive still there', a.existsSync());
    });

    await scenario('B-02', '7z, mod in one top folder', () async {
      final a = await makeArchive(
        'Bravo 1.0.7z',
        modInfo('Bravo', 'b_bravo', 'Bravo', '1.0'),
      );
      await drive('B-02', () => drop([a]));
      note('  bravo versions: ${versionsOf('b_bravo')}');
      s.check('B-02: Bravo installed', versionsOf('b_bravo').contains('1.0'));
    });

    await scenario('B-03', 'zip with mod_info.json at the root', () async {
      final a = await makeArchive(
        'charlie_mod_v1.zip',
        modInfo('', 'b_charlie', 'Charlie', '1.0'),
      );
      await drive('B-03', () => drop([a]));
      note('  charlie versions: ${versionsOf('b_charlie')}');
      s.check('B-03: Charlie installed', versionsOf('b_charlie').isNotEmpty);
    });

    await scenario('B-04', 'zip with an extra wrapper folder and a readme', () async {
      final a = await makeArchive('Delta-1.0.zip', {
        'README.txt': 'install by copying the folder',
        ...modInfo('Delta-1.0/Delta', 'b_delta', 'Delta', '1.0'),
      });
      await drive('B-04', () => drop([a]));
      final v = variants().where((v) => v.modInfo.id == 'b_delta').firstOrNull;
      note('  delta folder: ${v?.modFolder.path}');
      s.check('B-04: Delta installed', v != null);
      if (v != null) {
        s.check(
          'B-04: mod_info.json directly inside the installed folder',
          File(p.join(v.modFolder.path, 'mod_info.json')).existsSync(),
        );
      }
    });

    await scenario('B-05', 'zip made on a Mac (__MACOSX junk)', () async {
      final junk = List<int>.generate(200, (i) => (i * 37) % 256);
      final a = await makeArchive('Echo.zip', {
        ...modInfo('Echo', 'b_echo', 'Echo', '1.0'),
        '__MACOSX/Echo/._mod_info.json': junk,
        '__MACOSX/Echo/data/._file_0.txt': junk,
        'Echo/.DS_Store': junk,
      });
      await drive('B-05', () => drop([a]));
      final v = variants().where((v) => v.modInfo.id == 'b_echo').firstOrNull;
      s.check('B-05: Echo installed', v != null);
      note(
        '  __MACOSX in mods folder: '
        '${Directory(p.join(modsDir.path, '__MACOSX')).existsSync()}',
      );
    });

    await scenario('B-06', 'modpack zip with three mods', () async {
      final a = await makeArchive('My Modpack.zip', {
        ...modInfo('Pack/Foxtrot', 'b_foxtrot', 'Foxtrot', '1.0'),
        ...modInfo('Pack/Golf', 'b_golf', 'Golf', '2.3'),
        ...modInfo('Pack/Hotel', 'b_hotel', 'Hotel', '0.1'),
      });
      await drive('B-06', () => drop([a]));
      for (final id in ['b_foxtrot', 'b_golf', 'b_hotel']) {
        s.check('B-06: $id installed', versionsOf(id).isNotEmpty);
      }
    });

    await scenario('B-07', 'zip with no mod in it', () async {
      final a = await makeArchive('screenshots.zip', {
        'shot1.png': List<int>.generate(500, (i) => i % 256),
        'readme.txt': 'just pictures',
      });
      await drive('B-07', () => drop([a]));
    });

    await scenario('B-08', 'corrupt zip (random bytes)', () async {
      final f = File(p.join(workDir.path, 'broken download.zip'))
        ..writeAsBytesSync(
          List<int>.generate(4096, (_) => Random(1).nextInt(256)),
        );
      await drive('B-08', () => drop([f]));
      s.check('B-08: file still there', f.existsSync());
    });

    await scenario('B-09', 'a text file', () async {
      final f = File(p.join(workDir.path, 'notes.txt'))
        ..writeAsStringSync('hello');
      await drive('B-09', () => drop([f]));
    });

    await scenario('B-10', 'empty zip', () async {
      final f = File(p.join(workDir.path, 'empty.zip'))
        ..writeAsBytesSync([0x50, 0x4b, 0x05, 0x06, ...List.filled(18, 0)]);
      await drive('B-10', () => drop([f]));
    });

    await scenario('B-11', 'password-protected 7z', () async {
      final a = await makeArchive(
        'India-locked.7z',
        modInfo('India', 'b_india', 'India', '1.0'),
        extraArgs: ['-mx1', '-psecret', '-mhe=on'],
      );
      await drive('B-11', () => drop([a]));
      note('  india versions: ${versionsOf('b_india')}');
    });

    await scenario('B-12', 'non-English names', () async {
      final a = await makeArchive('Мод ✨ Café 1.0.zip', {
        'Мод ✨ Café/mod_info.json':
            '{"id": "b_unicode", "name": "Мод ✨ Café", "version": "1.0", '
            '"gameVersion": "$gameVersion", "author": "Zoë"}',
        'Мод ✨ Café/data/файл.txt': 'текст',
      });
      await drive('B-12', () => drop([a]));
      final v = variants()
          .where((v) => v.modInfo.id == 'b_unicode')
          .firstOrNull;
      note('  folder: ${v?.modFolder.path}');
      s.check('B-12: installed', v != null);
      if (v != null) {
        s.check(
          'B-12: file with Russian name kept',
          File(p.join(v.modFolder.path, 'data', 'файл.txt')).existsSync(),
        );
      }
    });

    await scenario('B-13', 'mod_info.json with # comments and a trailing comma', () async {
      final a = await makeArchive('Juliet.zip', {
        'Juliet/mod_info.json': '''
{
  # a comment, as many real mods have
  "id": "b_juliet",
  "name": "Juliet", # another comment
  "version": "1.0",
  "gameVersion": "$gameVersion",
  "author": "smoke",
}
''',
      });
      await drive('B-13', () => drop([a]));
      note('  juliet versions: ${versionsOf('b_juliet')}');
      s.check('B-13: installed', versionsOf('b_juliet').isNotEmpty);
    });

    await scenario('B-13b', 'mod_info.json with // comments', () async {
      final a = await makeArchive('Juliet2.zip', {
        'Juliet2/mod_info.json': '''
{
  // a comment
  "id": "b_juliet2",
  "name": "Juliet Two", // another comment
  "version": "1.0",
  "gameVersion": "$gameVersion"
}
''',
      });
      await drive('B-13b', () => drop([a]));
      note('  juliet2 versions: ${versionsOf('b_juliet2')}');
      // The game's own reader refuses // comments inside the braces too, so
      // TriOS refusing them matches the game.
      s.check('B-13b: refused', versionsOf('b_juliet2').isEmpty);
    });

    await scenario('B-13c', 'mod_info.json with an unquoted key', () async {
      final a = await makeArchive('Juliet3.zip', {
        'Juliet3/mod_info.json':
            '{id: "b_juliet3", "name": "Juliet Three", "version": "1.0", '
            '"gameVersion": "$gameVersion"}',
      });
      await drive('B-13c', () => drop([a]));
      note('  juliet3 versions: ${versionsOf('b_juliet3')}');
    });

    await scenario('B-14', 'broken mod_info.json', () async {
      final a = await makeArchive('Kilo.zip', {
        'Kilo/mod_info.json': '{"id": "b_kilo", "name": "Kilo", "version": ',
      });
      await drive('B-14', () => drop([a]));
      note('  kilo versions: ${versionsOf('b_kilo')}');
    });

    await scenario('B-15', 'mod_info.json with no id', () async {
      final a = await makeArchive('Lima.zip', {
        'Lima/mod_info.json':
            '{"name": "Lima", "version": "1.0", "gameVersion": "$gameVersion"}',
      });
      await drive('B-15', () => drop([a]));
    });

    await scenario('B-16', 'version written as major/minor/patch', () async {
      final a = await makeArchive('Mike.zip', {
        'Mike/mod_info.json':
            '{"id": "b_mike", "name": "Mike", '
            '"version": {"major": 2, "minor": 1, "patch": "c"}, '
            '"gameVersion": "$gameVersion"}',
      });
      await drive('B-16', () => drop([a]));
      final v = variants().where((v) => v.modInfo.id == 'b_mike').firstOrNull;
      note('  mike version: ${v?.modInfo.version}, folder ${v?.modFolder.path}');
      s.check('B-16: installed', v != null);
    });

    await scenario('B-17', 'very long paths inside the archive', () async {
      final deep = List.filled(6, 'a_rather_long_folder_name_here').join('/');
      final a = await makeArchive('November.zip', {
        ...modInfo('November', 'b_november', 'November', '1.0'),
        'November/$deep/${'very_long_file_name_' * 4}.txt': 'deep',
      });
      await drive('B-17', () => drop([a]));
      final v = variants()
          .where((v) => v.modInfo.id == 'b_november')
          .firstOrNull;
      s.check('B-17: installed', v != null);
      // Dart cannot list folders past 260 characters, robocopy can.
      Future<int> longCount(String path) async {
        final r = await Process.run('robocopy', [
          path, p.join(workDir.path, 'nowhere'), '/L', '/S', '/R:0', '/W:0', '/NJH', '/NJS', '/NDL', '/NC', '/NS', '/NP',
        ]);
        return const LineSplitter()
            .convert(r.stdout as String)
            .where((l) => l.trim().isNotEmpty)
            .length;
      }

      Future<void> wipe(String path) async {
        final empty = Directory(p.join(workDir.path, 'empty'))..createSync();
        await Process.run('robocopy', [empty.path, path, '/MIR', '/R:0', '/W:0']);
        Directory(path).deleteSync(recursive: true);
        empty.deleteSync();
      }

      if (v != null) {
        final count = await longCount(v.modFolder.path);
        note('  files: $count (expected 7)');
        s.check('B-17: deep file kept', count == 7, detail: '$count');
        await wipe(v.modFolder.path);
      }
      // The staging copy is too deep for the sandbox's clean-up.
      for (final stage in workDir.listSync().whereType<Directory>()) {
        if (Directory(p.join(stage.path, 'November')).existsSync()) {
          await wipe(stage.path);
        }
      }
    });

    await scenario('B-18', 'mod with an old copy of itself inside', () async {
      final a = await makeArchive('Oscar-2.0.zip', {
        ...modInfo('Oscar', 'b_oscar', 'Oscar', '2.0'),
        ...modInfo('Oscar/backup/Oscar-old', 'b_oscar', 'Oscar', '1.0'),
      });
      await drive('B-18', () => drop([a]));
      note('  oscar versions: ${versionsOf('b_oscar')}');
    });

    await scenario('B-19', 'zip that holds a 7z of the mod', () async {
      final inner = await makeArchive(
        'Papa.7z',
        modInfo('Papa', 'b_papa', 'Papa', '1.0'),
      );
      final a = await makeArchive('Papa-wrapped.zip', {
        'Papa.7z': inner.readAsBytesSync(),
      });
      await drive('B-19', () => drop([a]));
      note('  papa versions: ${versionsOf('b_papa')}');
    });

    await scenario('B-20', 'big archive (3000 files)', () async {
      final a = await makeArchive(
        'Quebec.zip',
        modInfo('Quebec', 'b_quebec', 'Quebec', '1.0', extraFiles: 3000),
      );
      await drive('B-20', () => drop([a]));
      final v = variants()
          .where((v) => v.modInfo.id == 'b_quebec')
          .firstOrNull;
      s.check('B-20: installed', v != null);
      if (v != null) {
        s.check('B-20: all files', fileCount(v.modFolder) == 3001);
      }
    });

    await scenario('B-21', 'a real mod from the game folder, zipped', () async {
      final gameMods = Directory(
        r'C:\Program Files (x86)\Fractal Softworks\Starsector\mods',
      );
      final real = Directory(p.join(gameMods.path, 'AashPad-1.0.1'));
      if (!real.existsSync()) {
        note('  (AashPad-1.0.1 not found, skipped)');
        return;
      }
      final dir = Directory(p.join(workDir.path, 'real'))..createSync();
      final a = File(p.join(dir.path, 'AashPad-1.0.1.zip'));
      await sevenZip.createArchive(a, [File(real.path)], extraArgs: ['-mx1']);
      await drive('B-21', () => drop([a]));
      final v = variants().where((v) => v.modInfo.name == 'AashPad').firstOrNull;
      note('  installed as ${v?.modFolder.path}');
      if (v != null) {
        s.check(
          'B-21: same file count as the original',
          fileCount(v.modFolder) == fileCount(real),
          detail: '${fileCount(v.modFolder)} vs ${fileCount(real)}',
        );
      }
    });

    // ------------------------------------------------ versions

    await scenario('B-21b', 'real mod with // comments after its closing brace', () async {
      final real = Directory(
        r'C:\Program Files (x86)\Fractal Softworks\Starsector\mods\Epitaph Frost-2.0.0',
      );
      if (!real.existsSync()) {
        note('  (Epitaph Frost-2.0.0 not found, skipped)');
        return;
      }
      final dir = Directory(p.join(workDir.path, 'real2'))..createSync();
      final a = File(p.join(dir.path, 'Epitaph Frost 2.0.0.zip'));
      await sevenZip.createArchive(a, [File(real.path)], extraArgs: ['-mx1']);
      await drive('B-21b', () => drop([a]));
      final v = variants()
          .where((v) => v.modInfo.id == 'epitaphfrost')
          .firstOrNull;
      note('  installed as ${v?.modFolder.path}');
      s.check('B-21b: Epitaph Frost installed', v != null);
    });

    await scenario('B-22', 'the same mod and version again', () async {
      final a = await makeArchive(
        'Alpha-1.0.zip',
        modInfo('Alpha', 'b_alpha', 'Alpha', '1.0'),
      );
      await drive('B-22', () => drop([a]));
      note('  alpha versions: ${versionsOf('b_alpha')}');
    });

    await scenario('B-23', 'enabled mod gets a newer version', () async {
      final mod = s.read(AppState.mods).firstWhere((m) => m.id == 'b_alpha');
      await s
          .read(modManager.notifier)
          .changeActiveModVariant(mod, mod.modVariants.first);
      await s.waitUntil(
        () => enabledIds().contains('b_alpha'),
        what: 'Alpha enabled',
      );
      before();
      note('  alpha enabled: ${enabledVariantOf('b_alpha')}');
      final a = await makeArchive(
        'Alpha-1.1.zip',
        modInfo('Alpha', 'b_alpha', 'Alpha', '1.1'),
      );
      await drive('B-23', () => drop([a]));
      note('  alpha versions: ${versionsOf('b_alpha')}');
      note('  alpha enabled now: ${enabledVariantOf('b_alpha')}');
    });

    await scenario('B-24', 'enabled mod gets an OLDER version', () async {
      note('  alpha enabled: ${enabledVariantOf('b_alpha')}');
      final a = await makeArchive(
        'Alpha-0.9.zip',
        modInfo('Alpha', 'b_alpha', 'Alpha', '0.9'),
      );
      await drive('B-24', () => drop([a]));
      note('  alpha versions: ${versionsOf('b_alpha')}');
      note('  alpha enabled now: ${enabledVariantOf('b_alpha')}');
    });

    await scenario('B-25', 'two versions of one mod in one drop', () async {
      final a = await makeArchive(
        'Romeo-2.0.zip',
        modInfo('Romeo', 'b_romeo', 'Romeo', '2.0'),
      );
      final b = await makeArchive(
        'Romeo-2.1.zip',
        modInfo('Romeo', 'b_romeo', 'Romeo', '2.1'),
      );
      await drive('B-25', () => drop([a, b]));
      note('  romeo versions: ${versionsOf('b_romeo')}');
    });

    await scenario('B-26', 'the same archive dropped twice quickly', () async {
      final a = await makeArchive(
        'Sierra-1.0.zip',
        modInfo('Sierra', 'b_sierra', 'Sierra', '1.0', extraFiles: 800),
      );
      await drive('B-26', () async {
        final first = drop([a]);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        final second = drop([a]);
        await Future.wait([first, second]);
      });
      note('  sierra versions: ${versionsOf('b_sierra')}');
      s.check(
        'B-26: one Sierra',
        versionsOf('b_sierra').length == 1,
        detail: '${versionsOf('b_sierra')}',
      );
    });

    await scenario('B-27', 'different mod whose folder name is taken', () async {
      // b_alpha lives in some folder; this mod is packed in a folder of the
      // same name.
      final alpha = variants().firstWhere((v) => v.modInfo.id == 'b_alpha');
      final taken = p.basename(alpha.modFolder.path);
      final before = fileCount(alpha.modFolder);
      note('  using taken folder name "$taken"');
      final a = await makeArchive(
        'Tango.zip',
        modInfo(taken, 'b_tango', 'Tango', '1.0'),
      );
      await drive('B-27', () => drop([a]));
      final still = variants()
          .where((v) => v.modInfo.id == 'b_alpha')
          .map((v) => v.modInfo.version.toString())
          .toList();
      note('  alpha versions: $still, tango: ${versionsOf('b_tango')}');
      s.check(
        'B-27: Alpha untouched',
        // A disabled version keeps it as mod_info.json.disabled.
        alpha.modFolder
                .listSync()
                .whereType<File>()
                .where((f) => p.basename(f.path).startsWith('mod_info.json'))
                .any((f) => f.readAsStringSync().contains('b_alpha')) &&
            fileCount(alpha.modFolder) == before,
      );
      s.check('B-27: Tango installed', versionsOf('b_tango').isNotEmpty);
    });

    await scenario('B-28', 'new version of a mod changed its id', () async {
      final a = await makeArchive(
        'Bravo 2.0.zip',
        modInfo('Bravo', 'b_bravo_new', 'Bravo', '2.0'),
      );
      await drive('B-28', () => drop([a]));
      note(
        '  bravo: ${versionsOf('b_bravo')}, bravo_new: ${versionsOf('b_bravo_new')}',
      );
    });

    // ------------------------------------------------ folders

    await scenario('B-28b', 'ENABLED mod: new version changed its id', () async {
      final mod = s.read(AppState.mods).firstWhere((m) => m.id == 'b_charlie');
      await s
          .read(modManager.notifier)
          .changeActiveModVariant(mod, mod.modVariants.first);
      await s.waitUntil(
        () => enabledIds().contains('b_charlie'),
        what: 'Charlie enabled',
      );
      before();
      final a = await makeArchive(
        'Charlie-2.0.zip',
        modInfo('Charlie', 'b_charlie_v2', 'Charlie', '2.0'),
      );
      await drive('B-28b', () => drop([a]));
      note(
        '  charlie: ${versionsOf('b_charlie')} enabled ${enabledVariantOf('b_charlie')}, '
        'charlie_v2: ${versionsOf('b_charlie_v2')} enabled ${enabledVariantOf('b_charlie_v2')}',
      );
    });

    await scenario('B-29', 'drop a mod folder', () async {
      final src = writeFiles(
        modInfo('', 'b_uniform', 'Uniform', '1.0'),
        name: 'Uniform-1.0',
      );
      final count = fileCount(src);
      await drive('B-29', () => drop([src]));
      s.check('B-29: installed', versionsOf('b_uniform').isNotEmpty);
      s.check('B-29: source folder untouched', fileCount(src) == count);
    });

    await scenario('B-30', 'drop a folder holding two mod folders', () async {
      final src = writeFiles({
        ...modInfo('Victor', 'b_victor', 'Victor', '1.0'),
        ...modInfo('Whiskey', 'b_whiskey', 'Whiskey', '1.0'),
      }, name: 'my mods backup');
      await drive('B-30', () => drop([src]));
      note(
        '  victor ${versionsOf('b_victor')}, whiskey ${versionsOf('b_whiskey')}',
      );
    });

    await scenario('B-31', 'drop a folder with no mod', () async {
      final src = writeFiles({'a.txt': 'x', 'b/c.txt': 'y'}, name: 'not a mod');
      await drive('B-31', () => drop([src]));
    });

    await scenario('B-32', 'drop a mod that is already in the mods folder', () async {
      final alpha = variants().firstWhere((v) => v.modInfo.id == 'b_alpha');
      final count = fileCount(alpha.modFolder);
      note('  dropping ${alpha.modFolder.path}');
      await drive('B-32', () => drop([alpha.modFolder]), answer: answerReplace);
      s.check(
        'B-32: the mod still exists with all its files',
        fileCount(alpha.modFolder) == count,
        detail: '${fileCount(alpha.modFolder)} vs $count',
      );
    });

    await scenario('B-33', 'drop the mods folder itself', () async {
      final count = fileCount(modsDir);
      await drive('B-33', () => drop([modsDir]));
      s.check(
        'B-33: nothing lost',
        fileCount(modsDir) >= count,
        detail: '${fileCount(modsDir)} vs $count',
      );
    });

    await scenario('B-34', 'drop a loose mod_info.json file', () async {
      final src = writeFiles(
        modInfo('', 'b_xray', 'Xray', '1.0'),
        name: 'Xray-1.0',
      );
      await drive(
        'B-34',
        () => drop([File(p.join(src.path, 'mod_info.json'))]),
      );
      note('  xray versions: ${versionsOf('b_xray')}');
    });

    await scenario('B-35', 'Add Mod(s) with a picked mod_info.json', () async {
      final src = writeFiles(
        modInfo('', 'b_yankee', 'Yankee', '1.0'),
        name: 'Yankee-1.0',
      );
      await drive(
        'B-35',
        () => pickModInfo(File(p.join(src.path, 'mod_info.json'))),
      );
      s.check('B-35: installed', versionsOf('b_yankee').isNotEmpty);
    });

    // ------------------------------------------------ dialogs

    await scenario('B-36', 'cancel the dialog of a modpack', () async {
      final a = await makeArchive('Second Pack.zip', {
        ...modInfo('Zulu', 'b_zulu', 'Zulu', '1.0'),
        ...modInfo('Zulu2', 'b_zulu2', 'Zulu Two', '1.0'),
        // Alpha 1.1 is installed, so this one is already present.
        ...modInfo('Alpha', 'b_alpha', 'Alpha', '1.1'),
      });
      await drive('B-36', () => drop([a]), answer: answerCancel);
      note('  zulu ${versionsOf('b_zulu')}, zulu2 ${versionsOf('b_zulu2')}');
      final active = s.read(batchInstallationProvider);
      note('  batch after cancel: ${active == null ? 'none' : 'finished=${active.isFinished}'}');
    });

    await scenario('B-37', 'a second drop while the first dialog is open', () async {
      final a = await makeArchive('Third Pack.zip', {
        ...modInfo('Ares', 'b_ares', 'Ares', '1.0'),
        ...modInfo('Boreas', 'b_boreas', 'Boreas', '1.0'),
      });
      final b = await makeArchive(
        'Ceto-1.0.zip',
        modInfo('Ceto', 'b_ceto', 'Ceto', '1.0'),
      );
      var secondSent = false;
      await drive(
        'B-37',
        () => drop([a]),
        answer: (i, text) async {
          if (!secondSent) {
            secondSent = true;
            unawaited(drop([b]));
            await s.wait(const Duration(seconds: 3));
            note('  after the second drop, on top:');
            note('      ${topText()}');
            await s.shot('B-37-second-drop');
          }
          await pressMain();
        },
      );
      note(
        '  ares ${versionsOf('b_ares')}, boreas ${versionsOf('b_boreas')}, '
        'ceto ${versionsOf('b_ceto')}',
      );
    });

    // ------------------------------------------------ Windows file trouble

    await scenario('B-38', 'replace a mod whose files are read-only', () async {
      final v = variants().firstWhere((v) => v.modInfo.id == 'b_uniform');
      await Process.run('attrib', ['+R', '${v.modFolder.path}\\*', '/S']);
      final a = await makeArchive(
        'Uniform-1.0.zip',
        modInfo('Uniform', 'b_uniform', 'Uniform', '1.0', extraFiles: 7),
      );
      await drive('B-38', () => drop([a]), answer: answerReplace);
      final now = variants().where((v) => v.modInfo.id == 'b_uniform');
      for (final x in now) {
        note('  uniform at ${x.modFolder.path}: ${fileCount(x.modFolder)} files');
      }
    });

    await scenario('B-39', 'replace a mod while a file in it is open (game running)', () async {
      final v = variants().firstWhere((v) => v.modInfo.id == 'b_yankee');
      final locked = File(p.join(v.modFolder.path, 'data', 'file_0.txt'));
      final marker = File(p.join(workDir.path, 'lock-ready'));
      if (marker.existsSync()) marker.deleteSync();
      // Java opens files sharing read and write, but not delete.
      final holder = await Process.start('powershell', [
        '-NoProfile',
        '-Command',
        "\$f = [IO.File]::Open('${locked.path}', 'Open', 'Read', 'ReadWrite'); "
            "Set-Content -Path '${marker.path}' -Value ok; "
            'Start-Sleep -Seconds 60; \$f.Close()',
      ]);
      await s.waitUntil(() => marker.existsSync(), what: 'file held open');
      try {
        final a = await makeArchive(
          'Yankee-1.0.zip',
          modInfo('Yankee-1.0', 'b_yankee', 'Yankee', '1.0', extraFiles: 9),
        );
        await drive('B-39', () => drop([a]), answer: answerReplace);
        for (final x in variants().where((v) => v.modInfo.id == 'b_yankee')) {
          note('  yankee at ${x.modFolder.path}: ${fileCount(x.modFolder)} files');
        }
        s.check(
          'B-39: Yankee still has a mod_info.json',
          variants().any((x) => x.modInfo.id == 'b_yankee'),
        );
      } finally {
        holder.kill();
      }
    });

    // ------------------------------------------------ downloads

    Future<void> download(String id, String name, String url) async {
      await drive(
        id,
        () async {
          s
              .read(downloadManager.notifier)
              .downloadAndInstallMod(
                name,
                url,
                activateVariantOnComplete: false,
                sourceHint: null,
              );
        },
        doneWhen: () {
          final d = (s.read(downloadManager).value ?? [])
              .where((d) => d.displayName == name)
              .lastOrNull;
          if (d == null) return false;
          final st = d.task.status.value;
          return d.installComplete.value ||
              d.installCancelled.value ||
              st == DownloadStatus.failed ||
              st == DownloadStatus.canceled;
        },
      );
      final d = (s.read(downloadManager).value ?? [])
          .where((d) => d.displayName == name)
          .lastOrNull;
      note(
        '  download: status=${d?.task.status.value}, '
        'error=${d?.task.error}, installed=${d?.installedVariant.value?.smolId}',
      );
    }

    String base() => 'http://127.0.0.1:${server.port}';

    await scenario('B-40', 'download link with a file name header', () async {
      served['Delphi-1.0.zip'] = await makeArchive(
        'Delphi-1.0.zip',
        modInfo('Delphi', 'b_delphi', 'Delphi', '1.0'),
      );
      await download('B-40', 'Delphi 1.0', '${base()}/cd/Delphi-1.0.zip');
      s.check('B-40: installed', versionsOf('b_delphi').isNotEmpty);
    });

    await scenario('B-41', 'download link without a file name header', () async {
      served['Eos.zip'] = await makeArchive(
        'Eos.zip',
        modInfo('Eos', 'b_eos', 'Eos', '1.0'),
      );
      await download('B-41', 'Eos 1.0', '${base()}/plain/Eos.zip?dl=1');
      s.check('B-41: installed', versionsOf('b_eos').isNotEmpty);
    });

    await scenario('B-42', 'download link that is a 404', () async {
      await download('B-42', 'Gone 1.0', '${base()}/plain/missing.zip');
    });

    await scenario('B-43', 'download link that is a web page', () async {
      await download('B-43', 'Webpage 1.0', '${base()}/html');
    });

    // ------------------------------------------------ the end

    await s.step('B-99 final state', () async {
      await closeEverything();
      note('');
      note('== B-99 final state');
      note('  folders: ${modFolders()}');
      note('  enabled: ${enabledIds()}');
      final names = variants()
          .map((v) => '${v.modInfo.id} ${v.modInfo.version}')
          .toList()
        ..sort();
      note('  listed: $names');
      final leftovers = Directory.systemTemp
          .listSync()
          .where((e) => p.basename(e.path).toLowerCase().contains('trios'))
          .map((e) => p.basename(e.path))
          .toList();
      note('  TriOS-named things in the system temp folder: $leftovers');
      await s.openTab(TriOSTools.modManager);
      await s.shot('B-99-mods');
      await server.close(force: true);
    });
  }, timeout: const Duration(minutes: 40));
}
