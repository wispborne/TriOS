// The scripted checks of the Catalog QA plan (docs/qa/catalog.md). Each step
// ends with the IDs of the checks it covers.
//
// The sandbox needs two enabled mods that the catalog lists (LazyLib and
// Console Commands) and one disabled mod that is older than the catalog's
// version (AI Tweaks). The plan has the command. Run with:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh test <sandbox> integration_test/catalog_test.dart
//
// The catalog is downloaded, so the numbers change from day to day. The
// checks compare counts with each other and name only well-known mods.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trios/catalog/catalog_page_controller.dart';
import 'package:trios/catalog/models/ai_summary_mode.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/navigation.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:trios/trios/settings/settings.dart';
import 'package:trios/utils/catalog_search.dart';
import 'package:window_manager/window_manager.dart';

import 'support/smoke.dart';

void main() {
  smokeTest('Catalog', (s) async {
    CatalogPageState state() => s.read(catalogPageControllerProvider);
    Settings settings() => s.read(appSettings);
    int shown() => state().displayedMods.length;
    int total() => state().allMods.length;
    List<String> titles([int count = 10]) =>
        state().displayedMods.take(count).map((m) => m.title).toList();

    /// A text box (or dropdown) by the text it shows now.
    Finder fieldShowing(String text) => find.byWidgetPredicate(
      (w) => w is EditableText && w.controller.text == text,
      description: 'text box showing "$text"',
    );
    final searchBox = s.type('SmartSearchBar');

    /// The one link or folder TriOS asked the system to open just now.
    Future<String> nextOpened() async {
      await s.waitUntil(
        () => s.opened.isNotEmpty,
        what: 'TriOS to open a link',
      );
      return s.takeOpened().single;
    }

    /// The one text TriOS copied just now.
    Future<String> nextCopied() async {
      await s.waitUntil(() => s.copied.isNotEmpty, what: 'TriOS to copy text');
      return s.takeCopied().single;
    }

    Future<void> pickFromDropdown(Finder dropdown, String option) async {
      await s.tap(dropdown);
      await s.tap(s.text(option));
      // The menu takes a moment to close. The next click waits for its own
      // target, so this only has to cover reading the screen straight after.
      await s.wait(const Duration(milliseconds: 150));
    }

    Future<void> search(String query) async {
      await s.enterText(searchBox, query);
      await s.waitUntil(
        () => state().currentSearchQuery == query,
        what: 'the search for "$query" to run',
      );
    }

    Future<void> clearSearch() async {
      if (state().currentSearchQuery.isEmpty) return;
      await s.tap(s.tip('Clear search'));
      await s.waitUntil(
        () => state().currentSearchQuery.isEmpty,
        what: 'the search to clear',
      );
    }

    Future<void> pickSort(CatalogSortKey key) async {
      await pickFromDropdown(
        fieldShowing(state().selectedSort.label),
        key.label,
      );
      await s.waitUntil(
        () => state().selectedSort == key,
        what: 'the sort to be ${key.label}',
      );
    }

    /// The name line at the top of the details dialog.
    String dialogHeader() => s.describeScreen(
      within: const Rect.fromLTRB(200, 50, 1000, 92),
      kind: 'text',
      coveredToo: false,
    );

    /// Puts the page back to: nothing open, no search, no filters, every mod
    /// shown, filter panel open, sorted by Popular. A step that fails half
    /// way leaves the page as it was, and the next step must not fail for
    /// that.
    ///
    /// Filters are cleared one group at a time through the controller. The
    /// Clear All button is not used here: it has problems of its own (see
    /// the 2026-11-16 run report).
    Future<void> resetPage() async {
      // A dialog, menu or picture viewer a failed step left open.
      for (var i = 0; i < 3; i++) {
        if (s.isReachable(s.tip('More options'))) break;
        await s.pressKey(LogicalKeyboardKey.escape);
        await s.wait(const Duration(milliseconds: 400));
      }
      await clearSearch();
      final controller = s.read(catalogPageControllerProvider.notifier);
      for (final group in controller.filterGroups) {
        if (group.isActive) {
          group.clear();
          controller.onGroupChanged(group.id);
        }
      }
      if (!state().showFilters) controller.toggleShowFilters();
      if (state().selectedSort != CatalogSortKey.mostViewed) {
        controller.setSort(CatalogSortKey.mostViewed);
      }
      await s.waitUntil(() => shown() == total(), what: 'the page to reset');
      await s.waitFor(s.text('Filters'));
    }

    /// A step that starts from the reset page.
    Future<void> step(String name, Future<void> Function() body) =>
        s.step(name, () async {
          await resetPage();
          await body();
        });

    // ------------------------------------------------------------ loading

    await s.step('opens with the sandbox mods known (CAT-OPEN-1)', () async {
      await s.openTab(TriOSTools.catalog);
      await s.waitUntil(
        () => total() > 500,
        timeout: const Duration(seconds: 90),
        what: 'the catalog to download',
      );
      await s.waitFor(s.textHas(' Mods'));
      // The checks below need these three. See the plan's sandbox command.
      final installed = s.read(AppState.mods).map((m) => m.id).toSet();
      expect(installed, containsAll(['lw_lazylib', 'lw_console', 'aitweaks']));
      await s.shot('catalog-01-open');
    });

    // How many mods the filters show before anything is touched.
    var shownByDefault = 0;

    await s.step('starts on the newest game version (CAT-OPEN-2)', () async {
      shownByDefault = shown();
      expect(shown(), greaterThan(0));
      expect(
        shown(),
        lessThan(total()),
        reason: 'the Game Version filter starts on the newest version',
      );
    });

    // ------------------------------------------------------------ filters

    await s.step('filter panel opens, All Versions shows every mod '
        '(CAT-FILTER-1, CAT-FILTER-7)', () async {
      await s.tap(s.tip('Show filters'));
      await s.waitFor(s.text('Filters'));
      expect(settings().catalogPageState?.showFilters, isTrue);
      final versionBox = find.byWidgetPredicate(
        (w) =>
            w is EditableText && RegExp(r'^0\.\d').hasMatch(w.controller.text),
        description: 'the Game Version dropdown',
      );
      await s.tap(versionBox);
      await s.tap(s.text('All Versions'));
      await s.waitUntil(
        () => shown() == total(),
        what: 'every mod to be shown',
      );
      await s.shot('catalog-02-filters');
    });

    // --------------------------------------------------------------- sort

    await step('sorts by name and reverses (CAT-SORT-1, CAT-SORT-2)', () async {
      await pickSort(CatalogSortKey.name);
      expect(state().sortAscending, isTrue);
      expect(settings().catalogPageState?.sortKey, 'name');
      final first = titles(1).single;
      final last = state().displayedMods.last.title;
      await s.tap(s.tip('Ascending'));
      await s.waitUntil(() => !state().sortAscending, what: 'the sort to flip');
      await s.waitFor(s.tip('Descending'));
      expect(titles(1).single, last);
      expect(state().displayedMods.last.title, first);
      expect(settings().catalogPageState?.sortAscending, isFalse);
    });

    await step('Random shuffles and keeps its order across tabs '
        '(CAT-SORT-3, CAT-SORT-4)', () async {
      await pickSort(CatalogSortKey.random);
      await s.waitFor(s.tip('Shuffle'));
      final before = titles();
      await s.tap(s.tip('Shuffle'));
      await s.waitUntil(
        () => titles().join('|') != before.join('|'),
        what: 'Shuffle to change the order',
      );
      final shuffled = titles();
      await s.openTab(TriOSTools.modManager);
      await s.openTab(TriOSTools.catalog);
      expect(titles(), shuffled);
      await pickSort(CatalogSortKey.mostViewed);
    });

    // ------------------------------------------------------------- search

    await step('search finds a mod and gives the sort back after '
        '(CAT-SEARCH-1, CAT-SEARCH-2)', () async {
      await search('lazylib');
      expect(state().selectedSort, CatalogSortKey.bestMatch);
      expect(titles(1).single, 'LazyLib');
      expect(shown(), lessThan(total()));
      await s.waitFor(s.tip('Best match is always best first'));
      await s.shot('catalog-03-search');
      await clearSearch();
      expect(state().selectedSort, CatalogSortKey.mostViewed);
      expect(shown(), total());
    });

    await step('search takes a typo, a phrase, OR and exclude '
        '(CAT-SEARCH-3, CAT-SEARCH-4)', () async {
      await search('nexerlin');
      expect(titles(1).single, 'Nexerelin');

      await search('lazylib');
      final lazy = shown();
      await search('magiclib');
      final magic = shown();
      await search('lazylib, magiclib');
      expect(shown(), greaterThanOrEqualTo(lazy > magic ? lazy : magic));
      expect(shown(), lessThanOrEqualTo(lazy + magic));

      await search('console commands');
      final words = shown();
      await search('"console commands"');
      expect(shown(), greaterThan(0));
      expect(shown(), lessThanOrEqualTo(words));
      expect(titles(1).single, 'Console Commands');

      await search('faction');
      final factions = shown();
      await search('faction -portrait');
      expect(shown(), greaterThan(0));
      expect(shown(), lessThan(factions));
      await clearSearch();
    });

    await step('is:tool matches the Tool chip, nonsense matches nothing '
        '(CAT-SEARCH-5, CAT-SEARCH-6, CAT-FILTER-4)', () async {
      await search('is:tool');
      final byFlag = shown();
      expect(byFlag, greaterThan(0));
      await search('zzzzqqq');
      expect(shown(), 0);
      await clearSearch();

      await s.tap(s.text('Tool'));
      await s.waitUntil(
        () => shown() < total(),
        what: 'the Tool chip to filter',
      );
      final included = shown();
      expect(included, byFlag);
      await s.tap(s.text('Tool'));
      await s.waitUntil(() => shown() != included, what: 'the chip to exclude');
      expect(shown(), total() - included, reason: 'excluded is the rest');
      await s.tap(s.text('Tool'));
      await s.waitUntil(() => shown() == total(), what: 'the chip to clear');
    });

    await step('slash key offers fields, search help opens '
        '(CAT-SEARCH-7, CAT-SEARCH-8)', () async {
      // Click somewhere plain first, so no text box has the cursor.
      await s.clickAt(s.centerOf(s.textHas(' Mods')));
      await s.pressKey(LogicalKeyboardKey.slash);
      await s.waitFor(s.text('Mod name'), what: 'the list of search fields');
      await s.pressKey(LogicalKeyboardKey.arrowDown);
      await s.pressKey(LogicalKeyboardKey.enter);
      await s.waitUntil(
        () => state().currentSearchQuery.endsWith(':'),
        what: 'the picked field to be typed in',
      );
      await s.pressKey(LogicalKeyboardKey.escape);
      await clearSearch();

      await s.tap(s.tip('Search help'));
      await s.waitFor(s.text('Search Help'));
      await s.tap(s.text('Close'));
      await s.waitGone(s.text('Search Help'));
    });

    await step('Status shows the installed mods and the update '
        '(CAT-FILTER-2, CAT-FILTER-3, CAT-CARD-2)', () async {
      await pickFromDropdown(
        fieldShowing('Both Installed & Available'),
        'Only Installed',
      );
      await s.waitUntil(() => shown() == 3, what: 'the three installed mods');
      expect(
        state().displayedMods.map((m) => m.title),
        containsAll(['LazyLib', 'Console Commands']),
      );
      await s.waitFor(s.text('Update'));
      expect(s.countMatches(s.tip('Installed and enabled')).total, 2);
      await s.shot('catalog-04-installed');

      await s.tap(s.text('Has Update'));
      await s.waitUntil(() => shown() == 1, what: 'only the outdated mod');
      await s.tap(s.text('Has Update'));
      await s.waitUntil(() => shown() == 3, what: 'Has Update to clear');
      await pickFromDropdown(
        fieldShowing('Only Installed'),
        'Both Installed & Available',
      );
      await s.waitUntil(() => shown() == total(), what: 'every mod again');
    });

    await step('excluding Safe to add keeps the mods that said no '
        '(CAT-FILTER-6)', () async {
      final chip = s.text('Safe to add mid-game');
      await s.tap(chip);
      await s.waitUntil(() => shown() < total(), what: 'the chip to include');
      final safe = shown();
      await s.tap(chip);
      await s.waitUntil(() => shown() != safe, what: 'the chip to exclude');
      expect(shown(), greaterThan(0));
      expect(
        shown(),
        lessThan(total() - safe),
        reason: 'only mods whose author said no, not every other mod',
      );
      await s.waitFor(s.tip('not safe to add mid-game'));
      // The mouse is still on the chip, so its tooltip is open. It must say
      // what the chip does now, not what it did when the tooltip opened.
      await s.waitFor(
        s.text('Only mods the author says are not safe to add mid-game.'),
        what: 'the open tooltip to change',
      );
      await s.tap(chip);
      await s.waitUntil(() => shown() == total(), what: 'the chip to clear');
    });

    await step('AI use presets narrow the list (CAT-FILTER-9)', () async {
      final panel = s.centerOf(s.text('Attributes'));
      final strict = s.text('Absolutely no AI');
      await s.scrollUntilVisible(strict, panel);
      await s.tap(strict);
      await s.waitUntil(() => shown() < total(), what: 'the preset to filter');
      expect(shown(), greaterThan(0));
      await s.shot('catalog-05-ai-filter');
      await s.tap(s.text('Show everything'));
      await s.waitUntil(() => shown() == total(), what: 'the preset to clear');
      await s.scrollAt(panel, -5000);
    });

    await step('Clear All goes back to the defaults and they hold '
        '(CAT-FILTER-14)', () async {
      const attributes = 'catalog::main::attributes';
      Object? savedAttributes() =>
          settings().persistedFilterGroups[attributes]?.selections;

      // Lock Attributes (the second group), so its chips are saved.
      await s.tap(s.tip('Filter group is not being saved'), index: 1);
      await s.waitUntil(
        () => settings().persistedFilterGroups.containsKey(attributes),
        what: 'the Attributes group to be locked',
      );
      await s.tap(s.text('Tool'));
      await s.waitUntil(() => shown() < total(), what: 'the Tool chip');
      expect(savedAttributes(), isNotEmpty, reason: 'the chip was saved');
      await pickFromDropdown(
        fieldShowing('Both Installed & Available'),
        'Not Installed',
      );

      await s.tap(s.text('Clear All'));
      await s.waitUntil(
        () => shown() == shownByDefault,
        what: 'the filters to be as they were at the start',
      );
      final controller = s.read(catalogPageControllerProvider.notifier);
      expect(controller.activeFilterCount, 1, reason: 'only Game Version');
      expect(savedAttributes(), isEmpty, reason: 'saved as cleared');

      // Something unrelated that makes the page work its list out again.
      // This used to switch Game Version by itself.
      await s.tap(s.tip('More options'));
      await s.tap(s.text('Never'));
      await s.waitUntil(
        () => settings().catalogAiSummaryMode == AiSummaryMode.never,
        what: 'AI summaries to be off',
      );
      await s.tap(s.tip('More options'));
      await s.tap(s.text('Only if missing'));
      await s.waitUntil(
        () => settings().catalogAiSummaryMode == AiSummaryMode.whenNoAuthorText,
        what: 'AI summaries to be back',
      );
      expect(shown(), shownByDefault);

      await s.tap(s.tip('Filter group is being saved'));
      await s.waitUntil(
        () => !settings().persistedFilterGroups.containsKey(attributes),
        what: 'the Attributes group to be unlocked',
      );
    });

    // -------------------------------------------------------------- cards

    await step(
      'hover summary fits a long source address (CAT-CARD-1)',
      () async {
        // This mod's source address is long enough to run off the edge. A row
        // that does not fit logs an error, and that fails the step.
        await search('mikohime unofficial java');
        final card = s.textHas('Mikohime Unofficial Java');
        await s.waitFor(
          card,
          what:
              'the Mikohime card. If the mod is gone, use another whose '
              'source address is longer than the hover panel is wide',
        );
        await s.hover(card);
        await s.waitFor(s.text('Source code'), what: 'the hover summary');
        await s.shot('catalog-11-hover-summary');
      },
    );

    await step('card menu copies and opens links inside the test '
        '(CAT-CARD-3, CAT-CARD-4, CAT-CARD-5, CAT-CARD-6)', () async {
      await search('ai-tweaks');
      final card = s.text('AI-Tweaks');
      await s.waitFor(card);

      await s.rightClick(card);
      await s.waitFor(s.text('Copy download link'));
      for (final header in ['Downloads', 'Open', 'Installed Mod', 'Links']) {
        expect(s.text(header), findsWidgets, reason: 'menu section $header');
      }
      await s.shot('catalog-06-card-menu');
      s.takeCopied();
      await s.tap(s.text('Copy download link'));
      await s.waitFor(s.textHas('copied to clipboard'));
      expect(await nextCopied(), startsWith('http'));

      s.takeOpened();
      await s.rightClick(card);
      await s.tap(s.text('Open in your web browser'));
      expect(await nextOpened(), contains('fractalsoftworks.com/forum'));

      await s.tap(s.tip('Source code on GitHub'));
      expect(await nextOpened(), contains('github.com'));
    });

    await step('card menu disables and enables a mod (CAT-CARD-7)', () async {
      bool isOn() =>
          s.read(AppState.enabledModIds).value?.contains('lw_console') ?? false;
      await search('"console commands"');
      final card = s.text('Console Commands');
      await s.waitFor(card);
      expect(isOn(), isTrue, reason: 'the sandbox has Console Commands on');
      await s.rightClick(card);
      await s.tap(s.text('Disable'));
      await s.waitUntil(() => !isOn(), what: 'Console Commands to be off');
      await s.waitFor(card);
      await s.rightClick(card);
      await s.tap(s.text('Enable'));
      await s.waitUntil(isOn, what: 'Console Commands to be on again');
    });

    await step('Enable is blocked while a required mod is missing '
        '(CAT-CARD-12)', () async {
      // AI Tweaks needs LunaLib, which the sandbox does not have.
      bool isOn() =>
          s.read(AppState.enabledModIds).value?.contains('aitweaks') ?? false;
      await search('ai-tweaks');
      final card = s.text('AI-Tweaks');
      await s.waitFor(card);
      await s.rightClick(card);
      final blocked = s.text('Enable (requires LunaLib)');
      await s.waitFor(blocked);
      await s.shot('catalog-12-enable-blocked');
      await s.tap(blocked);
      // Nothing should happen, so there is nothing to wait for by name.
      await s.wait(const Duration(milliseconds: 500));
      expect(isOn(), isFalse);
      await s.pressKey(LogicalKeyboardKey.escape);
      await s.waitGone(blocked);
    });

    await step('muting an update from the menu closes the menu '
        '(CAT-CARD-8)', () async {
      await search('ai-tweaks');
      final card = s.text('AI-Tweaks');
      await s.waitFor(card);
      await s.rightClick(card);
      await s.tap(s.textHas('Mute this update'));
      await s.waitGone(s.text('Copy download link'));
      await s.waitFor(s.tip('is muted'));

      await s.rightClick(card);
      await s.tap(s.textHas('Unmute this update'));
      await s.waitGone(s.text('Copy download link'));
      await s.waitFor(s.text('Update'));
    });

    // ------------------------------------------------------------- dialog

    await step('details dialog pages, follows a requirement and closes '
        '(CAT-DLG-1, CAT-DLG-2, CAT-DLG-6, CAT-DLG-12)', () async {
      await search('nexerelin');
      final card = s.text('Nexerelin');
      await s.tap(card);
      await s.waitFor(s.text('Get it'));
      await s.shot('catalog-07-details');
      final first = dialogHeader();
      expect(first, contains('Nexerelin'));

      await s.tap(s.tip('Next (Right arrow)'));
      await s.waitUntil(() => dialogHeader() != first, what: 'the next mod');
      await s.pressKey(LogicalKeyboardKey.arrowLeft);
      await s.waitUntil(() => dialogHeader() == first, what: 'the first mod');

      // LazyLib is installed, and Nexerelin needs it.
      await s.tap(s.tip('Already installed'));
      await s.waitFor(s.tip('Back'));
      expect(dialogHeader(), contains('LazyLib'));
      await s.tap(s.tip('Back'));
      await s.waitUntil(() => dialogHeader() == first, what: 'Back to return');
      expect(s.countMatches(s.tip('Back')).total, 0);

      await s.tap(s.tip('Full screen'));
      await s.waitFor(s.tip('Exit full screen'));
      await s.tap(s.tip('Exit full screen'));
      await s.waitFor(s.tip('Full screen'));

      await s.tap(s.tip('Close'));
      await s.waitGone(s.text('Get it'));
      await s.tap(card);
      await s.waitFor(s.text('Get it'));
      await s.pressKey(LogicalKeyboardKey.escape);
      await s.waitGone(s.text('Get it'));
    });

    await step('dialog links and the AI summary switch '
        '(CAT-DLG-5, CAT-DLG-7)', () async {
      await search('nexerelin');
      await s.tap(s.text('Nexerelin'));
      await s.waitFor(s.text('Get it'));
      s.takeOpened();
      await s.tap(s.text('Forum thread'));
      expect(await nextOpened(), contains('fractalsoftworks.com/forum'));
      await s.tap(s.text('Source code'));
      expect(await nextOpened(), contains('github.com'));

      await s.tap(s.text('Hide AI summaries'));
      await s.waitFor(s.text('Show AI summary'));
      expect(settings().catalogAiSummaryMode, AiSummaryMode.never);
      await s.tap(s.text('Show AI summary'));
      await s.waitFor(s.text('Hide AI summaries'));
      expect(settings().catalogAiSummaryMode, AiSummaryMode.whenNoAuthorText);

      await s.tap(s.tip('Close'));
      await s.waitGone(s.text('Get it'));
      await clearSearch();
    });

    await step('a cut-off summary shows whole in a tooltip inside the '
        'window (CAT-DLG-16)', () async {
      // At the sandbox's usual size this summary fits in its three lines.
      // A narrow window cuts it off. The dialog checks for that when it
      // opens, so the window is narrowed first.
      final usualSize = await windowManager.getSize();
      await windowManager.setSize(Size(1100, usualSize.height));
      try {
        await search('industrial.evolution');
        await s.tap(s.text('Industrial.Evolution'));
        await s.waitFor(s.text('Get it'));
        await s.hover(s.type('_Summary'));
        final tooltip = s.type('TooltipFrame');
        await s.waitFor(tooltip, what: 'the summary tooltip');
        await s.shot('catalog-07b-summary-tooltip');

        final view = s.tester.view;
        final window = view.physicalSize / view.devicePixelRatio;
        final rect = s.tester.getRect(tooltip.last);
        expect(rect.left, greaterThanOrEqualTo(0), reason: 'left: $rect');
        expect(
          rect.right,
          lessThanOrEqualTo(window.width),
          reason: 'right: $rect, window $window',
        );
        // As wide as the cards' hover summary at most, plus its frame.
        expect(rect.width, lessThan(560), reason: 'width: $rect');

        await s.tap(s.tip('Close'));
        await s.waitGone(s.text('Get it'));
      } finally {
        await windowManager.setSize(usualSize);
      }
    });

    await step('Escape closes the download menu, not the dialog '
        '(CAT-DLG-14)', () async {
      await search('ai-tweaks');
      await s.tap(s.text('AI-Tweaks'));
      await s.waitFor(s.text('Get it'));
      await s.tap(s.tip('Other download options'));
      final menuItem = s.textHas('Version checker');
      await s.waitFor(menuItem);
      await s.pressKey(LogicalKeyboardKey.escape);
      await s.waitGone(menuItem);
      expect(s.text('Get it'), findsOneWidget, reason: 'the dialog stays');
      await s.tap(s.tip('Close'));
      await s.waitGone(s.text('Get it'));
    });

    // ------------------------------------------------- menu, data, browser

    await step('menu sets the AI summary mode (CAT-MENU-1)', () async {
      await s.tap(s.tip('More options'));
      await s.tap(s.text('Never'));
      await s.waitUntil(
        () => settings().catalogAiSummaryMode == AiSummaryMode.never,
        what: 'AI summaries to be off',
      );
      await s.waitGone(s.text('Never'));
      await s.tap(s.tip('More options'));
      await s.tap(s.text('Only if missing'));
      await s.waitUntil(
        () => settings().catalogAiSummaryMode == AiSummaryMode.whenNoAuthorText,
        what: 'AI summaries to be back',
      );
      await s.waitGone(s.text('Never'));
    });

    await step('data sources dialog lists the three files '
        '(CAT-MENU-3, CAT-DATA-1, CAT-DATA-2)', () async {
      await s.tap(s.tip('More options'));
      await s.tap(s.text('Data sources…'));
      await s.waitFor(s.text('Catalog Data Sources'));
      for (final source in ['Mod Details', 'Mod Extras']) {
        expect(s.text(source), findsOneWidget);
      }
      await s.waitFor(s.textHas('mods • Cached'));
      await s.shot('catalog-08-data-sources');

      s.takeCopied();
      await s.tap(s.tip('Copy URL'));
      expect(await nextCopied(), contains('mod-catalog'));
      s.takeOpened();
      await s.tap(s.text('Open cache folder'));
      expect(await nextOpened(), endsWith('cache'));
      await s.tap(s.text('Close'));
      await s.waitGone(s.text('Catalog Data Sources'));
    });

    await step('browser panel opens and closes, and asks before loading '
        '(CAT-WEB-1, CAT-WEB-2)', () async {
      await s.tap(s.tip('Show Browser'));
      await s.waitFor(s.text('Load Once'));
      expect(s.text('Always Load'), findsOneWidget);
      expect(settings().catalogBrowserPanelOpen, isTrue);
      await s.shot('catalog-09-browser-closed');
      await s.tap(s.tip('Hide Browser'));
      await s.waitGone(s.text('Load Once'));
      expect(settings().catalogBrowserPanelOpen, isFalse);
    });

    // ----------------------------------------------------------- download

    await step(
      'Install with TriOS asks before it downloads (CAT-DL-1)',
      () async {
        await search('fleet toolkit');
        final install = s.tip('supports Install with TriOS');
        await s.waitFor(
          install,
          what:
              'a card with an Install with TriOS link. Fleet Toolkit had '
              'one when this was written; pick another mod if it no longer has',
        );
        final modsBefore = s.read(AppState.mods).length;
        await s.tap(install);
        await s.waitFor(
          s.textHas('from Link'),
          timeout: const Duration(seconds: 45),
          what: 'the install confirmation',
        );
        expect(s.textHas('Download & Install'), findsOneWidget);
        await s.shot('catalog-10-install-confirm');
        await s.tap(s.text('Cancel'));
        await s.waitGone(s.textHas('from Link'));
        expect(s.read(AppState.mods).length, modsBefore);
        await clearSearch();
      },
    );
    // Last, because it makes the catalog download again.
    await step('Clear cache says what is on disk (CAT-DATA-4)', () async {
      await s.tap(s.tip('More options'));
      await s.tap(s.text('Data sources…'));
      await s.waitFor(s.text('Catalog Data Sources'));
      await s.tap(s.text('Clear cache'));
      // The file is gone, then the Catalog page downloads it again. The row
      // must follow both, and a missing file has no size to show.
      await s.waitFor(
        s.textHas('Cached 0s ago'),
        timeout: const Duration(seconds: 60),
        what: 'the row to show the new download',
      );
      expect(s.textHas('-1 B'), findsNothing);
      expect(s.textHas('Not cached'), findsNothing);
      await s.tap(s.text('Close'));
      await s.waitGone(s.text('Catalog Data Sources'));
      await s.waitUntil(
        () => total() > 500,
        timeout: const Duration(seconds: 60),
        what: 'the catalog to be loaded again',
      );
    });
  });
}
