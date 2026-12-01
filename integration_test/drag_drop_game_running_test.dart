// Dropping a mod onto TriOS while the game runs says why nothing installed.
// Run it with the trios-smoke skill. The sandbox turns off the game-running
// check, so build it with the check on:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh sandbox <sandbox> --game <game folder> --set checkIfGameIsRunning=true
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <sandbox> integration_test/drag_drop_game_running_test.dart
//
// The test can't drag a real file from Explorer. It hands the file to the
// same method a real drop calls once the dropped items have been read.
//
// To make TriOS think the game is running, it starts the game's own java.exe
// running a program that only sleeps. TriOS spots the game by a java.exe
// inside the game's JRE folder. The test stops that program at the end.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:trios/mod_manager/batch_installation/batch_installation_notifier.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/drag_drop_handler.dart';
import 'package:trios/utils/platform_paths.dart';

import 'support/smoke.dart';

void main() {
  smokeTest('a mod dropped while the game runs is refused with a message', (
    s,
  ) async {
    final workDir = Directory(p.join(s.dataDir.parent.path, 'drop-work'))
      ..createSync(recursive: true);
    Process? fakeGame;

    try {
      await s.step('TriOS sees the game running', () async {
        expect(s.read(AppState.isGameRunning).value, isNot(true));

        final gameFolder = s.read(AppState.gameFolder).value!;
        // The sandbox's JRE folder is a link to the real one. TriOS compares
        // against the real path, so start java.exe from there.
        final jreDir = getJreDir(gameFolder).resolveSymbolicLinksSync();
        final java = p.join(jreDir, 'bin', 'java.exe');
        final sleeper = File(p.join(workDir.path, 'Sleep.java'))
          ..writeAsStringSync(
            'public class Sleep { public static void main(String[] a) '
            'throws Exception { Thread.sleep(300000); } }',
          );
        fakeGame = await Process.start(java, [sleeper.path]);

        await s.waitUntil(
          () => s.read(AppState.isGameRunning).value == true,
          what: 'TriOS to see the game running',
        );
      });

      await s.step('dropping a mod archive shows why it was refused', () async {
        final archive = File(p.join(workDir.path, 'Some Mod-1.0.zip'))
          ..createSync();
        s.tester
            .state<DragDropHandlerState>(find.byType(DragDropHandler))
            .handleDroppedFilesAndLinks([archive], []);

        await s.waitFor(s.text('Cannot Install Mod'));
        await s.waitFor(
          s.text('Cannot install mods while Starsector is running.'),
        );
        await s.shot('drop-refused-game-running');
        s.check(
          'no install was started',
          s.read(batchInstallationProvider) == null,
        );
      });
    } finally {
      fakeGame?.kill();
    }
  });
}
