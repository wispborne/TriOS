import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:trios/models/mod_info.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/vram_estimator/models/graphics_lib_config.dart';
import 'package:trios/vram_estimator/models/graphics_lib_info.dart';

import '../../models/version.dart';

part 'vram_checker_models.mapper.dart';

/// Rounds up to the next power of two, matching the game's algorithm
/// (`byte var2 = 2; while(var2 < var1) var2 *= 2`). Minimum result is 2.
int nextPowerOfTwo(int dim) {
  if (dim <= 2) return 2;
  return (dim - 1).highestOneBit() * 2;
}

/// Exact sum of all mipmap levels in bytes (4 bytes/pixel).
int mipmapChainBytes(int width, int height) {
  int total = 0;
  int w = width;
  int h = height;
  while (true) {
    total += w * h * 4;
    if (w == 1 && h == 1) break;
    if (w > 1) w ~/= 2;
    if (h > 1) h ~/= 2;
  }
  return total;
}

/// Represents the type of an image asset.
@MappableEnum()
enum ImageType { texture, background, unused }

/// The start [paths] all have in common, cut back to a folder boundary.
///
/// Returns an empty string when they have nothing in common, which is what
/// happens with one path or none.
String _sharedStartOf(List<String> paths) {
  if (paths.length < 2) return '';

  var shared = paths.first;
  for (final path in paths.skip(1)) {
    final limit = shared.length < path.length ? shared.length : path.length;
    var same = 0;
    while (same < limit && shared.codeUnitAt(same) == path.codeUnitAt(same)) {
      same++;
    }
    if (same == 0) return '';
    shared = shared.substring(0, same);
  }

  // Stop at a folder boundary, so the leftover reads as a path rather than as
  // the tail end of a folder name.
  final lastSlash = shared.lastIndexOf(RegExp(r'[/\\]'));
  return lastSlash < 0 ? '' : shared.substring(0, lastSlash + 1);
}

/// One shared copy of each distinct attribution list.
///
/// Every image a mod's `ship_data.csv` mentions carries the same
/// `["ships: data/hulls/ship_data.csv"]`, and a big mod list has hundreds of
/// thousands of images. The text comes from a short list — one entry per parser
/// per source file — so one copy of each list does for all of them.
final Map<String, List<String>> _sharedAttributions = {};

/// The shared copy of an attribution list. Equal lists return the very same
/// object.
List<String> _shareAttribution(List<String> entries) =>
    _sharedAttributions[entries.join('\n')] ??= List<String>.unmodifiable(
      entries,
    );

/// A columnar data structure for image metadata. Instead of creating an object per image,
/// this class uses parallel lists to store fields (file paths, dimensions, etc.) which reduces
/// per-object overhead.
class ModImageTable {
  static const double vanillaBackgroundTextSizeInBytes = 12582912.0;

  /// The start every file path in this table has in common — the mod folder,
  /// and usually `graphics\` after it.
  final String _sharedStart;

  /// What is left of each file path once [_sharedStart] is taken off.
  ///
  /// A big mod list has over a hundred thousand images, and their paths are
  /// nearly all the same run of characters. Keeping the common start once
  /// rather than a hundred thousand times saves several megabytes of text.
  final List<String> _pathEnds;

  final List<int> textureHeights;
  final List<int> textureWidths;
  final List<int> bitsInAllChannelsSums;
  final List<ImageType> imageTypes;
  final List<MapType?> graphicsLibTypes;

  /// Per-row list of parser ids that referenced the file. Null entries are
  /// normal — folder-scan assets don't have attribution, and (in reference
  /// mode) the unreferenced bucket has no referrers by definition.
  final List<List<String>?> referencedBys;

  /// Per-row vanilla replacement cost in bytes. When a mod image replaces a
  /// vanilla asset at the same relative path, this holds the vanilla image's
  /// bytesUsed so the aggregation can subtract it. 0 for non-replacements.
  final List<int> vanillaReplacementCosts;

  ModImageTable._(
    this._sharedStart,
    this._pathEnds,
    this.textureHeights,
    this.textureWidths,
    this.bitsInAllChannelsSums,
    this.imageTypes,
    this.graphicsLibTypes,
    this.referencedBys,
    this.vanillaReplacementCosts,
  );

