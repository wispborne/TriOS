import 'package:flutter_test/flutter_test.dart';
import 'package:trios/faction_viewer/faction_knowledge.dart';
import 'package:trios/faction_viewer/faction_manager.dart';
import 'package:trios/faction_viewer/models/faction.dart';
import 'package:trios/fighter_viewer/models/wing.dart';
import 'package:trios/fighter_viewer/wings_manager.dart';

import '../riverpod_test_helpers.dart';

class _FakeWingList extends WingListNotifier {
  @override
  Stream<List<Wing>> build() =>
      Stream.value([Wing(id: 'talon_wing', tags: 'base_bp, , lowtech_bp')]);
}

void main() {
  // The Codex turned grey once the wing list loaded: the wing faction lookup
  // threw on any wing with tags.
  test('wing faction lookup works for wings with tags', () async {
    final container = createTestContainer(
      overrides: [
        wingListNotifierProvider.overrideWith(_FakeWingList.new),
        mergedFactionListProvider.overrideWith(
          (ref, onlyEnabledMods) => [
            Faction(
              mergeKey: 'heg',
              id: 'hegemony',
              displayName: 'Hegemony',
              knownFighterTags: ['base_bp'],
              showInIntelTab: true,
            ),
          ],
        ),
      ],
    );

    await awaitFirstValue(container, wingListNotifierProvider);
    final knowledge = container.read(wingFactionKnowledgeProvider(false));

    expect(knowledge.factionKeysOf('talon_wing'), ['heg']);
  });
}
