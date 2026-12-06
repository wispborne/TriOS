import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:msgpack_dart/msgpack_dart.dart' as msgpack;
import 'package:path/path.dart' as p;
import 'package:trios/models/mod_variant.dart';
import 'package:trios/ship_viewer/models/ship.dart';
import 'package:trios/ship_viewer/models/ship_skin.dart';
import 'package:trios/ship_viewer/models/ship_variant.dart';
import 'package:trios/ship_viewer/models/ship_weapon_slot.dart';
import 'package:trios/ship_viewer/models/ships_cache_payload.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/constants.dart';
import 'package:trios/utils/csv_parse_utils.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/game_data_merge.dart';
import 'package:trios/utils/game_file_resolver.dart';
import 'package:trios/utils/game_json_values.dart';
import 'package:trios/utils/log_collapser.dart';
import 'package:trios/utils/logging.dart';
import 'package:trios/utils/mod_data_files.dart';
import 'package:trios/utils/ordered_sources_provider.dart';
import 'package:trios/viewer_cache/cached_stream_list_notifier.dart';
import 'package:trios/viewer_cache/cached_variant_store.dart';
import 'package:trios/viewer_cache/graphics_index_manager.dart';
import 'package:trios/viewer_cache/parse_recorder.dart';

final isLoadingShipsList = StateProvider<bool>((ref) => false);
final isShipsListDirty = StateProvider<bool>((ref) => false);

/// Variants that define station modules, keyed by variant ID.
/// Populated as a side-effect of ship list parsing.
final moduleVariantsProvider = StateProvider<Map<String, ShipVariant>>(
  (ref) => {},
);

/// Lightweight map of ALL variant IDs to their hull IDs.
/// Used to resolve module variant ID → hull ID lookups.
final variantHullIdMapProvider = StateProvider<Map<String, String>>(
  (ref) => {},
);

/// The raw scan: one entry per source, holding that source's `ship_data.csv`
/// rows, `.ship` files and `.skin` files, unmerged. Read
/// [shipListNotifierProvider] for usable ships. Invalidate this to rescan.
final shipSourcesProvider =
    StreamNotifierProvider<ShipListNotifier, List<ShipsCachePayload>>(
      ShipListNotifier.new,
    );

/// Cached last merge result, one per toggle value. Reused when payloads,
/// source order and the image index are all unchanged.
final _lastMergedShips =
    <
      bool,
      ({
        List<ShipsCachePayload> payloads,
        String key,
        GameFileResolver resolver,
        List<Ship> ships,
      })
    >{};

/// Ships built from the merged scan. Calls `mergeShips`, builds [Ship] objects,
/// and resolves skins.
///
/// With [onlyEnabledMods] on, mods without an enabled variant are left out of
/// the merge, so a disabled mod can't override a ship's stats or sprite.
///
/// Merging here rather than during the scan means flipping the toggle is
/// quick: the scan and its cache hold every installed mod either way.
final shipListNotifierProvider = Provider.family<AsyncValue<List<Ship>>, bool>((
  ref,
  onlyEnabledMods,
) {
  final sources = ref.watch(shipSourcesProvider);
  final resolver = ref.watch(gameFileResolverProvider(onlyEnabledMods));
  final mods = ref.watch(AppState.mods);
  final variants = mods
      .map((mod) => mod.findFirstEnabledOrHighestVersion)
      .nonNulls
      .where(
        (variant) =>
            !onlyEnabledMods || variant.mod(mods)?.hasEnabledVariant == true,
      );
  final orderedSrcs = orderedSources(variants);

  final memo = _lastMergedShips[onlyEnabledMods];

  // The raw scan stream restarts when the mod list changes, and exposes no
  // payloads until its cache read finishes. Mapping that through would blank
  // the page for a few seconds — keep showing the last list that built.
  final payloads = sources.value;
  if (payloads == null) {
    return memo != null
        ? AsyncValue.data(memo.ships)
        : const AsyncValue.loading();
  }

  final key = orderedSrcs.map((s) => s.key).join('\n');
  if (memo != null &&
      identical(memo.payloads, payloads) &&
      memo.key == key &&
      identical(memo.resolver, resolver)) {
    return AsyncValue.data(memo.ships);
  }
  // One bad file used to take the whole page down: the exception escaped
  // this provider, Riverpod cached it, and the ships list stayed empty with
  // nothing in the log to say why. Log what broke and keep showing the last
  // list that built.
  final List<Ship> ships;
  try {
    ships = _buildShips(payloads, orderedSrcs, resolver);
  } catch (e, st) {
    Fimber.e('Building the ships list failed.', ex: e, stacktrace: st);
    return AsyncValue.data(memo?.ships ?? const <Ship>[]);
  }
  _lastMergedShips[onlyEnabledMods] = (
    payloads: payloads,
    key: key,
    resolver: resolver,
    ships: ships,
  );
  return AsyncValue.data(ships);
});

/// Every installed mod's ships by id, for looking up a skin's base hull.
final _shipsByIdProvider = Provider<Map<String, Ship>>((ref) {
  final ships = ref.watch(shipListNotifierProvider(false)).value ?? const [];
  return {for (final ship in ships) ship.id: ship};
});

/// Whether a mod other than the ones the ship comes from changes it, or
/// changes the hull a skin is built on. See [isShipChangedByOtherMods].
final shipChangedByOtherModsProvider = Provider.autoDispose
    .family<bool, String>((ref, shipId) {
      final byId = ref.watch(_shipsByIdProvider);
      final ship = byId[shipId];
      return ship != null && isShipChangedByOtherMods(ship, byId);
    });

