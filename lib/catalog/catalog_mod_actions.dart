import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/trios/app_state.dart';

/// Turns an installed catalog mod on or off. Turning it on picks the highest
/// installed version. Used by the catalog card's right-click menu and the
/// details dialog's Get it panel.
void setCatalogModEnabled(WidgetRef ref, Mod mod, bool enabled) {
  if (enabled) {
    final variant = mod.findHighestVersion;
    if (variant == null) return;
    ref.read(modManager.notifier).changeActiveModVariant(mod, variant);
  } else {
    ref.read(modManager.notifier).changeActiveModVariant(mod, null);
  }
}

/// The mods [mod] needs that are missing, or installed only in a version it
/// can't use. The mod can't be turned on while there are any. This is the rule
/// the Mods page's Enable button follows.
List<String> unmetRequirementNames(WidgetRef ref, Mod mod) {
  final variant = mod.findFirstEnabledOrHighestVersion;
  final checks =
      ref.watch(AppState.modCompatibility)[variant?.smolId]?.dependencyChecks ??
      const [];
  return [
    for (final check in checks)
      if (!check.canBeSatisfiedWithInstalledMods) check.dependency.nameOrId,
  ];
}
