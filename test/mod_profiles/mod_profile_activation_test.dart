import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trios/mod_profiles/mod_profiles_manager.dart';
import 'package:trios/mod_profiles/models/mod_profile.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/models/mod_info.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/models/version.dart';

Version v(String version) => Version.parse(version, sanitizeInput: true);

ModVariant variant(String modId, String version) => ModVariant(
  modInfo: ModInfo(id: modId, version: v(version)),
  versionCheckerInfo: null,
  modFolder: Directory(''),
  hasNonBrickedModInfo: true,
  gameCoreFolder: Directory(''),
);

ShallowModVariant shallow(String modId, String version) => ShallowModVariant(
  modId: modId,
  smolVariantId: createSmolId(modId, v(version)),
  version: v(version),
);

/// The installed mods for one test: every installed version of each mod, and
/// which version (if any) is enabled right now.
class Installed {
  final Map<String, List<String>> versionsByModId;
  final Map<String, String> enabledVersionByModId;

  Installed(this.versionsByModId, {this.enabledVersionByModId = const {}});

  late final List<ModVariant> variants = [
    for (final entry in versionsByModId.entries)
      for (final version in entry.value) variant(entry.key, version),
  ];

  late final List<Mod> mods = [
    for (final modId in versionsByModId.keys)
      Mod(
        id: modId,
        isEnabledInGame: enabledVersionByModId.containsKey(modId),
        modVariants: variants.where((it) => it.modInfo.id == modId).toList(),
      ),
  ];

  late final List<ModVariant> enabledVariants = [
    for (final entry in enabledVersionByModId.entries)
      variants.firstWhere(
        (it) =>
            it.modInfo.id == entry.key &&
            it.modInfo.version == v(entry.value),
      ),
  ];

  List<ModChange> changesFor(List<ShallowModVariant> profileVariants) =>
      ModProfileManagerNotifier.computeModProfileChanges(
        ModProfile(
          id: 'profile',
          name: 'Profile',
          description: '',
          sortOrder: 0,
          enabledModVariants: profileVariants,
        ),
        mods,
        variants,
        enabledVariants,
      );

  List<ModProfileActivationStep> stepsFor(
    List<ShallowModVariant> profileVariants,
  ) => ModProfileManagerNotifier.computeActivationSteps(
    changesFor(profileVariants),
  );
}

/// Shows a step as "modId -> version", or "modId -> disabled".
String describe(ModProfileActivationStep step) =>
    '${step.mod.id} -> ${step.variant?.modInfo.version ?? 'disabled'}';