/// The ship with the given id built from only the game core and the mods it
/// comes from, leaving out every other mod's changes. See
/// [buildOriginalShip]. Null until the ships list has loaded.
final originalShipProvider = Provider.autoDispose.family<Ship?, String>((
  ref,
  shipId,
) {
  final payloads = ref.watch(shipSourcesProvider).value;
  final byId = ref.watch(_shipsByIdProvider);
  final ship = byId[shipId];
  if (payloads == null || ship == null) return null;

  final graphics = {
    for (final payload in ref.watch(graphicsIndexProvider).value ?? const [])
      payload.sourceKey: payload,
  };
  return buildOriginalShip(
    ship: ship,
    shipsById: byId,
    payloads: payloads,
    allSources: ref.watch(orderedSourcesProvider(false)),
    resolverFor: (sources) => GameFileResolver([
      for (final source in sources)
        if (graphics[source.key] case final payload?) payload.asSource,
    ]),
  );
});

/// [ship] followed by the hulls it is built on: a skin, its base hull, and
/// so on down to a hull that isn't a skin. Stops early at a base hull that
/// isn't in [shipsById].
List<Ship> _shipAndBaseHulls(Ship ship, Map<String, Ship> shipsById) {
  final chain = [ship];
  var current = ship;
  while (current.isSkin) {
    final base = shipsById[current.baseHullId];
    if (base == null || chain.contains(base)) break;
    chain.add(base);
    current = base;
  }
  return chain;
}

/// The name of the source [ship] comes from: "Vanilla" or a mod's name.
///
/// - A skin: the source it belongs to (see [DeepMergeResult.owningSource]).
/// - A hull vanilla has a row for: vanilla, even when a mod's row replaces
///   vanilla's.
/// - Any other hull: the first mod in load order with a `.ship` file for it,
///   since a mod that only replaces the row didn't add the ship. With no
///   `.ship` file from a mod, the mod whose row is used.
String _homeSourceName(Ship ship) {
  final sources = ship.modSources;
  if (sources == null) {
    return ship.modVariant?.modInfo.nameOrId ?? kVanillaSourceName;
  }
  // A skin's "stats" line names who it belongs to.
  if (!sources.hasStatsRow) return sources.statsWinner;
  if (sources.statsWinner == kVanillaSourceName ||
      sources.statsIgnored.contains(kVanillaSourceName)) {
    return kVanillaSourceName;
  }
  // The file sources list the winner first, then the other mods in the order
  // they were applied. The winner was applied last, so the first mod applied
  // is the first of the others, or the winner when there are none.
  final modFiles = sources.fileSources.where((f) => !f.isVanilla).toList();
  final firstModFile = modFiles.length > 1 ? modFiles[1] : modFiles.firstOrNull;
  return firstModFile?.sourceName ?? sources.statsWinner;
}

/// The names of the sources [chain] comes from, and always vanilla.
Set<String> _homeSourceNames(List<Ship> chain) => {
  kVanillaSourceName,
  for (final hull in chain) _homeSourceName(hull),
};

/// Whether a mod other than the ones [ship] comes from changes it, or changes
/// the hull a skin is built on. A mod whose row is replaced by another
/// source's row changes nothing, so it doesn't count.
bool isShipChangedByOtherMods(Ship ship, Map<String, Ship> shipsById) {
  final chain = _shipAndBaseHulls(ship, shipsById);
  final homeNames = _homeSourceNames(chain);
  for (final hull in chain) {
    final sources = hull.modSources;
    if (sources == null) continue;
    if (!homeNames.contains(sources.statsWinner)) return true;
    if (sources.fileSources.any((f) => !homeNames.contains(f.sourceName))) {
      return true;
    }
  }
  return false;
}

/// [ship] built again from only the game core and the mods it comes from,
/// leaving out every other mod's changes. For a skin, the mods its base hulls
/// come from are kept too, or there would be no hull to build it on.
///
/// [allSources] is every source in load order; the ones kept are picked out
/// of it by name. [resolverFor] finds images in only the sources it is given,
/// so another mod's replacement art is left out as well.
Ship? buildOriginalShip({
  required Ship ship,
  required Map<String, Ship> shipsById,
  required List<ShipsCachePayload> payloads,
  required List<MergeSource> allSources,
  required GameFileResolver Function(List<MergeSource> sources) resolverFor,
}) {
  final homeNames = _homeSourceNames(_shipAndBaseHulls(ship, shipsById));
  final sources = allSources.where((s) => homeNames.contains(s.name)).toList();
  return _buildShips(
    payloads,
    sources,
    resolverFor(sources),
  ).where((built) => built.id == ship.id).firstOrNull;
}

/// `.ship`/`.skin` field names mapped to friendly area names for the
/// mod-attribution tooltip. Empty value = known but hidden.
const _shipAreaNames = <String, String>{
  'spriteName': 'sprite',
  'style': 'style',
  'hullName': 'name',
  'hullSize': 'hull size',
  'weaponSlots': 'weapon slots',
  'engineSlots': 'engines',
  'builtInMods': 'built-in hullmods',
  'builtInWeapons': 'built-in weapons',
  'builtInWings': 'built-in wings',
  'bounds': 'outline',
  'shieldCenter': 'shield',
  'shieldRadius': 'shield',
  'center': 'center point',
  'collisionRadius': 'collision size',
  'width': 'size',
  'height': 'size',
  'viewOffset': 'view offset',
  'moduleAnchor': 'module anchor',
  'hullId': '',
  '_dataFile': '',
};

