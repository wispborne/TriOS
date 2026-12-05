import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/utils/game_data_merge.dart';
import 'package:trios/widgets/merge_mod_sources_view.dart';

MergeSource _mod(String name) => MergeSource(key: name, name: name);

const _vanilla = MergeSource.vanilla;

/// Mod sources for a ship skin. [contributors] is in the order the copies
/// were applied: the game core first, the last one wins.
ItemModSources _skin(List<MergeSource> contributors) => buildItemModSources(
  rowContributors: [contributors.first],
  sideFileContributors: contributors,
  sideFileChangedKeys: const {},
  areaNames: const {},
  hasStatsRow: false,
);

/// The attribution lines as plain text, one per line shown.
Future<List<String>> _lines(WidgetTester tester, ItemModSources sources) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => mergeModSourcesView(
            sources,
            Theme.of(context),
            fileLabel: 'Ship file',
            fallbackName: 'unused',
          ),
        ),
      ),
    ),
  );
  return tester
      .widgetList<RichText>(find.byType(RichText))
      .map((text) => text.text.toPlainText())
      // The "(+1 other mod)" suffix sits in its own widget inside the line.
      .where((text) => !text.startsWith(' ('))
      .toList();
}

void main() {
  testWidgets('a vanilla skin a mod changes names both', (tester) async {
    expect(await _lines(tester, _skin([_vanilla, _mod('PMMMVE')])), [
      'Vanilla',
      'Ship file: PMMMVE',
    ]);
  });

  testWidgets('a vanilla skin no mod changes just says Vanilla', (
    tester,
  ) async {
    expect(await _lines(tester, _skin([_vanilla])), ['Vanilla']);
  });

  testWidgets('a skin only one mod supplies names that mod', (tester) async {
    expect(await _lines(tester, _skin([_mod('Skinner')])), ['Mod: Skinner']);
  });

  testWidgets('a mod skin changed by a second mod names both', (tester) async {
    final lines = await _lines(
      tester,
      _skin([_mod('A-skins'), _mod('Z-tweaks')]),
    );
    expect(lines.first, 'Mod: A-skins');
    expect(lines[1], startsWith('Ship file: Z-tweaks'));
  });

  testWidgets('a hull keeps its Stats and Ship file lines', (tester) async {
    final sources = buildItemModSources(
      rowContributors: [_vanilla],
      sideFileContributors: [_vanilla, _mod('Resprite')],
      sideFileChangedKeys: const {},
      areaNames: const {},
    );
    expect(await _lines(tester, sources), [
      'Stats: Vanilla',
      'Ship file: Resprite',
    ]);
  });
}
