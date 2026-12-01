import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:trios/mod_manager/mod_manager_extensions.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/thirdparty/dartx/comparable.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/generic_settings_manager.dart';
import 'package:trios/utils/logging.dart';
import 'package:trios/widgets/moving_tooltip.dart';
import 'package:trios/widgets/text_with_icon.dart';

import '../models/mod_variant.dart';
import '../utils/generic_settings_notifier.dart';
import '../widgets/svg_image_icon.dart';
import 'models/mod_profile.dart';

final modProfilesProvider =
    AsyncNotifierProvider<ModProfileManagerNotifier, ModProfiles>(
      ModProfileManagerNotifier.new,
    );

// isChangingProfile state
bool isChangingModProfileProvider = false;

/// Stores [ModProfile]s, provides methods to manage them, observable state.
class ModProfilesSettingsManager
    extends GenericAsyncSettingsManager<ModProfiles> {
  @override
  String get fileName => "trios_mod_profiles-v2.json";

  @override
  ModProfiles Function(Map<String, dynamic> map) get fromMap =>
      (json) => ModProfilesMapper.fromMap(json);

  @override
  Map<String, dynamic> Function(ModProfiles) get toMap =>
      (state) => state.toMap();

  @override
  FileFormat get fileFormat => FileFormat.json;
}