/// Packs one source's scanned raw data into the msgpack blob a
/// [ShipsCachePayload] carries in memory (and in its cache file).
Uint8List encodeShipsRawData(ShipsRawData raw) {
  return msgpack.serialize(<String, dynamic>{
    'rows': raw.rows,
    'shipFiles': raw.shipFiles,
    'skinFiles': raw.skinFiles,
  });
}

/// Decodes [ShipsCachePayload.rawDataBytes]. Called once per source per
/// merge; don't keep the result.
ShipsRawData decodeShipsRawData(Uint8List bytes) {
  final raw =
      CachedStreamListNotifier.normalizeForMapper(msgpack.deserialize(bytes))
          as Map<String, dynamic>;

  Map<String, Map<String, dynamic>> filesFrom(String key) => {
    for (final e in (raw[key] as Map).entries)
      e.key.toString(): (e.value as Map).cast<String, dynamic>(),
  };

  return ShipsRawData(
    rows: (raw['rows'] as List).cast<Map<String, dynamic>>(),
    shipFiles: filesFrom('shipFiles'),
    skinFiles: filesFrom('skinFiles'),
  );
}

List<Ship> _buildShips(
  List<ShipsCachePayload> payloads,
  List<MergeSource> sources,
  GameFileResolver resolver,
) {
  if (payloads.isEmpty) return const [];
  final bySourceKey = {
    for (final payload in payloads) payload.sourceKey: payload,
  };

  // The heavy raw data stays msgpack-encoded on the payloads. Decode it for
  // this merge only; it all becomes garbage when this function returns.
  // A source whose blob won't decode is left out rather than taking the whole
  // ships list with it; its mod is read again on the next scan.
  final rawBySourceKey = <String, ShipsRawData>{};
  for (final payload in payloads) {
    try {
      rawBySourceKey[payload.sourceKey] = decodeShipsRawData(
        payload.rawDataBytes,
      );
    } catch (e, st) {
      Fimber.w(
        'Skipping ships from ${payload.sourceKey}: raw data would not decode.',
        ex: e,
        stacktrace: st,
      );
    }
  }

  final specs = mergeShips(
    rows: [
      for (final source in sources)
        if (rawBySourceKey[source.key] case final raw?)
          (source: source, items: raw.rows),
    ],
    sideFiles: [
      for (final source in sources)
        if (rawBySourceKey[source.key] case final raw?)
          (source: source, filesByPath: raw.shipFiles),
    ],
  );

  final ships = <Ship>[];
  final failures = LogCollapser();
  for (final spec in specs) {
    final ship = _buildHull(
      spec,
      bySourceKey[spec.rowSource.key]?.csvFilePath?.toFile(),
      failures,
      resolver,
      csvFiles: collectModDataFiles(
        spec.rowContributors,
        (source) => bySourceKey[source.key]?.csvFilePath,
      ),
      dataFiles: collectModDataFiles(
        sideFileSourcesInDisplayOrder(spec.sideFileContributors),
        (source) =>
            rawBySourceKey[source.key]?.shipFiles[spec
                    .sideFilePath]?['_dataFile']
                as String?,
      ),
    );
    if (ship != null) ships.add(ship);
  }

  ships.addAll(
    _resolveSkins(
      mergeShipSkins([
        for (final source in sources)
          if (rawBySourceKey[source.key] case final raw?)
            (source: source, filesByPath: raw.skinFiles),
      ]),
      ships,
      (path, source) =>
          rawBySourceKey[source.key]?.skinFiles[path]?['_dataFile'] as String?,
      failures,
      resolver,
    ),
  );

  failures.flush('Building ships', noun: 'failure');
  return ships;
}

/// Turns one merged CSV row plus its merged `.ship` file into a [Ship].
///
/// A row with no `.ship` file is kept with no hull geometry (the game drops
/// such rows; TriOS keeps them so the problem is visible).
Ship? _buildHull(
  MergedSpec spec,
  File? csvFile,
  LogCollapser failures,
  GameFileResolver resolver, {
  required List<ModDataFile> csvFiles,
  required List<ModDataFile> dataFiles,
}) {
  final data = <String, dynamic>{...spec.row};
  File? dataFile;

  try {
    final side = spec.sideFile;
    if (side != null) {
      final fields = <String, dynamic>{...side};
      dataFile = (fields.remove('_dataFile') as String?)?.toFile();

      final rawSlots = fields.remove('weaponSlots');
      if (rawSlots is List) {
        data['weaponSlots'] = rawSlots
            .map(
              (e) => ShipWeaponSlotMapper.fromMap(Map<String, dynamic>.from(e)),
            )
            .toList();
      }
      data.addAll(fields);
    }

    // The winning .ship file says which image to use; any mod, or the game
    // core, can be the one that actually has it.
    data['spriteFile'] = resolver.resolve(data['spriteName'] as String?);

    return ShipMapper.fromMap({
        for (final e in data.entries) e.key.toLowerCase(): e.value,
      })
      ..modVariant = spec.rowSource.variant
      ..spriteModVariant = spec.sideFileSource?.variant
      ..modSources = buildItemModSources(
        rowContributors: spec.rowContributors,
        sideFileContributors: spec.sideFileContributors,
        sideFileChangedKeys: spec.sideFileChangedKeys,
        areaNames: _shipAreaNames,
      )
      ..csvFile = csvFile
      ..dataFile = dataFile
      ..csvFiles = csvFiles
      ..dataFiles = dataFiles;
  } catch (e) {
    failures.add('[${spec.rowSource.name}] "${spec.id}": $e');
    return null;
  }
}

