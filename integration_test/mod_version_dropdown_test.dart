// The version menu on a mod's Enable button (Mods tab): the small arrow that
// lists a mod's installed versions.
//
// The sandbox needs, all copied without enabling (`--mod-off`):
//   - a mod with two versions, both made for another game version
//     (A Fleet Testing Mod 0.8.1 and 1.2.0)
//   - a mod with three versions, the newest made for this game version
//     (Absolute Movement 1.0.8a, 1.0.8b and 1.1.0), and the mods it needs
//     (LunaLib enabled, and LazyLib)
// Run with:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <sandbox> integration_test/mod_version_dropdown_test.dart

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/navigation.dart';

import 'support/smoke.dart';

const _otherGameMod = 'A Fleet Testing Mod';
const _otherGameModId = 'afleettestingmod';
const _thisGameMod = 'Absolute Movement';
const _thisGameModId = 'AbsoluteMovement';

void main() {
  smokeTest('Mod version menu', (s) async {
    /// The version of [modId] that is enabled, or null when the mod is off.
    String? enabledVersion(String modId) => s
        .read(AppState.mods)
        .firstWhere((mod) => mod.id == modId)
        .findFirstEnabled
        ?.modInfo
        .version
        .toString();

    final arrows = s.tip('Select a different version');
    final forcePrompt = s.textHas('Force to');

    /// The version arrow on the row of the mod called [name].
    Offset arrowOf(String name) {
      final rowY = s.centerOf(s.text(name)).dy;
      for (var i = 0; i < arrows.evaluate().length; i++) {
        final at = s.centerOf(arrows, index: i);
        if ((at.dy - rowY).abs() < 4) return at;
      }
      fail('no version arrow on the row of $name');
    }

    // The arrow of the menu that is open. The menu's items start at the
    // arrow button's left edge, to the right of the Enable buttons.
    var openArrow = Offset.zero;

    /// Where the open menu's items showing [text] are. Buttons in the grid
    /// can show the same text, and those are further left.
    List<Rect> items(String text) => s
        .text(text)
        .evaluate()
        .map((e) {
          final box = e.renderObject! as RenderBox;
          return box.localToGlobal(Offset.zero) & box.size;
        })
        .where((rect) => rect.left > openArrow.dx - 8)
        .toList();

    Rect item(String text) {
      final found = items(text);
      expect(found, hasLength(1), reason: 'one menu item showing "$text"');
      return found.single;
    }

    Future<void> openMenu(String name, {required String expectItem}) async {
      openArrow = arrowOf(name);
      await s.clickAt(openArrow);
      await s.waitFor(s.text(expectItem));
    }

    await s.step('both mods are listed and off', () async {
      await s.openTab(TriOSTools.modManager);
      await s.waitFor(s.text(_otherGameMod));
      await s.waitFor(s.text(_thisGameMod));
      expect(enabledVersion(_otherGameModId), isNull);
      expect(enabledVersion(_thisGameModId), isNull);
    });

    await s.step('the arrow has a tooltip', () async {
      final at = arrowOf(_otherGameMod);
      await s.moveMouse(at + const Offset(3, 3));
      await s.moveMouse(at);
      await s.wait(const Duration(milliseconds: 500));
      await s.shot('01-arrow-tooltip');
      expect(s.text('Select a different version'), findsOneWidget);
    });

    await s.step('the menu opens under the arrow, newest version first, '
        'with no Disable item while the mod is off', () async {
      await openMenu(_otherGameMod, expectItem: '1.2.0');
      await s.shot('02-menu-open');
      final newer = item('1.2.0');
      final older = item('0.8.1');
      expect(newer.top, lessThan(older.top), reason: 'newest first');
      expect(
        newer.top,
        greaterThan(openArrow.dy + 16),
        reason: 'under the arrow',
      );
      // The menu starts at the arrow button's left edge, 16 left of the
      // arrow's middle, and its text sits 16 in from there.
      expect(newer.left, closeTo(openArrow.dx, 2));
      expect(older.left, closeTo(newer.left, 0.5));
      expect(items('Disable'), isEmpty);
      expect(
        s.text('Select a different version'),
        findsNothing,
        reason: 'the tooltip must not sit on top of the open menu',
      );
    });

    await s.step('Escape closes the menu', () async {
      await s.pressKey(LogicalKeyboardKey.escape);
      await s.waitGone(s.text('1.2.0'));
      expect(enabledVersion(_otherGameModId), isNull);
    });

    await s.step('a click outside closes the menu and does nothing else', () async {
      // On the Enable button of the other mod, which the click must not press.
      final otherEnable = arrowOf(_thisGameMod) - const Offset(60, 0);
      await openMenu(_otherGameMod, expectItem: '1.2.0');
      await s.clickAt(otherEnable);
      await s.waitGone(s.text('1.2.0'));
      await s.wait(const Duration(milliseconds: 500));
      expect(enabledVersion(_thisGameModId), isNull);
      expect(s.exists(forcePrompt), isFalse);
    });

    await s.step('arrow keys and Enter pick a version, and a version for '
        'another game version asks before forcing', () async {
      await openMenu(_otherGameMod, expectItem: '0.8.1');
      await s.pressKey(LogicalKeyboardKey.arrowDown);
      await s.pressKey(LogicalKeyboardKey.arrowDown);
      await s.shot('03-second-item-by-keyboard');
      await s.pressKey(LogicalKeyboardKey.enter);
      await s.waitFor(forcePrompt);
      await s.waitFor(s.textHas('0.97a'));
      await s.shot('04-force-prompt');
      await s.tap(s.text('Cancel'));
      await s.waitGone(forcePrompt);
      expect(enabledVersion(_otherGameModId), isNull);
    });

    await s.step('a click on a version for another game version asks, and '
        'Force enables it', () async {
      await openMenu(_otherGameMod, expectItem: '0.8.1');
      await s.clickAt(item('0.8.1').center);
      await s.waitFor(forcePrompt);
      await s.tap(s.text('Force'));
      await s.waitGone(forcePrompt);
      await s.waitUntil(
        () => enabledVersion(_otherGameModId) == '0.8.1',
        what: '$_otherGameMod 0.8.1 to be enabled',
      );
    });

    await s.step('a version for this game version is enabled without asking', () async {
      await openMenu(_thisGameMod, expectItem: '1.0.8a');
      await s.clickAt(item('1.1.0').center);
      await s.waitUntil(
        () => enabledVersion(_thisGameModId) == '1.1.0',
        what: '$_thisGameMod 1.1.0 to be enabled',
      );
      expect(s.exists(forcePrompt), isFalse);
    });

    await s.step('with a version enabled, the menu starts with Disable and '
        'marks the enabled version', () async {
      await openMenu(_thisGameMod, expectItem: '1.0.8a');
      // Away from the menu, so nothing is highlighted by the mouse.
      await s.moveMouse(const Offset(700, 700));
      await s.wait(const Duration(milliseconds: 300));
      await s.shot('05-enabled-version-marked');
      expect(
        item('Disable').top,
        lessThan(item('1.1.0').top),
        reason: 'Disable comes first',
      );
      // The enabled version is marked by keyboard focus, as before.
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull);
      expect(
        find.descendant(
          of: find.byElementPredicate((e) => e == focused),
          matching: s.text('1.1.0'),
        ),
        findsOneWidget,
        reason: 'focus is on the 1.1.0 item',
      );
    });

    await s.step('picking the enabled version again changes nothing', () async {
      await s.clickAt(item('1.1.0').center);
      await s.waitGone(s.text('1.0.8a'));
      await s.wait(const Duration(milliseconds: 500));
      expect(enabledVersion(_thisGameModId), '1.1.0');
      expect(s.exists(forcePrompt), isFalse);
    });

    await s.step('Disable in the menu turns the mod off', () async {
      await openMenu(_thisGameMod, expectItem: '1.0.8a');
      await s.clickAt(item('Disable').center);
      await s.waitUntil(
        () => enabledVersion(_thisGameModId) == null,
        what: '$_thisGameMod to be disabled',
      );
    });
  });
}
