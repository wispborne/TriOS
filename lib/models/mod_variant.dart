import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dart_extensions_methods/dart_extension_methods.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/models/version.dart';
import 'package:trios/models/version_checker_info.dart';
import 'package:trios/utils/dart_mappable_utils.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/logging.dart';

import 'mod_info.dart';

part 'mod_variant.mapper.dart';

typedef SmolId = String;

@MappableClass()
class ModVariant with ModVariantMappable implements Comparable<ModVariant> {
  final ModInfo modInfo;
  final VersionCheckerInfo? versionCheckerInfo;
  @MappableField(hook: DirectoryHook())
  final Directory modFolder;
  final bool hasNonBrickedModInfo;

  // Really shouldn't be in here, and neither should the icon generation logic.
  // Should move that to an extension method and have the cache populated when generating variants.
  @MappableField(hook: DirectoryHook())
  final Directory gameCoreFolder;

  ModVariant({
    required this.modInfo,
    required this.versionCheckerInfo,
    required this.modFolder,
    required this.hasNonBrickedModInfo,
    required this.gameCoreFolder,
  });

  String get smolId => createSmolId(modInfo.id, modInfo.version);

  /// In-memory cache, won't be updated if the mod's icon changes until restart.
  /// Better than re-reading the files every time, though.
  /// Key is the mod id (not smolId).
  ///
  /// Filled in on demand by [iconFilePath]. Finding a mod's icon means checking
  /// six filenames and possibly reading LunaLib's config, so it's only worth
  /// doing for mods whose icon is actually drawn.
  static Map<String, String?> iconCache = {};

  String? get iconFilePath => iconCache.putIfAbsent(
    modInfo.id,
    () => _calculateIconPath(gameCoreFolder),
  );

  String? _calculateIconPath(Directory gameCoreFolder) {
    String? path;

    final pathInRootFolder = modIconFilePaths
        .map((path) => modFolder.resolve(path))
        .firstWhereOrNull((file) => file.existsSync())
        ?.path;

    if (pathInRootFolder != null) {
      return pathInRootFolder;
    }

    final lunaSettings = modFolder
        .resolve("data/config/LunaSettingsConfig.json")
        .toFile();
    if (lunaSettings.existsSync()) {
      try {
        final lunaSettingsIconPath =
            (lunaSettings
                        .readAsStringSyncAllowingMalformed()
                        .parseJsonToMap()
                        .entries
                        .first
                        .value
                    as Map<String, dynamic>)
                .entries
                .firstWhereOrNull(
                  (entry) =>
                      entry.key.toLowerCase().containsIgnoreCase("iconPath"),
                )
                ?.value;
        if (lunaSettingsIconPath is String) {
          final icon = modFolder.resolve(lunaSettingsIconPath).toFile();
          if (icon.existsSync()) {
            path = icon.path;
          } else {
            // Check to see if it's using a vanilla asset path.
            final vanillaIcon = gameCoreFolder
                .resolve(lunaSettingsIconPath)
                .toFile();
            if (vanillaIcon.existsSync()) {
              path = vanillaIcon.path;
            }
          }
        }
      } catch (e) {
        Fimber.d("Error reading LunaSettingsConfig.json: $e");
      }

      return path;
    }

    return null;
  }

  static String generateUniqueVariantFolderName(ModInfo modInfo) =>
      "${modInfo.nameOrId.take(100)}-${modInfo.version}"
          .fixFilenameForFileSystem();

  /// Don't use this for sorting! Use ModVariant directly, as it has multiple fallbacks.
  ///
  /// Returns the version in Version Checker if possible (authors sometimes will do `0.35` in ModInfo but `0.3.5` in Version Checker)
  /// and falls back to the `mod_info.json` version.
  Version? get bestVersion {
    return versionCheckerVersion ?? modInfo.version;
  }

  Version? get versionCheckerVersion => versionCheckerInfo?.modVersion
      ?.toString()
      .let((it) => Version.parse(it, sanitizeInput: false));

  bool get isModInfoEnabled => hasNonBrickedModInfo;

  bool isEnabled(List<Mod> mods) => mod(mods)?.isEnabled(this) == true;

  Mod? mod(List<Mod> mods) {
    return mods.firstWhereOrNull((mod) => mod.id == modInfo.id);
  }

  File? get modInfoFile => getModInfoFile(modFolder);

  /// Compares using the Version Checker version if available.
  /// If not available OR both are the same version in that file, falls back to the `mod_info.json` version (which has all non-numeric chars stripped out).
  /// If that is also the same, it will compare the `mod_info.json` as a string.
  @override
  int compareTo(ModVariant? other) {
    if (other == null) return -1;
    int result = 0;

    if (versionCheckerVersion != null && other.versionCheckerVersion != null) {
      result = versionCheckerVersion!.compareTo(other.versionCheckerVersion!);
    }
    if (result != 0) {
      return result;
    }
    result = modInfo.version?.compareTo(other.modInfo.version) ?? 0;
    if (result != 0) {
      return result;
    }

    return modInfo.version.toString().compareTo(
      other.modInfo.version.toString(),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ModVariant && other.smolId == smolId;
  }

  @override
  int get hashCode => smolId.hashCode;
}

extension ModVariantLoadOrder on Iterable<ModVariant> {
  /// Puts variants in the order the game loads them: by `sortString` if the
  /// mod declares one, otherwise its display name. The game uses a
  /// case-sensitive comparison, so uppercase names come first. Ties are broken
  /// by mod id to keep the order stable.
  List<ModVariant> sortedByGameLoadOrder() {
    final sorted = toList();
    sorted.sort((a, b) {
      final result = a.modInfo.loadOrderKey.compareTo(b.modInfo.loadOrderKey);
      return result != 0 ? result : a.modInfo.id.compareTo(b.modInfo.id);
    });
    return sorted;
  }
}

const modIconFilePaths = [
  "icon.ico",
  "icon.png",
  "icon.jpg",
  "icon.jpeg",
  "icon.webp",
  "icon.gif",
];

final smolIdAllowedChars = RegExp(r'[^0-9a-zA-Z\\.\-_]');

final _smolIdCache = <String, String>{};

String createSmolId(String id, Version? version) {
  final versionString = version.toString();
  final cacheKey = '$id-$versionString';

  if (_smolIdCache.containsKey(cacheKey)) {
    return _smolIdCache[cacheKey]!;
  }

  final result =
      '${id.replaceAll(smolIdAllowedChars, '').take(6)}-${versionString.replaceAll(smolIdAllowedChars, '').take(9)}-${(id.hashCode + version.hashCode).abs()}';
  _smolIdCache[cacheKey] = result;

  if (_smolIdCache.length > 10000) {
    _smolIdCache.clear();
  }

  return result;
}