/// Resolves every merged `.skin` file against its base hull.
///
/// Skins can layer on other skins, so this loops until a pass resolves nothing
/// new.
///
/// [skinPathOf] hands back one source's own copy of the `.skin` file at a
/// path, so the viewer can offer every mod's copy and not only the winner.
List<Ship> _resolveSkins(
  Map<String, DeepMergeResult> mergedSkins,
  List<Ship> baseShips,
  String? Function(String path, MergeSource source) skinPathOf,
  LogCollapser failures,
  GameFileResolver resolver,
) {
  final available = {for (final ship in baseShips) ship.id: ship};
  final resolved = <Ship>[];
  var pending = mergedSkins.entries.toList();

  while (pending.isNotEmpty) {
    final stillPending = <MapEntry<String, DeepMergeResult>>[];

    for (final entry in pending) {
      final fields = <String, dynamic>{...entry.value.merged};
      final dataFile = fields.remove('_dataFile') as String?;

      final ShipSkin skin;
      try {
        skin = ShipSkinMapper.fromMap(fields);
      } catch (e) {
        failures.add('skin "${entry.key}": $e');
        continue;
      }

      final baseHull = available[skin.baseHullId];
      if (baseHull == null) {
        stillPending.add(entry);
        continue;
      }

      // A mod that only changes some values of another source's skin doesn't
      // take the skin over, the same as a mod that only edits a .ship file.
      final owner = entry.value.owningSource;
      final Ship ship;
      try {
        ship =
            _resolveSkin(
                skin,
                baseHull,
                resolver.resolve(skin.spriteName),
                entry.value.winningSource?.variant,
              )
              // Null is the game core, which owns the skin even when a mod
              // has replaced the base hull's row.
              ..modVariant = owner?.variant
              ..modSources = buildItemModSources(
                // A skin has no row of its own; this names who it belongs to.
                rowContributors: [?owner],
                sideFileContributors: entry.value.contributors,
                sideFileChangedKeys: entry.value.topLevelKeysBySource(),
                areaNames: _shipAreaNames,
                hasStatsRow: false,
              )
              ..csvFile = baseHull.csvFile
              ..dataFile = dataFile?.toFile()
              // A skin has no row of its own, so its stats come from the base
              // hull's — and so does the spreadsheet to open.
              ..csvFiles = baseHull.csvFiles
              ..dataFiles = collectModDataFiles(
                sideFileSourcesInDisplayOrder(entry.value.contributors),
                (source) => skinPathOf(entry.key, source),
              );
      } catch (e) {
        failures.add('skin "${entry.key}": $e');
        continue;
      }
      resolved.add(ship);
      // A resolved skin can itself be another skin's base hull.
      available[ship.id] = ship;
    }

    // Nothing moved this pass, so the rest have base hulls that don't exist.
    if (stillPending.length == pending.length) {
      for (final entry in stillPending) {
        failures.add(
          'skin "${entry.key}": base hull '
          '"${entry.value.merged['baseHullId']}" not found in any mod.',
        );
      }
      break;
    }
    pending = stillPending;
  }

  return resolved;
}

/// Fields that only carry objects around inside TriOS. dart_mappable puts
/// every public field in `toMap`, so these are dropped by name to keep them
/// out of the export as empty columns.
const _columnsNotForExport = {'datafiles', 'csvfiles'};

/// Renders the current ship list as CSV, for the export button.
String shipsAsCsv(List<Ship> ships) {
  if (ships.isEmpty) return '';
  final fields = ships.first
      .toMap()
      .keys
      .where((key) => !_columnsNotForExport.contains(key))
      .toList();
  final rows = <List<dynamic>>[fields];
  for (final ship in ships) {
    final map = ship.toMap();
    rows.add([for (final field in fields) map[field]]);
  }
  return const ListToCsvConverter(convertNullTo: "").convert(rows);
}