  /// Constructs a [ModImageTable] from a list of maps (typically parsed from JSON).
  factory ModImageTable.fromRows(List<Map<String, dynamic>> rows) {
    final length = rows.length;
    final filePaths = List<String>.filled(length, '', growable: false);
    final heights = List<int>.filled(length, 0, growable: false);
    final widths = List<int>.filled(length, 0, growable: false);
    final bits = List<int>.filled(length, 0, growable: false);
    final types = List<ImageType>.filled(
      length,
      ImageType.texture,
      growable: false,
    );
    final gfxTypes = List<MapType?>.filled(length, null, growable: false);
    final refBys = List<List<String>?>.filled(length, null, growable: false);
    final vanillaCosts = List<int>.filled(length, 0, growable: false);

    for (int i = 0; i < length; i++) {
      final row = rows[i];
      filePaths[i] = row['filePath'] as String;
      heights[i] = row['textureHeight'] as int;
      widths[i] = row['textureWidth'] as int;
      bits[i] = row['bitsInAllChannelsSum'] as int;

      // Convert string to ImageType enum; default to texture if unrecognized.
      final imageTypeStr = row['imageType'] as String?;
      if (imageTypeStr != null) {
        types[i] = ImageType.values.firstWhere(
          (e) => e.name == imageTypeStr,
          orElse: () => ImageType.texture,
        );
      }

      // Optional graphics library type conversion.
      final gfxTypeStr = row['graphicsLibType'] as String?;
      if (gfxTypeStr != null) {
        gfxTypes[i] = MapType.values.firstWhereOrNull(
          (m) => m.name == gfxTypeStr,
        );
      }

      // Optional per-row attribution (parser ids that referenced this file).
      final refByRaw = row['referencedBy'];
      if (refByRaw is List && refByRaw.isNotEmpty) {
        refBys[i] = _shareAttribution(refByRaw.cast<String>().toList());
      }

      vanillaCosts[i] = (row['vanillaReplacementCost'] as int?) ?? 0;
    }

    final sharedStart = _sharedStartOf(filePaths);
    return ModImageTable._(
      sharedStart,
      _endsOf(filePaths, sharedStart),
      heights,
      widths,
      bits,
      types,
      gfxTypes,
      refBys,
      vanillaCosts,
    );
  }

  /// Each of [paths] with [sharedStart] taken off the front.
  static List<String> _endsOf(List<String> paths, String sharedStart) =>
      List<String>.generate(
        paths.length,
        (i) => paths[i].substring(sharedStart.length),
        growable: false,
      );

  /// The full path of the image in row [index].
  String pathAt(int index) => '$_sharedStart${_pathEnds[index]}';

  /// Every file path in the table, put back together. Built fresh each call —
  /// in a loop, use [pathAt].
  List<String> get filePaths => [
    for (var i = 0; i < length; i++) pathAt(i),
  ];

  /// Converts the columnar data back into a list of maps for JSON serialization.
  ///
  /// Kept for tests and any other consumer that wants the row format; the
  /// serialization hook now uses [toColumnar] to avoid repeating the
  /// field-name keys for every image.
  List<Map<String, dynamic>> toRows() {
    final rows = <Map<String, dynamic>>[];
    for (int i = 0; i < length; i++) {
      rows.add({
        'filePath': pathAt(i),
        'textureHeight': textureHeights[i],
        'textureWidth': textureWidths[i],
        'bitsInAllChannelsSum': bitsInAllChannelsSums[i],
        'imageType': imageTypes[i].name,
        'graphicsLibType': graphicsLibTypes[i]?.name,
        if (referencedBys[i] != null) 'referencedBy': referencedBys[i],
        if (vanillaReplacementCosts[i] != 0)
          'vanillaReplacementCost': vanillaReplacementCosts[i],
      });
    }
    return rows;
  }

  /// Serializes this table as parallel arrays — one key per column instead
  /// of one map per row. Shrinks the cache dramatically on image-heavy
  /// mods because neither msgpack nor JSON dedupes repeated map keys.
  Map<String, dynamic> toColumnar() {
    final allRefsNull = referencedBys.every((r) => r == null);
    final allVanillaZero = vanillaReplacementCosts.every((c) => c == 0);
    return {
      'filePaths': filePaths,
      'textureHeights': textureHeights,
      'textureWidths': textureWidths,
      'bitsInAllChannelsSums': bitsInAllChannelsSums,
      'imageTypes': [for (final t in imageTypes) t.name],
      'graphicsLibTypes': [for (final t in graphicsLibTypes) t?.name],
      if (!allRefsNull) 'referencedBys': referencedBys,
      if (!allVanillaZero) 'vanillaReplacementCosts': vanillaReplacementCosts,
    };
  }

