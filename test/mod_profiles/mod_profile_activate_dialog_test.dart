import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trios/mod_profiles/mod_profiles_manager.dart';
import 'package:trios/mod_profiles/models/mod_profile.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/models/mod_info.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/models/version.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/mod_variants.dart';

Version v(String version) => Version.parse(version, sanitizeInput: true);

final installedVariant = ModVariant(
  modInfo: ModInfo(id: 'aitweaks', name: 'AI Tweaks', version: v('2.2.10')),
  versionCheckerInfo: null,
  modFolder: Directory(''),
  hasNonBrickedModInfo: true,
  gameCoreFolder: Directory(''),
);

final installedMod = Mod(
  id: 'aitweaks',
  isEnabledInGame: false,
  modVariants: [installedVariant],
);

/// Wants AI Tweaks 2.1.9, which isn't installed, so the dialog shows both
/// the "Activate (ignore missing mods)" and "Back up Profile & Activate"
/// buttons.
final profile = ModProfile(
  id: 'mine',
  name: 'Mine',
  description: '',
  sortOrder: 0,
  enabledModVariants: [
    ShallowModVariant(
      modId: 'aitweaks',
      modName: 'AI Tweaks',
      smolVariantId: createSmolId('aitweaks', v('2.1.9')),
      version: v('2.1.9'),
    ),
  ],
);

/// Records what the dialog's buttons ask for, without touching any files.
class RecordingProfiles extends ModProfileManagerNotifier {
  final activated = <String>[];
  final cloned = <String>[];

  @override
  Future<ModProfiles> build() async => ModProfiles(modProfiles: [profile]);

  @override
  Future<void> activateModProfile(String modProfileId) async {
    activated.add(modProfileId);
  }

  @override
  void cloneModProfile(ModProfile profile) {
    cloned.add(profile.id);
  }
}

class FixedModVariants extends ModVariantsNotifier {
  @override
  Future<List<ModVariant>> build() async => [installedVariant];
}

void main() {
  late RecordingProfiles notifier;

  Future<void> openDialog(WidgetTester tester) async {
    notifier = RecordingProfiles();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          modProfilesProvider.overrideWith(() => notifier),
          AppState.modVariants.overrideWith(FixedModVariants.new),
          AppState.mods.overrideWithValue([installedMod]),
          AppState.enabledModVariants.overrideWithValue([]),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => ref
                  .read(modProfilesProvider.notifier)
                  .showActivateDialog(profile, context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text("Activate 'Mine'?"), findsOneWidget);
  }

  // The buttons used to reach the notifier through its own provider, which
  // Riverpod refuses in debug builds ("A provider cannot depend on itself"),
  // so nothing happened.
  testWidgets('Activate activates the profile', (tester) async {
    await openDialog(tester);
    await tester.tap(find.text('Activate (ignore missing mods)'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(notifier.activated, ['mine']);
    expect(notifier.cloned, isEmpty);
    expect(find.text("Activate 'Mine'?"), findsNothing);
  });

  testWidgets('Back up Profile & Activate copies, then activates', (
    tester,
  ) async {
    await openDialog(tester);
    await tester.tap(find.text('Back up Profile & Activate'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(notifier.cloned, ['mine']);
    expect(notifier.activated, ['mine']);
  });
}