/// Scans every source for `ship_data.csv` rows, `.ship` files and `.skin`
/// files and keeps them raw, one payload per source.
/// [shipListNotifierProvider] merges them.
class ShipListNotifier
    extends CachedStreamListNotifier<ShipsCachePayload, ShipsCachePayload> {
  @override
  String get domain => 'ships';

  /// 3: sprite paths are stored as the data file writes them, not joined to
  /// the mod folder.
  /// 4: `modules` written as one object (not a list) is now read, so old
  /// caches are missing those modules.
  /// 5: rows, `.ship` and `.skin` files are nested as one msgpack blob
  /// (`rawData`) so they can stay encoded in memory between merges.
  @override
  int get schemaVersion => 5;

  @override
  late final CachedVariantStore store = CachedVariantStore(
    domain,
    Constants.viewerCacheDirPath,
  );

  /// Longer interval because the downstream merge and model rebuild is
  /// expensive.
  @override
  Duration get progressiveYieldInterval => const Duration(seconds: 3);

  /// One payload per source, so nothing is thrown away during the scan. The
  /// merging happens afterwards, in [shipListNotifierProvider].
  @override
  String itemId(ShipsCachePayload item) => item.sourceKey;

  @override
  List<ShipsCachePayload> itemsFromPayload(ShipsCachePayload payload) => [
    payload,
  ];

  /// `.variant` files are parsed in a distinct pass from `.ship`/`.skin`
  /// files; their errors get their own log group so they're easier to spot.
  final List<String> _pendingVariantErrors = [];

  @override
  Directory? get gameCorePath {
    final path = ref.watch(AppState.gameCoreFolder).value?.path;
    return (path == null || path.isEmpty) ? null : Directory(path);
  }

  @override
  String? get currentGameVersion => ref.watch(AppState.starsectorVersion).value;

  @override
  void onBuildStart() {
    ref.read(isLoadingShipsList.notifier).state = true;
    ref.listen(AppState.smolIds, (previous, next) {
      ref.read(isShipsListDirty.notifier).state = true;
    });
    _pendingVariantErrors.clear();
  }

  @override
  void onBuildComplete({required bool fullScanCompleted}) {
    ref.read(isLoadingShipsList.notifier).state = false;
    if (fullScanCompleted) {
      ref.read(isShipsListDirty.notifier).state = false;
    }
    super.onBuildComplete(fullScanCompleted: fullScanCompleted);
    if (_pendingVariantErrors.isNotEmpty) {
      Fimber.w(
        '[ships] .variant parsing errors:\n${_pendingVariantErrors.join('\n')}',
      );
    }
  }

  @override
  void onCacheLoadComplete(Map<String, ShipsCachePayload> cachedPayloads) {
    _publishModuleData(cachedPayloads);
  }

  @override
  void onFullScanComplete(Map<String, ShipsCachePayload> allPayloads) {
    _publishModuleData(allPayloads);
  }

  void _publishModuleData(Map<String, ShipsCachePayload> payloads) {
    final allModuleVariants = <String, ShipVariant>{};
    final allHullIdMap = <String, String>{};
    for (final payload in payloads.values) {
      allModuleVariants.addAll(payload.moduleVariants);
      allHullIdMap.addAll(payload.hullIdMap);
    }
    ref.read(moduleVariantsProvider.notifier).state = allModuleVariants;
    ref.read(variantHullIdMapProvider.notifier).state = allHullIdMap;
  }

  @override
  Future<ShipsCachePayload?> parseVanilla(
    Directory gameCore,
    List<ShipsCachePayload> allItemsSoFar,
    ParseRecorder recorder,
  ) async {
    return _parseOneFolder(gameCore, null, recorder);
  }

  @override
  Future<ShipsCachePayload?> parseVariant(
    ModVariant variant,
    List<ShipsCachePayload> allItemsSoFar,
    ParseRecorder recorder,
  ) async {
    return _parseOneFolder(variant.modFolder, variant, recorder);
  }

  Future<ShipsCachePayload?> _parseOneFolder(
    Directory folder,
    ModVariant? modVariant,
    ParseRecorder recorder,
  ) async {
    try {
      final scan = await _scanShipsFolder(folder, modVariant, recorder);
      scan.errors.forEach(addError);
      scan.infos.forEach(addInfo);

      final variantErrors = <String>[];
      final variantResult = await _parseVariants(
        folder,
        modVariant,
        variantErrors,
        recorder,
      );
      _pendingVariantErrors.addAll(variantErrors);

      if (scan.rows.isEmpty &&
          scan.shipFiles.isEmpty &&
          scan.skinFiles.isEmpty &&
          variantResult.moduleVariants.isEmpty &&
          variantResult.hullIdMap.isEmpty) {
        return null;
      }

      return ShipsCachePayload(
        sourceKey: modVariant?.smolId ?? kVanillaSourceKey,
        csvFilePath: scan.csvFilePath,
        moduleVariants: variantResult.moduleVariants,
        hullIdMap: variantResult.hullIdMap,
        rawDataBytes: encodeShipsRawData(
          ShipsRawData(
            rows: scan.rows,
            shipFiles: scan.shipFiles,
            skinFiles: scan.skinFiles,
          ),
        ),
      );
    } catch (e, st) {
      Fimber.w(
        'Ship parse failed for ${modVariant?.modInfo.nameOrId ?? kVanillaSourceName}: $e',
        ex: e,
        stacktrace: st,
      );
      return null;
    }
  }

  @override
  Uint8List encodePayload(ShipsCachePayload payload) {
    return msgpack.serialize(<String, dynamic>{
      'sourceKey': payload.sourceKey,
      'csvFilePath': payload.csvFilePath,
      'moduleVariants': payload.moduleVariants.map(
        (k, v) => MapEntry(k, v.toMap()),
      ),
      'hullIdMap': payload.hullIdMap,
      'rawData': payload.rawDataBytes,
    });
  }

  @override
  ShipsCachePayload decodePayload(Uint8List bytes) {
    // No normalizeForMapper over the whole envelope: a Uint8List is a List,
    // so it would expand the raw-data blob into a per-byte list of ints.
    final raw = msgpack.deserialize(bytes) as Map;

    final moduleVariants = <String, ShipVariant>{};
    (raw['moduleVariants'] as Map).forEach((k, v) {
      moduleVariants[k.toString()] = ShipVariantMapper.fromMap(
        CachedStreamListNotifier.normalizeForMapper(v) as Map<String, dynamic>,
      );
    });

    final hullIdMap = <String, String>{
      for (final e in (raw['hullIdMap'] as Map).entries)
        e.key.toString(): e.value.toString(),
    };

    final rawDataBytes = raw['rawData'] as Uint8List;
    if (!CachedStreamListNotifier.startsWithMsgpackMap(rawDataBytes)) {
      throw const FormatException('rawData is not a msgpack map');
    }

    return ShipsCachePayload(
      sourceKey: raw['sourceKey'] as String,
      csvFilePath: raw['csvFilePath'] as String?,
      moduleVariants: moduleVariants,
      hullIdMap: hullIdMap,
      rawDataBytes: rawDataBytes,
    );
  }

  /// Parse `.variant` files from `data/variants/`.
  ///
  /// Returns [_VariantParseResult] containing:
  /// - module variants (those with a `modules` field), keyed by variant ID
  /// - a lightweight map of ALL variant IDs → hull IDs (for resolving
  ///   module variant → hull lookups)
  Future<_VariantParseResult> _parseVariants(
    Directory folder,
    ModVariant? modVariant,
    List<String> errors,
    ParseRecorder recorder,
  ) async {
    final variantsDir = Directory(p.join(folder.path, 'data/variants'));
    final moduleVariants = <String, ShipVariant>{};
    final hullIdMap = <String, String>{};
    final modName = modVariant?.modInfo.nameOrId ?? kVanillaSourceName;

    if (!await variantsDir.exists()) {
      recorder.directory(variantsDir, const [], recursive: true);
      return _VariantParseResult(moduleVariants, hullIdMap);
    }

    final allEntries = await variantsDir.list(recursive: true).toList();
    recorder.directory(variantsDir, allEntries, recursive: true);
    final variantFiles = allEntries
        .whereType<File>()
        .where((f) => f.path.endsWith('.variant'))
        .toList();

    for (final file in variantFiles) {
      try {
        recorder.file(file);
        final raw = await file.readAsString(encoding: utf8);
        final map = await raw.parseJsonToMapAsync();

        final variantId = map['variantId'] as String?;
        final hullId = map['hullId'] as String?;
        if (variantId == null || hullId == null) continue;

        // Always record the variantId → hullId mapping.
        hullIdMap[variantId] = hullId;

        // Only create full ShipVariant objects for variants with modules.
        // The game accepts two formats for `modules`, so we do too:
        //   a list of single-entry objects (what vanilla writes)
        //     [{"WS0017": "module_variant_id"}, {"WS0018": "other_variant"}]
        //   or one object of slot id → variant id (some mods write this)
        //     {"WS0017": "module_variant_id", "WS0018": "other_variant"}
        // Flatten either into a single Map<String, String> for the model.
        final modulesRaw = map['modules'];
        final flatModules = <String, String>{};
        if (modulesRaw is Map) {
          for (final kv in modulesRaw.entries) {
            flatModules[kv.key.toString()] = kv.value.toString();
          }
        } else if (modulesRaw is List) {
          for (final entry in modulesRaw) {
            if (entry is Map) {
              for (final kv in entry.entries) {
                flatModules[kv.key.toString()] = kv.value.toString();
              }
            }
          }
        }
        if (flatModules.isEmpty) continue;

        map['modules'] = flatModules;

        final variant = ShipVariantMapper.fromMap(map);
        moduleVariants[variant.variantId] = variant;
      } catch (e) {
        errors.add('[$modName] Failed to parse .variant file ${file.path}: $e');
      }
    }

    return _VariantParseResult(moduleVariants, hullIdMap);
  }
}