  /// Inverse of [toColumnar].
  factory ModImageTable.fromColumnar(Map<String, dynamic> data) {
    final filePathsRaw = data['filePaths'] as List;
    final length = filePathsRaw.length;

    final filePaths = List<String>.from(
      filePathsRaw.cast<String>(),
      growable: false,
    );
    final heights = List<int>.from(
      (data['textureHeights'] as List).cast<int>(),
      growable: false,
    );
    final widths = List<int>.from(
      (data['textureWidths'] as List).cast<int>(),
      growable: false,
    );
    final bits = List<int>.from(
      (data['bitsInAllChannelsSums'] as List).cast<int>(),
      growable: false,
    );

    final imageTypeNames = (data['imageTypes'] as List);
    final types = List<ImageType>.generate(length, (i) {
      final s = imageTypeNames[i] as String?;
      if (s == null) return ImageType.texture;
      return ImageType.values.firstWhere(
        (e) => e.name == s,
        orElse: () => ImageType.texture,
      );
    }, growable: false);

    final gfxTypeNames = (data['graphicsLibTypes'] as List);
    final gfxTypes = List<MapType?>.generate(length, (i) {
      final s = gfxTypeNames[i] as String?;
      if (s == null) return null;
      return MapType.values.firstWhereOrNull((m) => m.name == s);
    }, growable: false);

    // `referencedBys` is optional on disk — absent means "no attribution".
    final refBysRaw = data['referencedBys'];
    final refBys = List<List<String>?>.generate(length, (i) {
      if (refBysRaw is! List) return null;
      final raw = refBysRaw[i];
      if (raw is List && raw.isNotEmpty) {
        return _shareAttribution(raw.cast<String>().toList());
      }
      return null;
    }, growable: false);

    // Optional — old caches without this column default to 0.
    final vanillaCostsRaw = data['vanillaReplacementCosts'];
    final vanillaCosts = List<int>.generate(length, (i) {
      if (vanillaCostsRaw is! List) return 0;
      return (vanillaCostsRaw[i] as int?) ?? 0;
    }, growable: false);

    final sharedStart = _sharedStartOf(filePaths);
    return ModImageTable._(
      sharedStart,
      _endsOf(filePaths, sharedStart),
      heights,
      widths,
      bits,
      types,
      gfxTypes,
      refBys,
      vanillaCosts,
    );
  }

  List<ModImageView> toImageViews() =>
      List.generate(length, (i) => ModImageView(i, this));

  int get length => _pathEnds.length;
}

/// A lightweight view into a single row of [ModImageTable]. This class provides the
/// same functionality as the original [ModImage] but without storing per-image objects.
class ModImageView {
  final int index;
  final ModImageTable table;

  ModImageView(this.index, this.table);

  String get filePath => table.pathAt(index);

  int get textureHeight => table.textureHeights[index];

  int get textureWidth => table.textureWidths[index];

  int get bitsInAllChannelsSum => table.bitsInAllChannelsSums[index];

  ImageType get imageType => table.imageTypes[index];

  MapType? get graphicsLibType => table.graphicsLibTypes[index];

  /// Parser ids that referenced this image (reference mode, with
  /// attribution tracking). Null for folder-scan rows and unreferenced-
  /// bucket rows.
  List<String>? get referencedBy => table.referencedBys[index];

  /// Vanilla asset bytes at this image's relative path, or 0 if this image
  /// does not replace a vanilla asset.
  int get vanillaReplacementCost => table.vanillaReplacementCosts[index];

  File get file => File(filePath);

  /// Whether the GPU generates mipmaps for this texture (both POT dims <= 1024).
  bool get hasMipmaps => textureWidth <= 1024 && textureHeight <= 1024;

  /// Computes the memory usage (in bytes) of the image.
  int get bytesUsed {
    const vanillaBackgroundTextSizeInBytes = 12582912.0;
    final totalBytes = hasMipmaps
        ? mipmapChainBytes(textureWidth, textureHeight)
        : textureWidth * textureHeight * 4;
    final rawSize =
        totalBytes -
        ((imageType == ImageType.background)
            ? vanillaBackgroundTextSizeInBytes
            : 0.0);
    return rawSize.ceil().coerceAtLeast(0);
  }

  /// Determines if the image is used based on the provided graphics library configuration.
  ///
  /// `preloadAllMaps` must be true for maps to count toward VRAM. When
  /// false, GraphicsLib streams maps in and out dynamically, so they do
  /// not contribute meaningfully to steady-state VRAM usage.
  bool isUsedBasedOnGraphicsLibConfig(GraphicsLibConfig? cfg) {
    if (cfg == null) {
      return graphicsLibType == null;
    }

    switch (graphicsLibType) {
      case null:
        return true;
      case MapType.Normal:
        return cfg.preloadAllMaps && cfg.areGfxLibNormalMapsEnabled;
      case MapType.Material:
        return cfg.preloadAllMaps && cfg.areGfxLibMaterialMapsEnabled;
      case MapType.Surface:
        return cfg.preloadAllMaps && cfg.areGfxLibSurfaceMapsEnabled;
    }
  }

