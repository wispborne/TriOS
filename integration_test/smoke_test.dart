// The basic smoke run: TriOS starts in the sandbox and every tab opens
// without an error. Run it with the trios-smoke skill:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <sandbox> integration_test/smoke_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:trios/app_shell.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/navigation.dart';

import 'support/smoke.dart';

void main() {
  smokeTest('TriOS starts and every tab opens', (s) async {
    await s.step('starts on the sandbox game folder', () async {
      await s.shot('00-started');
      final gameFolder = s.read(AppState.gameFolder).value?.path;
      expect(gameFolder, isNotNull);
      expect(
        gameFolder,
        startsWith(s.dataDir.parent.path),
        reason: 'TriOS must be using the stand-in game folder',
      );
      expect(find.byType(AppShell), findsOneWidget);
    });

    var number = 1;
    for (final tool in TriOSTools.values) {
      await s.step('${tool.name} tab opens', () async {
        await s.openTab(tool);
        // Until the page has read its data from disk. A page that is still
        // loading keeps writing to the log.
        await s.waitUntilLogIsQuiet();
        await s.shot('${(number++).toString().padLeft(2, '0')}-${tool.name}');
      });
    }
  });
}