/// One source's raw ships data, plus the diagnostics from reading it.
class _ShipScanResult {
  final List<Map<String, dynamic>> rows;
  final Map<String, Map<String, dynamic>> shipFiles;
  final Map<String, Map<String, dynamic>> skinFiles;
  final String? csvFilePath;
  final List<String> errors;
  final List<String> infos;

  const _ShipScanResult({
    required this.rows,
    required this.shipFiles,
    required this.skinFiles,
    required this.csvFilePath,
    required this.errors,
    required this.infos,
  });
}

/// Reads one folder's `ship_data.csv` rows, `.ship` files and `.skin` files.
/// Merging and pairing happen after the full scan completes.
Future<_ShipScanResult> _scanShipsFolder(
  Directory folder,
  ModVariant? modVariant,
  ParseRecorder recorder,
) async {
  final errors = <String>[];
  final infos = <String>[];
  final modName = modVariant?.modInfo.nameOrId ?? kVanillaSourceName;

  final shipFiles = <String, Map<String, dynamic>>{};
  final hullsDir = Directory(p.join(folder.path, 'data/hulls'));
  if (!await hullsDir.exists()) {
    recorder.directory(hullsDir, const []);
  } else {
    final hullEntries = hullsDir.listSync();
    recorder.directory(hullsDir, hullEntries);
    for (final shipFile in hullEntries.whereType<File>().where(
      (f) => f.path.endsWith('.ship'),
    )) {
      try {
        recorder.file(shipFile);
        final raw = await shipFile.readAsString(encoding: utf8);
        final map = await raw.parseJsonToMapAsync();
        if (map['hullId'] == null) {
          errors.add('[$modName] .ship file ${shipFile.path} missing "hullId"');
          continue;
        }
        // `spriteName` is kept as written. Which mod actually has the image is
        // decided after the full scan.
        // Underscored so it can't collide with a real field name from the
        // file; stripped again before the Ship is built.
        map['_dataFile'] = shipFile.path;
        map.removeWhere((_, value) => value == null);
        shipFiles[p.basename(shipFile.path)] = map;
      } catch (e) {
        errors.add(
          '[$modName] Failed to parse .ship file ${shipFile.path}: $e',
        );
      }
    }
  }

  final skinFiles = <String, Map<String, dynamic>>{};
  final skinsDir = Directory(p.join(folder.path, 'data/hulls/skins'));
  if (!await skinsDir.exists()) {
    recorder.directory(skinsDir, const [], recursive: true);
  } else {
    final skinEntries = skinsDir.listSync(recursive: true);
    recorder.directory(skinsDir, skinEntries, recursive: true);
    for (final skinFile in skinEntries.whereType<File>().where(
      (f) => f.path.endsWith('.skin'),
    )) {
      try {
        recorder.file(skinFile);
        final raw = await skinFile.readAsString(encoding: utf8);
        final map = await raw.parseJsonToMapAsync();
        map['_dataFile'] = skinFile.path;
        map.removeWhere((_, value) => value == null);
        skinFiles[p
                .relative(skinFile.path, from: skinsDir.path)
                .replaceAll('\\', '/')] =
            map;
      } catch (e) {
        errors.add(
          '[$modName] Failed to parse .skin file ${skinFile.path}: $e',
        );
      }
    }
  }

  final rows = <Map<String, dynamic>>[];
  final shipsCsvFile = p
      .join(folder.path, 'data/hulls/ship_data.csv')
      .toFile()
      .normalize
      .toFile();
  final hasCsv = await shipsCsvFile.exists();

  if (!hasCsv) {
    infos.add('[$modName] Ship CSV file not found at $shipsCsvFile');
  } else {
    recorder.file(shipsCsvFile);
    String content;
    try {
      content = await shipsCsvFile.readAsStringUtf8OrLatin1();
    } catch (e) {
      errors.add('[$modName] Failed to read ship_data.csv: $e');
      content = '';
    }

    if (content.isNotEmpty) {
      // Strip `#` comments (quote-aware, multi-line safe).
      final stripped = content.stripCsvCommentsAndTrackLines();

      List<List<dynamic>> csvRows;
      try {
        csvRows = const CsvToListConverter(
          eol: '\n',
          shouldParseNumbers: false,
        ).convert(stripped.cleanContent);
      } catch (e) {
        errors.add('[$modName] Failed to parse CSV: $e');
        csvRows = const [];
      }

      if (csvRows.isEmpty) {
        errors.add('[$modName] Empty ship_data.csv');
      } else {
        final headers = csvRows.first
            .map((e) => e.toString().trim().toLowerCase())
            .toList();
        for (var i = 1; i < csvRows.length; i++) {
          final data = <String, dynamic>{};
          for (var j = 0; j < headers.length; j++) {
            dynamic value = csvRows[i].length > j ? csvRows[i][j] : null;

            if (value == null || (value is String && value.trim().isEmpty)) {
              data[headers[j]] = null;
              continue;
            }

            if (value.toString().toUpperCase() == 'TRUE') {
              value = true;
            } else if (value.toString().toUpperCase() == 'FALSE') {
              value = false;
            } else {
              value = num.tryParse(value.toString()) ?? value.toString();
            }

            data[headers[j]] = value;
          }
          rows.add(data);
        }
      }
    }
  }

  return _ShipScanResult(
    rows: rows,
    shipFiles: shipFiles,
    skinFiles: skinFiles,
    csvFilePath: hasCsv ? shipsCsvFile.path : null,
    errors: errors,
    infos: infos,
  );
}