void main() {
  group('Substitute versions when the profile version is missing', () {
    test('enables the newer installed version of a mod that was off', () {
      final installed = Installed({
        'shipweaponpack': ['1.17.0'],
      });

      final steps = installed.stepsFor([shallow('shipweaponpack', '1.16.6')]);

      expect(steps.map(describe), ['shipweaponpack -> 1.17.0']);
      expect(steps.single.isSubstitute, isTrue);
    });

    test('the change list offers the same substitute the dialog shows', () {
      final installed = Installed({
        'shipweaponpack': ['1.17.0'],
      });

      final change = installed
          .changesFor([shallow('shipweaponpack', '1.16.6')])
          .single;
      final step = ModProfileManagerNotifier.computeActivationSteps([
        change,
      ]).single;

      expect(change.changeType, ModChangeType.missingVariant);
      expect(change.toVariantAlternate?.modInfo.version, v('1.17.0'));
      expect(step.variant, same(change.toVariantAlternate));
    });

    test('picks the highest installed version as the substitute', () {
      final installed = Installed({
        'underworld': ['1.8.0', '1.9.0', '1.8.9'],
      });

      final steps = installed.stepsFor([shallow('underworld', '1.8.8')]);

      expect(steps.map(describe), ['underworld -> 1.9.0']);
    });

    test('swaps an enabled older version to the substitute', () {
      final installed = Installed(
        {
          'underworld': ['1.8.0', '1.9.0'],
        },
        enabledVersionByModId: {'underworld': '1.8.0'},
      );

      final steps = installed.stepsFor([shallow('underworld', '1.8.8')]);

      expect(steps.map(describe), ['underworld -> 1.9.0']);
      expect(steps.single.isSubstitute, isTrue);
    });

    test('keeps the substitute enabled when it is already enabled', () {
      final installed = Installed(
        {
          'underworld': ['1.9.0'],
        },
        enabledVersionByModId: {'underworld': '1.9.0'},
      );

      final steps = installed.stepsFor([shallow('underworld', '1.8.8')]);

      // Asking for the version that is already enabled changes nothing on
      // disk, and the mod stays on.
      expect(steps.map(describe), ['underworld -> 1.9.0']);
    });

    test('never disables a mod whose version has a substitute', () {
      final installed = Installed(
        {
          'underworld': ['1.9.0'],
        },
        enabledVersionByModId: {'underworld': '1.9.0'},
      );

      final steps = installed.stepsFor([shallow('underworld', '1.8.8')]);

      expect(steps.where((step) => step.variant == null), isEmpty);
    });

    test('several missing versions each get their own substitute', () {
      final installed = Installed({
        'shipweaponpack': ['1.17.0'],
        'underworld': ['1.9.0'],
        'lazylib': ['3.0.0'],
      });

      final steps = installed.stepsFor([
        shallow('shipweaponpack', '1.16.6'),
        shallow('underworld', '1.8.8'),
        shallow('lazylib', '2.8.0'),
      ]);

      expect(
        steps.map(describe),
        unorderedEquals([
          'shipweaponpack -> 1.17.0',
          'underworld -> 1.9.0',
          'lazylib -> 3.0.0',
        ]),
      );
      expect(steps.every((step) => step.isSubstitute), isTrue);
    });
  });

  group('Missing versions with no substitute', () {
    test('skips a mod when only older versions are installed', () {
      final installed = Installed({
        'underworld': ['1.8.0'],
      });

      final changes = installed.changesFor([shallow('underworld', '1.9.0')]);

      expect(changes.single.changeType, ModChangeType.missingVariant);
      expect(changes.single.toVariantAlternate, isNull);
      expect(ModProfileManagerNotifier.computeActivationSteps(changes), isEmpty);
    });

    test('leaves an enabled older version alone instead of disabling it', () {
      final installed = Installed(
        {
          'underworld': ['1.8.0'],
        },
        enabledVersionByModId: {'underworld': '1.8.0'},
      );

      final steps = installed.stepsFor([shallow('underworld', '1.9.0')]);

      expect(steps, isEmpty);
    });

    test('skips a mod with the same version number but a different id', () {
      final installed = Installed({
        'underworld': ['1.9.0'],
      });

      final steps = installed.stepsFor([
        ShallowModVariant(
          modId: 'underworld',
          smolVariantId: '${createSmolId('underworld', v('1.9.0'))}-other',
          version: v('1.9.0'),
        ),
      ]);

      // The installed version is not newer than the one the profile wants,
      // so it is not offered as a substitute.
      expect(steps, isEmpty);
    });
  });

  group('Missing mods', () {
    test('skips a mod that is not installed at all', () {
      final installed = Installed({});

      final changes = installed.changesFor([shallow('underworld', '1.9.0')]);

      expect(changes.single.changeType, ModChangeType.missingMod);
      expect(ModProfileManagerNotifier.computeActivationSteps(changes), isEmpty);
    });

    test('still applies the other changes', () {
      final installed = Installed({
        'lazylib': ['3.0.0'],
      });

      final steps = installed.stepsFor([
        shallow('underworld', '1.9.0'),
        shallow('lazylib', '3.0.0'),
      ]);

      expect(steps.map(describe), ['lazylib -> 3.0.0']);
    });
  });

  group('Ordinary changes', () {
    test('enables the exact version in the profile', () {
      final installed = Installed({
        'lazylib': ['2.8.0', '3.0.0'],
      });

      final steps = installed.stepsFor([shallow('lazylib', '2.8.0')]);

      expect(steps.map(describe), ['lazylib -> 2.8.0']);
      expect(steps.single.isSubstitute, isFalse);
    });

    test('disables a mod that is not in the profile', () {
      final installed = Installed(
        {
          'lazylib': ['3.0.0'],
        },
        enabledVersionByModId: {'lazylib': '3.0.0'},
      );

      final steps = installed.stepsFor([]);

      expect(steps.map(describe), ['lazylib -> disabled']);
      expect(steps.single.isSubstitute, isFalse);
    });

    test('swaps to the exact version in the profile, even an older one', () {
      final installed = Installed(
        {
          'lazylib': ['2.8.0', '3.0.0'],
        },
        enabledVersionByModId: {'lazylib': '3.0.0'},
      );

      final steps = installed.stepsFor([shallow('lazylib', '2.8.0')]);

      expect(steps.map(describe), ['lazylib -> 2.8.0']);
      expect(steps.single.isSubstitute, isFalse);
    });

    test('makes no changes when the profile matches what is enabled', () {
      final installed = Installed(
        {
          'lazylib': ['3.0.0'],
          'underworld': ['1.9.0'],
        },
        enabledVersionByModId: {'lazylib': '3.0.0', 'underworld': '1.9.0'},
      );

      final steps = installed.stepsFor([
        shallow('lazylib', '3.0.0'),
        shallow('underworld', '1.9.0'),
      ]);

      expect(steps, isEmpty);
    });

    test('skips a change whose mod is unknown', () {
      final steps = ModProfileManagerNotifier.computeActivationSteps([
        ModChange(
          modId: 'ghost',
          mod: null,
          fromVariant: null,
          toVariant: variant('ghost', '1.0.0'),
          variantAsShallowMod: shallow('ghost', '1.0.0'),
          toVariantAlternate: null,
          changeType: ModChangeType.enable,
        ),
      ]);

      expect(steps, isEmpty);
    });
  });

  test('a profile like the bug report enables every mod it lists', () {
    // Some mods are enabled now, the profile turns on others, and two of its
    // versions are missing but have newer versions installed.
    final installed = Installed(
      {
        'lazylib': ['3.0.0'],
        'magiclib': ['1.5.0'],
        'speedup': ['1.3.0'],
        'shipweaponpack': ['1.17.0'],
        'underworld': ['1.9.0'],
        'nexerelin': ['0.12.0'],
        'oldmod': ['1.0.0'],
      },
      enabledVersionByModId: {
        'lazylib': '3.0.0',
        'magiclib': '1.5.0',
        'oldmod': '1.0.0',
      },
    );

    final profile = [
      shallow('lazylib', '3.0.0'),
      shallow('magiclib', '1.5.0'),
      shallow('speedup', '1.3.0'),
      shallow('shipweaponpack', '1.16.6'),
      shallow('underworld', '1.8.8'),
      shallow('nexerelin', '0.11.0'),
      shallow('notinstalled', '1.0.0'),
    ];

    final steps = installed.stepsFor(profile);

    expect(
      steps.map(describe),
      unorderedEquals([
        'speedup -> 1.3.0',
        'shipweaponpack -> 1.17.0',
        'underworld -> 1.9.0',
        'nexerelin -> 0.12.0',
        'oldmod -> disabled',
      ]),
    );

    // After the steps run, every installed mod in the profile is on.
    final enabledAfter = {...installed.enabledVersionByModId};
    for (final step in steps) {
      final version = step.variant?.modInfo.version;
      if (version == null) {
        enabledAfter.remove(step.mod.id);
      } else {
        enabledAfter[step.mod.id] = version.toString();
      }
    }
    expect(
      enabledAfter.keys,
      unorderedEquals([
        'lazylib',
        'magiclib',
        'speedup',
        'shipweaponpack',
        'underworld',
        'nexerelin',
      ]),
    );
  });
}