class ModProfileManagerNotifier
    extends GenericSettingsAsyncNotifier<ModProfiles> {
  bool _pauseAutomaticProfileUpdates = false;

  @override
  ModProfiles createDefaultState() => const ModProfiles(modProfiles: []);

  @override
  Future<ModProfiles> build() async {
    // Load the initial state
    var initialState = await super.build();
    final settingsFile = settingsManager.settingsFile;

    // Look for pre-1.0 double/triple encoded json files and migrate them to proper json
    initialState = await migrateFromV1(settingsFile, initialState);

    // Set up the listener to watch enabled mod variants
    ref.listen<List<ModVariant>>(AppState.enabledModVariants, (previous, next) {
      updateFromModList();
    });

    return initialState;
  }

  Future<ModProfiles> migrateFromV1(
    File settingsFile,
    ModProfiles initialState,
  ) async {
    // Look for pre-1.0 double/triple encoded json files and migrate them to proper json
    final existingJsonFile = settingsFile.parent
        .resolve("trios_mod_profiles.json")
        .toFile();
    if (initialState.modProfiles.isEmpty && existingJsonFile.existsSync()) {
      try {
        Fimber.i("Migrating mod profiles to proper json.");
        final jsonContents = existingJsonFile.readAsStringSync();
        final modProfiles = ModProfilesMapper.fromMap(
          jsonDecode(jsonDecode(jsonDecode(jsonContents))),
        );

        if (modProfiles.modProfiles.isNotEmpty) {
          await existingJsonFile.rename("${existingJsonFile.path}.bak");
          initialState = modProfiles;
          state = AsyncData(initialState);
          await settingsManager.scheduleWrite(initialState);
        }
      } catch (e, stack) {
        Fimber.e(
          "Failed to migrate mod profiles to proper json.",
          ex: e,
          stacktrace: stack,
        );
      }
    }
    return initialState;
  }

  @override
  GenericAsyncSettingsManager<ModProfiles> createSettingsManager() {
    return ModProfilesSettingsManager();
  }

  ModProfile? getCurrentModProfile() {
    final currentProfileId = ref.watch(
      appSettings.select((s) => s.activeModProfileId),
    );
    return state.value?.modProfiles.firstWhereOrNull(
      (profile) => profile.id == currentProfileId,
    );
  }

  void updateFromModList() {
    if (_pauseAutomaticProfileUpdates) return;

    final mods = ref.read(AppState.enabledModVariants);
    final enabledModVariants = mods.sortedByName
        .map((variant) => ShallowModVariant.fromModVariant(variant))
        .toList();

    Fimber.d("Updating mod profile with ${enabledModVariants.length} mods");

    final currentProfile = getCurrentModProfile();
    if (currentProfile != null) {
      final updatedProfile = currentProfile.copyWith(
        enabledModVariants: enabledModVariants,
        dateModified: DateTime.now(),
      );
      updateModProfile(updatedProfile);
    }
  }

  void cloneModProfile(ModProfile profile) {
    createModProfile(
      '${profile.name} (Copy)',
      enabledModVariants: profile.enabledModVariants,
    );
  }

  void createModProfile(
    String name, {
    String description = '',
    int? sortOrder,
    List<ShallowModVariant> enabledModVariants = const [],
  }) {
    final newModProfile = ModProfile.newProfile(
      name,
      enabledModVariants,
      description: description,
      sortOrder:
          sortOrder ??
          (state.value?.modProfiles.map((e) => e.sortOrder).maxOrNull ?? 0) + 1,
    );

    updateState(
      (prevState) => prevState.copyWith(
        modProfiles: [...?state.value?.modProfiles, newModProfile],
      ),
    );
  }

  void updateModProfile(ModProfile updatedProfile) {
    final startingState = state.value ?? const ModProfiles(modProfiles: []);

    final newModProfiles = startingState.modProfiles
        .map(
          (profile) =>
              profile.id == updatedProfile.id ? updatedProfile : profile,
        )
        .toList();

    updateState((oldState) => oldState.copyWith(modProfiles: newModProfiles));
  }

  void removeModProfile(String modProfileId) {
    if (!state.hasValue || state.value?.modProfiles.isEmpty == true) {
      return;
    }

    final newModProfiles = state.value!.modProfiles
        .where((profile) => profile.id != modProfileId)
        .toList();
    updateState((oldState) => oldState.copyWith(modProfiles: newModProfiles));
  }

  /// Computes the differences between what mods are currently enabled and
  /// what mods are enabled within the specified [modProfileId], returning
  /// a list of changes (enable, disable, swap, missing).
  static List<ModChange> computeModProfileChanges(
    ModProfile profile,
    List<Mod> allMods,
    List<ModVariant> modVariants,
    List<ModVariant> currentlyEnabledModVariants,
  ) {
    final currentlyEnabledShallows = currentlyEnabledModVariants.sortedByName
        .map((variant) => ShallowModVariant.fromModVariant(variant))
        .toList();
    final profileShallows = profile.enabledModVariants;

    // Look-up tables built once. Searching the lists directly meant scanning
    // every variant for every changed mod, and each comparison rebuilt the
    // variant's smolId string. That was the slowest part of toggling a mod.
    final variantsBySmolId = {for (final v in modVariants) v.smolId: v};
    final modsById = {for (final mod in allMods) mod.id: mod};

    // Map of modId to ShallowModVariant
    final currentModIdToShallow = {
      for (var item in currentlyEnabledShallows) item.modId: item,
    };

    final profileModIdToShallow = {
      for (final item in profileShallows) item.modId: item,
    };

    // Mods present in both current and profile
    final modIdsInBoth = currentModIdToShallow.keys.toSet().intersection(
      profileModIdToShallow.keys.toSet(),
    );

    // Mods to swap
    final toSwap = modIdsInBoth
        .where((modId) {
          final currentVariant = currentModIdToShallow[modId]!;
          final profileVariant = profileModIdToShallow[modId]!;
          return currentVariant.smolVariantId != profileVariant.smolVariantId;
        })
        .map((modId) {
          final mod = modsById[modId];
          final fromVariant =
              variantsBySmolId[currentModIdToShallow[modId]!.smolVariantId];
          final modProfileVariant = profileModIdToShallow[modId];
          final toVariant = variantsBySmolId[modProfileVariant!.smolVariantId];

          if (toVariant == null) {
            // Missing variant
            return ModChange(
              modId: modId,
              mod: mod,
              fromVariant: fromVariant,
              toVariant: null,
              variantAsShallowMod: modProfileVariant,
              toVariantAlternate: _calculateBestAlternateForMissingVariant(
                mod,
                modProfileVariant,
              ),
              changeType: ModChangeType.missingVariant,
            );
          }

          // Swap
          return ModChange(
            modId: modId,
            mod: mod,
            fromVariant: fromVariant,
            toVariant: toVariant,
            variantAsShallowMod: modProfileVariant,
            toVariantAlternate: null,
            changeType: ModChangeType.swap,
          );
        })
        .toList();

    // Mods to enable
    final modIdsToEnable = profileModIdToShallow.keys.toSet().difference(
      currentModIdToShallow.keys.toSet(),
    );

    final toEnable = modIdsToEnable.map((modId) {
      final mod = modsById[modId];
      final modProfileVariant = profileModIdToShallow[modId];
      final toVariant = variantsBySmolId[modProfileVariant!.smolVariantId];

      if (mod == null) {
        // Missing mod
        return ModChange(
          modId: modId,
          mod: mod,
          fromVariant: null,
          toVariant: null,
          variantAsShallowMod: modProfileVariant,
          toVariantAlternate: null,
          changeType: ModChangeType.missingMod,
        );
      }

      if (toVariant == null) {
        // Mod exists, but the requested variant doesn't.
        return ModChange(
          modId: modId,
          mod: mod,
          fromVariant: null,
          toVariant: null,
          variantAsShallowMod: modProfileVariant,
          toVariantAlternate: _calculateBestAlternateForMissingVariant(
            mod,
            modProfileVariant,
          ),
          changeType: ModChangeType.missingVariant,
        );
      }

      // Enable
      return ModChange(
        modId: modId,
        mod: mod,
        fromVariant: null,
        toVariant: toVariant,
        variantAsShallowMod: modProfileVariant,
        toVariantAlternate: null,
        changeType: ModChangeType.enable,
      );
    }).toList();

    // Mods to disable
    final modIdsToDisable = currentModIdToShallow.keys.toSet().difference(
      profileModIdToShallow.keys.toSet(),
    );

    final toDisable = modIdsToDisable.map((modId) {
      final mod = modsById[modId];
      final modProfileVariant = profileModIdToShallow[modId];
      final fromVariant = variantsBySmolId[modProfileVariant?.smolVariantId];

      // Disable
      return ModChange(
        modId: modId,
        mod: mod,
        fromVariant: fromVariant,
        toVariant: null,
        variantAsShallowMod: modProfileVariant,
        toVariantAlternate: null,
        changeType: ModChangeType.disable,
      );
    }).toList();

    return [...toSwap, ...toEnable, ...toDisable];
  }

  /// Turns the [changes] from [computeModProfileChanges] into the variant
  /// changes that activating the profile makes, in the same order.
  ///
  /// Missing mods are skipped. A missing version is replaced by its
  /// substitute (`toVariantAlternate`), which is what the activate dialog
  /// promises. A missing version with no substitute is skipped.
  static List<ModProfileActivationStep> computeActivationSteps(
    List<ModChange> changes,
  ) {
    final steps = <ModProfileActivationStep>[];
    for (final change in changes) {
      final mod = change.mod;
      if (mod == null) continue;

      switch (change.changeType) {
        case ModChangeType.missingMod:
          continue;
        case ModChangeType.missingVariant:
          final substitute = change.toVariantAlternate;
          if (substitute == null) continue;
          steps.add(
            ModProfileActivationStep(
              mod: mod,
              variant: substitute,
              isSubstitute: true,
            ),
          );
        case ModChangeType.enable:
        case ModChangeType.disable:
        case ModChangeType.swap:
          steps.add(
            ModProfileActivationStep(
              mod: mod,
              variant: change.toVariant,
              isSubstitute: false,
            ),
          );
      }
    }
    return steps;
  }

  static ModVariant? _calculateBestAlternateForMissingVariant(
    Mod? mod,
    ShallowModVariant? modProfileVariant,
  ) {
    final highestVersion = mod?.findHighestVersion;
    final targetVersion = modProfileVariant?.version;

    final toVariantAlternate = highestVersion?.bestVersion == null
        ? null
        : targetVersion == null
        ? highestVersion
        : highestVersion!.bestVersion! > targetVersion
        ? highestVersion
        : null;
    return toVariantAlternate;
  }

  Future<void> activateModProfile(String modProfileId) async {
    Fimber.i("Activating mod profile $modProfileId.");
    final modVariantsNotifier = ref.read(AppState.modVariants.notifier);
    final modManagerNotifier = ref.read(modManager.notifier);

    try {
      final profile = state.value?.modProfiles.firstWhereOrNull(
        (profile) => profile.id == modProfileId,
      );
      if (profile == null) {
        Fimber.w("Profile $modProfileId not found.");
        return;
      }
      final activeProfileId = ref.read(
        appSettings.select((s) => s.activeModProfileId),
      );
      if (activeProfileId == modProfileId) {
        Fimber.i("Profile $modProfileId is already active.");
        return;
      }

      final allMods = ref.read(AppState.mods);
      final modVariants = ref.read(AppState.modVariants).value ?? [];
      final currentlyEnabledModVariants = ref.read(AppState.enabledModVariants);
      final changes = computeModProfileChanges(
        profile,
        allMods,
        modVariants,
        currentlyEnabledModVariants,
      );

      // Pause automatic profile updates while swapping
      Fimber.i("Pausing profile updates while swapping.");
      _pauseAutomaticProfileUpdates = true;
      modVariantsNotifier.shouldAutomaticallyReloadOnFilesChanged = false;
      isChangingModProfileProvider = true;

      final steps = computeActivationSteps(changes);
      final skippedModIds = changes
          .map((change) => change.modId)
          .toSet()
          .difference(steps.map((step) => step.mod.id).toSet());
      for (final modId in skippedModIds) {
        Fimber.w(
          "Cannot apply change for modId $modId due to missing mod or variant.",
        );
      }

      for (final step in steps) {
        Fimber.d(
          "Changing active mod variant for ${step.mod.id} to ${step.variant?.smolId}"
          "${step.isSubstitute ? " (substitute for a missing version)" : ""}.",
        );
        // Should check for game version, but we don't have a WidgetRef here.
        await modManagerNotifier.changeActiveModVariant(
          step.mod,
          step.variant,
          notifyWatchers: false,
          validateDependencies: false,
        );
      }

      // Fimber.i("here1.");
      await modManagerNotifier.validateModDependencies();
      // Fimber.i("here2.");
      ref
          .read(appSettings.notifier)
          .update((s) => s.copyWith(activeModProfileId: modProfileId));
      // Fimber.i("here3.");
      Fimber.i("Finished activating mod profile $modProfileId.");
    } catch (e, stack) {
      Fimber.e(
        "Failed to activate mod profile $modProfileId.",
        ex: e,
        stacktrace: stack,
      );
    } finally {
      // Fimber.i("here4.");
      _pauseAutomaticProfileUpdates = false;
      modVariantsNotifier.shouldAutomaticallyReloadOnFilesChanged = true;
      isChangingModProfileProvider = false;
      // Reload all just in case.
      await modVariantsNotifier.reloadModVariants();
      Fimber.i("Resuming profile updates.");
    }
  }

  Future<void> saveCurrentModListToProfile(String profileId) async {
    final currentProfile = getCurrentModProfile();
    if (currentProfile == null) {
      Fimber.w("No current profile to save to.");
      return;
    }
    final currentMods = ref.read(AppState.enabledModVariants);
    final currentShallows = currentMods.sortedByName
        .map((variant) => ShallowModVariant.fromModVariant(variant))
        .toList();
    final newProfile = currentProfile.copyWith(
      enabledModVariants: currentShallows,
      dateModified: DateTime.now(),
    );
    updateModProfile(newProfile);
  }

  void showActivateDialog(ModProfile profile, BuildContext context) {
    if (!context.mounted) {
      return;
    }

    final allMods = ref.read(AppState.mods);
    final modVariants = ref.read(AppState.modVariants).value ?? [];
    final currentlyEnabledModVariants = ref.read(AppState.enabledModVariants);
    final changes = computeModProfileChanges(
      profile,
      allMods,
      modVariants,
      currentlyEnabledModVariants,
    );

    // Group changes by type
    final modsToEnable = changes
        .where((c) => c.changeType == ModChangeType.enable)
        .toList();
    final modsToDisable = changes
        .where((c) => c.changeType == ModChangeType.disable)
        .toList();
    final modsToSwap = changes
        .where((c) => c.changeType == ModChangeType.swap)
        .toList();
    final missingMods = changes
        .where((c) => c.changeType == ModChangeType.missingMod)
        .toList();
    final missingVariants = changes
        .where((c) => c.changeType == ModChangeType.missingVariant)
        .toList();
    final latestVariants = (ref.read(
      AppState.mods,
    )).map((mod) => mod.findHighestVersion).nonNulls.toList();
    final modIconsById = Map.fromEntries(
      latestVariants.map((e) => MapEntry(e.modInfo.id, e.iconFilePath)),
    );

    showDialog(
      context: context,
      builder: (context) {
        final hasMissingModsOrVariants =
            missingMods.isNotEmpty || missingVariants.isNotEmpty;
        final theme = Theme.of(context);
        final iconColor = theme.iconTheme.color?.withOpacity(0.8);
        return AlertDialog(
          title: Text("Activate '${profile.name}'?"),
          content: changes.isEmpty
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      "The new profile will be activated and is identical to your current profile.",
                    ),
                  ],
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Mods Being Enabled, Disabled, or Changing Version",
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      // if (modsToEnable.isNotEmpty)
                      _buildChangeSection(
                        null,
                        "Enabling mod",
                        modsToEnable,
                        Icons.check,
                        iconColor,
                        modIconsById,
                        context,
                      ),
                      // if (modsToDisable.isNotEmpty)
                      const SizedBox(height: 8),
                      _buildChangeSection(
                        null,
                        "Disabling mod",
                        modsToDisable,
                        Icons.close,
                        iconColor,
                        modIconsById,
                        context,
                      ),
                      // if (modsToSwap.isNotEmpty)
                      const SizedBox(height: 8),
                      _buildChangeSection(
                        null,
                        "Swapping version",
                        modsToSwap,
                        Icons.swap_horiz,
                        iconColor,
                        modIconsById,
                        context,
                      ),
                      if (hasMissingModsOrVariants)
                        Column(
                          children: [
                            const SizedBox(height: 8),
                            _buildMissingModsSection(
                              missingMods,
                              missingVariants,
                              iconColor,
                              modIconsById,
                              context,
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: const Text('Cancel'),
            ),
            TextButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                activateModProfile(profile.id);
              },
              icon: hasMissingModsOrVariants ? const Icon(Icons.warning) : null,
              label: Text(
                hasMissingModsOrVariants
                    ? 'Activate (ignore missing mods)'
                    : 'Activate',
              ),
            ),
            if (hasMissingModsOrVariants)
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  cloneModProfile(profile);
                  activateModProfile(profile.id);
                },
                icon: const SvgImageIcon("assets/images/icon-clone.svg"),
                label: const Text('Back up Profile & Activate'),
              ),
          ],
        );
      },
    );
  }

  Widget _buildChangeSection(
    String? title,
    String? tooltip,
    List<ModChange> changes,
    IconData icon,
    Color? iconColor,
    Map<String, String?> modIconsById,
    BuildContext context,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          TextWithIcon(
            text: title,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.bold,
              fontSize: 18,
              color: theme.colorScheme.onSurface,
            ),
          ),
        if (title != null) const SizedBox(height: 8),
        ...changes.map((change) {
          final modName =
              change.mod?.findFirstEnabledOrHighestVersion?.modInfo.nameOrId ??
              'Unknown Mod (${change.modId})';
          String description;
          switch (change.changeType) {
            case ModChangeType.enable:
              description =
                  change.toVariant?.modInfo.formattedNameVersion ?? modName;
              break;
            case ModChangeType.disable:
              description =
                  change.fromVariant?.modInfo.formattedNameVersion ?? modName;
              break;
            case ModChangeType.swap:
              final fromVersion =
                  change.fromVariant?.modInfo.version?.toString() ?? 'Unknown';
              final toVersion =
                  change.toVariant?.modInfo.version?.toString() ?? 'Unknown';
              description = '$modName $fromVersion → $toVersion';
              break;
            default:
              description = modName;
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: TextWithIcon(
              leading: MovingTooltipWidget.text(
                message: tooltip,
                child: Icon(icon, color: iconColor, size: 20),
              ),
              widget: TextWithIcon(
                leading: modIconsById[change.modId] != null
                    ? Image.file(
                        modIconsById[change.modId]!.toFile(),
                        width: 20,
                      )
                    : null,
                text: description,
                style: GoogleFonts.roboto(
                  textStyle: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMissingModsSection(
    List<ModChange> missingMods,
    List<ModChange> missingVariants,
    Color? iconColor,
    Map<String, String?> modIconsById,
    BuildContext context,
  ) {
    final theme = Theme.of(context);

    Widget buildRow(
      ModChange change,
      String text,
      IconData icon,
      String tooltip,
    ) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: TextWithIcon(
          leading: MovingTooltipWidget.text(
            message: tooltip,
            child: Icon(icon, color: iconColor, size: 20),
          ),
          widget: TextWithIcon(
            leading: modIconsById[change.modId] != null
                ? Image.file(modIconsById[change.modId]!.toFile(), width: 20)
                : null,
            text: text,
            style: GoogleFonts.roboto(
              textStyle: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 14,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (missingMods.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextWithIcon(
                text: 'Missing Mods',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              ...missingMods.map((change) {
                final modId = change.modId;
                return buildRow(
                  change,
                  'Mod "$modId" is missing.',
                  Icons.warning,
                  "Missing Mod",
                );
              }),
            ],
          ),
        if (missingMods.isNotEmpty && missingVariants.isNotEmpty)
          const SizedBox(height: 8),
        if (missingVariants.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextWithIcon(
                text: 'Missing Versions',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              ...missingVariants.map((change) {
                final modName =
                    change
                        .mod
                        ?.findFirstEnabledOrHighestVersion
                        ?.modInfo
                        .nameOrId ??
                    'Unknown Mod (${change.modId})';
                final hasAlt = change.toVariantAlternate != null;
                final text = hasAlt
                    ? 'Version ${change.variantAsShallowMod?.version} of "$modName" is not available, so ${change.toVariantAlternate!.bestVersion} will be used instead.'
                    : 'Version ${change.variantAsShallowMod?.version} of "$modName" is not available.';
                return buildRow(
                  change,
                  text,
                  hasAlt ? Icons.upgrade : Icons.warning,
                  hasAlt ? "Version substituted" : "Version missing",
                );
              }),
            ],
          ),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: () {
            Clipboard.setData(
              ClipboardData(
                text:
                    (missingMods.map((e) => e.variantAsShallowMod).toList() +
                            missingVariants
                                .map((e) => e.variantAsShallowMod)
                                .toList())
                        .nonNulls
                        .joinToString(
                          separator: '\n',
                          transform: (ShallowModVariant e) =>
                              "${e.modName ?? e.modId} - ${e.version}",
                        ),
              ),
            );
          },
          child: const Text("Copy missing to clipboard"),
        ),
        const SizedBox(height: 8),
        if (missingMods.isNotEmpty ||
            missingVariants
                .where((vari) => vari.toVariantAlternate == null)
                .isNotEmpty)
          Text(
            "Missing mods will be discarded from your profile after activating.",
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        // const SizedBox(height: 8),
      ],
    );
  }
}

enum ModChangeType { enable, disable, swap, missingMod, missingVariant }

/// One variant change made while activating a mod profile.
class ModProfileActivationStep {
  final Mod mod;

  /// The variant to enable, or null to disable the mod.
  final ModVariant? variant;

  /// True when [variant] stands in for a version the profile wants but
  /// isn't installed.
  final bool isSubstitute;

  ModProfileActivationStep({
    required this.mod,
    required this.variant,
    required this.isSubstitute,
  });
}

class ModChange {
  final String modId;
  final Mod? mod;
  final ModVariant? fromVariant;
  final ModVariant? toVariant;
  final ShallowModVariant? variantAsShallowMod;

  /// If desired variant is not available, this is an alternate that was found.
  final ModVariant? toVariantAlternate;
  final ModChangeType changeType;

  ModChange({
    required this.modId,
    required this.mod,
    required this.fromVariant,
    required this.toVariant,
    required this.variantAsShallowMod,
    required this.toVariantAlternate,
    required this.changeType,
  });

  @override
  String toString() {
    return 'ModChange{modId: $modId, mod: $mod, fromVariant: $fromVariant, toVariant: $toVariant, modProfileVariant: $variantAsShallowMod, toVariantAlternate: $toVariantAlternate, changeType: $changeType}';
  }
}