/// Resolve a [ShipSkin] against its [baseHull] to produce a complete [Ship].
///
/// The caller sets [Ship.modVariant].
Ship _resolveSkin(
  ShipSkin skin,
  Ship baseHull,
  String? spriteFile,
  ModVariant? spriteModVariant,
) {
  // Built-in mods: remove then add. A hullmod is on the hull or it isn't, so a
  // skin repeating one the base hull already has shouldn't list it twice.
  final builtInMods = List<String>.from(baseHull.builtInMods ?? []);
  if (skin.removeBuiltInMods != null) {
    builtInMods.removeWhere(skin.removeBuiltInMods!.contains);
  }
  if (skin.builtInMods != null) {
    builtInMods.addAll(
      skin.builtInMods!.where((m) => !builtInMods.contains(m)),
    );
  }

  // Built-in weapons: remove then add
  final builtInWeapons = Map<String, String>.from(
    baseHull.builtInWeapons ?? {},
  );
  if (skin.removeBuiltInWeapons != null) {
    builtInWeapons.removeWhere(
      (k, _) => skin.removeBuiltInWeapons!.contains(k),
    );
  }
  if (skin.builtInWeapons != null) {
    builtInWeapons.addAll(skin.builtInWeapons!);
  }

  // Weapon slots: remove by ID
  var weaponSlots = baseHull.weaponSlots;
  if (skin.removeWeaponSlots != null &&
      skin.removeWeaponSlots!.isNotEmpty &&
      weaponSlots != null) {
    weaponSlots = weaponSlots
        .where((s) => !skin.removeWeaponSlots!.contains(s.id))
        .toList();
  }

  // Weapon slots: apply per-slot field overrides
  if (skin.weaponSlotChanges != null &&
      skin.weaponSlotChanges!.isNotEmpty &&
      weaponSlots != null) {
    weaponSlots = weaponSlots.map((slot) {
      final changes = skin.weaponSlotChanges![slot.id];
      if (changes == null || changes is! Map<String, dynamic>) return slot;
      return ShipWeaponSlot(
        id: slot.id,
        angle: doubleFromGameJson(changes['angle']) ?? slot.angle,
        arc: doubleFromGameJson(changes['arc']) ?? slot.arc,
        mount: changes['mount'] as String? ?? slot.mount,
        size: changes['size'] as String? ?? slot.size,
        type: changes['type'] as String? ?? slot.type,
        locations: slot.locations,
        position: slot.position,
        renderOrderMod: slot.renderOrderMod,
      );
    }).toList();
  }

  // Hints: remove then add
  final hints = List<String>.from(baseHull.hints ?? []);
  if (skin.removeHints != null) {
    hints.removeWhere(skin.removeHints!.contains);
  }
  if (skin.addHints != null) {
    hints.addAll(skin.addHints!.where((h) => !hints.contains(h)));
  }

  // Tags: override if skin specifies, otherwise inherit
  final tags = skin.tags ?? baseHull.tags;

  // Base value: apply multiplier if specified
  double? baseValue = skin.baseValue?.toDouble() ?? baseHull.baseValue;
  if (skin.baseValueMult != null && baseValue != null) {
    baseValue = baseValue * skin.baseValueMult!;
  }

  // Crew salary: the game calculates it again only when the skin changes
  // supplies/month or the salary mult. Otherwise the base hull's salary
  // stays, including one the base hull's row sets.
  final skinChangesSalaryInputs =
      skin.suppliesPerMonth != null || skin.salMult != null;
  final salaryFromData =
      skin.salary ??
      (skinChangesSalaryInputs ? null : baseHull.salaryFromData);

  // Engine slots: remove by index, then apply per-slot overrides
  var engineSlots = baseHull.engineSlots != null
      ? List<dynamic>.from(baseHull.engineSlots!)
      : null;
  if (skin.removeEngineSlots != null &&
      skin.removeEngineSlots!.isNotEmpty &&
      engineSlots != null) {
    final toRemove = skin.removeEngineSlots!
        .where((i) => i >= 0 && i < engineSlots.length)
        .map((i) => engineSlots[i])
        .toList();
    engineSlots.removeWhere(toRemove.contains);
  }
  if (skin.engineSlotChanges != null &&
      skin.engineSlotChanges!.isNotEmpty &&
      engineSlots != null) {
    for (final entry in skin.engineSlotChanges!.entries) {
      final index = int.tryParse(entry.key);
      if (index == null || index < 0 || index >= engineSlots.length) continue;
      final changes = entry.value;
      if (changes is! Map<String, dynamic>) continue;
      final original = engineSlots[index];
      if (original is Map<String, dynamic>) {
        engineSlots[index] = {...original, ...changes};
      }
    }
  }

  return Ship(
      id: skin.skinHullId,
      isSkin: true,
      baseHullId: skin.baseHullId,
      name: skin.hullName ?? baseHull.name,
      designation: skin.hullDesignation ?? baseHull.designation,
      techManufacturer:
          skin.manufacturer ?? skin.tech ?? baseHull.techManufacturer,
      systemId: skin.systemId ?? baseHull.systemId,
      fleetPts: _resolveFleetPts(
        baseHull.fleetPts,
        skin.fleetPoints,
        skin.fpMod,
      ),
      hitpoints: baseHull.hitpoints,
      armorRating: baseHull.armorRating,
      maxFlux: baseHull.maxFlux,
      fluxDissipation: baseHull.fluxDissipation,
      ordnancePoints:
          skin.ordnancePoints?.toDouble() ?? baseHull.ordnancePoints,
      fighterBays: skin.fighterBays?.toDouble() ?? baseHull.fighterBays,
      maxSpeed: baseHull.maxSpeed,
      acceleration: baseHull.acceleration,
      deceleration: baseHull.deceleration,
      maxTurnRate: baseHull.maxTurnRate,
      turnAcceleration: baseHull.turnAcceleration,
      mass: baseHull.mass,
      shieldType: baseHull.shieldType,
      defenseId: baseHull.defenseId,
      shieldArc: baseHull.shieldArc,
      shieldUpkeep: baseHull.shieldUpkeep,
      shieldEfficiency: baseHull.shieldEfficiency,
      phaseCost: baseHull.phaseCost,
      phaseUpkeep: baseHull.phaseUpkeep,
      minCrew: baseHull.minCrew,
      maxCrew: baseHull.maxCrew,
      cargo: baseHull.cargo,
      fuel: baseHull.fuel,
      fuelPerLY: baseHull.fuelPerLY,
      range: baseHull.range,
      maxBurn: baseHull.maxBurn,
      baseValue: baseValue,
      crPercentPerDay: baseHull.crPercentPerDay,
      crToDeploy: baseHull.crToDeploy,
      peakCrSec: baseHull.peakCrSec,
      crLossPerSec: baseHull.crLossPerSec,
      suppliesRec: skin.suppliesToRecover?.toDouble() ?? baseHull.suppliesRec,
      suppliesMo: skin.suppliesPerMonth ?? baseHull.suppliesMo,
      salaryFromData: salaryFromData,
      salMult: skin.salMult ?? baseHull.salMult,
      // A blank value is calculated again from the skin's own base value.
      partsPerDmodFromData:
          skin.partsPerDmod ?? baseHull.partsPerDmodFromData,
      hints: hints,
      tags: tags,
      rarity: baseHull.rarity,
      breakProb: baseHull.breakProb,
      minPieces: baseHull.minPieces,
      maxPieces: baseHull.maxPieces,
      travelDrive: baseHull.travelDrive,
      bounds: baseHull.bounds,
      center: baseHull.center,
      collisionRadius: baseHull.collisionRadius,
      height: baseHull.height,
      width: baseHull.width,
      hullSize: baseHull.hullSize,
      shieldCenter: baseHull.shieldCenter,
      shieldRadius: baseHull.shieldRadius,
      spriteName: skin.spriteName ?? baseHull.spriteName,
      spriteFile: spriteFile ?? baseHull.spriteFile,
      style: baseHull.style,
      viewOffset: baseHull.viewOffset,
      engineSlots: engineSlots,
      weaponSlots: weaponSlots,
      builtInWeapons: builtInWeapons,
      builtInMods: builtInMods,
      builtInWings: skin.builtInWings ?? baseHull.builtInWings,
      moduleAnchor: baseHull.moduleAnchor,
    )
    ..spriteModVariant = spriteModVariant ?? baseHull.spriteModVariant;
}

/// Resolves fleet points from skin overrides.
/// [fleetPoints] replaces the base value outright; [fpMod] is additive.
double? _resolveFleetPts(double? baseFp, num? fleetPoints, num? fpMod) {
  final fp = fleetPoints?.toDouble() ?? baseFp;
  if (fp == null) return null;
  return fpMod != null ? fp + fpMod.toDouble() : fp;
}

class _VariantParseResult {
  final Map<String, ShipVariant> moduleVariants;
  final Map<String, String> hullIdMap;

  _VariantParseResult(this.moduleVariants, this.hullIdMap);
}