  @override
  String toString() {
    return 'ModImageView{index: $index, filePath: $filePath, textureHeight: $textureHeight, textureWidth: $textureWidth, bitsInAllChannelsSum: $bitsInAllChannelsSum, imageType: $imageType, graphicsLibType: $graphicsLibType}';
  }
}

/// A custom mapping hook for converting between a [ModImageTable] and its
/// serialized representation. Encoding emits the columnar form; decoding
/// accepts either columnar (current) or the legacy list-of-rows format so
/// older caches still load.
class ModImageTableHook extends MappingHook {
  const ModImageTableHook();

  @override
  dynamic beforeDecode(dynamic value) {
    if (value == null) return null;
    if (value is Map) {
      return ModImageTable.fromColumnar(value.cast<String, dynamic>());
    }
    if (value is List) {
      return ModImageTable.fromRows(value.cast<Map<String, dynamic>>());
    }
    throw Exception('ModImageTableHook: Invalid JSON structure: $value');
  }

  @override
  dynamic beforeEncode(dynamic value) {
    if (value == null) return null;
    if (value is ModImageTable) {
      return value.toColumnar();
    }
    throw Exception('ModImageTableHook: Invalid type: $value');
  }
}

/// Contains basic mod metadata.
@MappableClass()
class VramCheckerMod with VramCheckerModMappable {
  final ModInfo modInfo;
  final String modFolder;

  VramCheckerMod(this.modInfo, this.modFolder);

  String get smolId => createSmolId(modInfo.id, modInfo.version);

  String get modId => modInfo.id;

  String? get name => modInfo.name;

  Version? get version => modInfo.version;

  String get formattedName => "$name $version (${modInfo.id})";
}

/// Represents a mod with VRAM usage information.
@MappableClass()
class VramMod with VramModMappable {
  final VramCheckerMod info;
  final bool isEnabled;
  final List<GraphicsLibInfo>? graphicsLibEntries;

  @MappableField(hook: ModImageTableHook())
  final ModImageTable images;

  /// Images the selector saw but did not count. Populated only by
  /// reference-based selectors; always null for folder-scan output and for
  /// reference-mode scans where `suppressUnreferenced` is enabled.
  /// Advisory — never summed into headline totals.
  @MappableField(hook: ModImageTableHook())
  final ModImageTable? unreferencedImages;

  /// When this mod was last scanned. Null for entries loaded from a
  /// pre-`scannedAt` cache.
  final DateTime? scannedAt;

  VramMod(
    this.info,
    this.isEnabled,
    this.images,
    this.graphicsLibEntries, {
    this.unreferencedImages,
    this.scannedAt,
  });

  ModImageView getModViewForIndex(int index) => ModImageView(index, images);

  List<int>? _cache;
  int? _sumCache;
  List<ModImageView>? _imagesSortedByBytesDesc;

  /// Each value is the usage by one of the images.GraphicsLib() {
  List<int> imagesNotIncludingGraphicsLib() {
    if (_cache != null) {
      return _cache!;
    }

    _cache = images
        .toImageViews()
        .where((view) => view.graphicsLibType == null)
        .map((view) => view.bytesUsed)
        .toList();

    return _cache!;
  }

  // Sort keys in the VRAM page call this O(N log N) times per rebuild;
  // without this cache it was ~44% of CPU during a scan.
  int bytesNotIncludingGraphicsLib() =>
      _sumCache ??= imagesNotIncludingGraphicsLib().sum();

  /// Top images by `bytesUsed`, filtered by [config] and capped at [take].
  /// The full sort over all images is cached on the [VramMod] instance —
  /// repeated calls (e.g. tooltip rebuilds while scrolling) only redo the
  /// O(N) filter + take.
  List<ModImageView> topImagesByBytesUsed(
    GraphicsLibConfig? config, {
    int take = 10,
  }) {
    final sorted = _imagesSortedByBytesDesc ??= List.generate(
      images.length,
      getModViewForIndex,
    ).sortedByDescending<num>((image) => image.bytesUsed);
    return sorted
        .where((view) => view.isUsedBasedOnGraphicsLibConfig(config))
        .take(take)
        .toList();
  }

  /// Sum of bytes for the unreferenced bucket, excluding GraphicsLib-tagged
  /// images (same rule as [bytesNotIncludingGraphicsLib]). Returns 0 when
  /// [unreferencedImages] is null (folder-scan mode) or empty.
  int unreferencedBytesNotIncludingGraphicsLib() {
    final table = unreferencedImages;
    if (table == null || table.length == 0) return 0;
    var sum = 0;
    for (int i = 0; i < table.length; i++) {
      final view = ModImageView(i, table);
      if (view.graphicsLibType == null) sum += view.bytesUsed;
    }
    return sum;
  }
}
