import 'dart:io';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/mod_manager/homebrew_grid/wisp_grid.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/ship_viewer/models/ship_engine_slot.dart';
import 'package:trios/ship_viewer/models/ship_logistics.dart';
import 'package:trios/ship_viewer/models/ship_weapon_slot.dart';
import 'package:trios/utils/dart_mappable_utils.dart';
import 'package:trios/utils/packed_numbers.dart';
import 'package:trios/utils/shared_collections.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/game_data_merge.dart';
import 'package:trios/utils/mod_data_files.dart';

part 'ship.mapper.dart';

/// (size, type) pair for categorizing weapon mount slots.
typedef SlotSpec = (String, String);

@MappableClass(caseStyle: CaseStyle.lowerCase)
class Ship with ShipMappable implements WispGridItem {
  @override
  String get key => id;

  final String id;
  final String? name;
  final String? designation;
  @MappableField(key: 'tech/manufacturer')
  final String? techManufacturer;
  @MappableField(key: 'system id')
  final String? systemId;
  @MappableField(key: 'fleet pts')
  final double? fleetPts;
  final double? hitpoints;
  @MappableField(key: 'armor rating')
  final double? armorRating;
  @MappableField(key: 'max flux')
  final double? maxFlux;
  @MappableField(key: 'flux dissipation')
  final double? fluxDissipation;
  @MappableField(key: 'ordnance points')
  final double? ordnancePoints;
  @MappableField(key: 'fighter bays')
  final double? fighterBays;
  @MappableField(key: 'max speed')
  final double? maxSpeed;
  final double? acceleration;
  final double? deceleration;
  @MappableField(key: 'max turn rate')
  final double? maxTurnRate;
  @MappableField(key: 'turn acceleration')
  final double? turnAcceleration;
  final double? mass;
  @MappableField(key: 'shield type')
  final String? shieldType;
  @MappableField(key: 'defense id')
  final String? defenseId;
  @MappableField(key: 'shield arc')
  final double? shieldArc;
  @MappableField(key: 'shield upkeep')
  final double? shieldUpkeep;
  @MappableField(key: 'shield efficiency')
  final double? shieldEfficiency;
  @MappableField(key: 'phase cost')
  final double? phaseCost;
  @MappableField(key: 'phase upkeep')
  final double? phaseUpkeep;
  @MappableField(key: 'min crew')
  final double? minCrew;
  @MappableField(key: 'max crew')
  final double? maxCrew;
  final double? cargo;
  final double? fuel;
  @MappableField(key: 'fuel/ly')
  final double? fuelPerLY;
  final double? range;
  @MappableField(key: 'max burn')
  final double? maxBurn;
  @MappableField(key: 'base value')
  final double? baseValue;
  @MappableField(key: 'cr %/day', hook: SafeDoubleHook())
  final double? crPercentPerDay;
  @MappableField(key: 'cr to deploy', hook: SafeDoubleHook())
  final double? crToDeploy;
  @MappableField(key: 'peak cr sec', hook: SafeDoubleHook())
  final double? peakCrSec;
  @MappableField(key: 'cr loss/sec', hook: SafeDoubleHook())
  final double? crLossPerSec;
  @MappableField(key: 'supplies/rec', hook: SafeDoubleHook())
  final double? suppliesRec;
  @MappableField(key: 'supplies/mo', hook: SafeDoubleHook())
  final double? suppliesMo;

  /// Crew salary per month as the data sets it. Null when blank; see
  /// [crewSalary] for the value the game uses.
  @MappableField(key: 'salary', hook: SafeDoubleHook())
  final double? salaryFromData;

  /// Multiplier for the calculated crew salary. Null when blank (the game
  /// uses 1).
  @MappableField(key: 'salmult', hook: SafeDoubleHook())
  final double? salMult;

  /// Domain-grade parts per d-mod repair as the data sets it. Null when
  /// blank; see [partsPerDmod] for the value the game uses.
  @MappableField(key: 'parts/dmod', hook: SafeDoubleHook())
  final double? partsPerDmodFromData;
  @MappableField(hook: StringArrayHook())
  final List<String>? hints;
  @MappableField(hook: StringArrayHook())
  final List<String>? tags;
  final String? rarity;
  final String? breakProb;
  @MappableField(hook: SafeDoubleHook())
  final double? minPieces;
  @MappableField(hook: SafeDoubleHook())
  final double? maxPieces;
  @MappableField(key: 'travel drive')
  final String? travelDrive;

  // Visual and gameplay data
  final List<double>? bounds;
  final List<double>? center;
  final double? collisionRadius;
  final double? height;
  final double? width;
  final String? hullSize;
  final List<double>? shieldCenter;
  final double? shieldRadius;
  final String? spriteName;

  /// Resolved absolute path to the ship sprite image.
  /// Derived from [spriteName] at parse time by [ship_manager.dart].
  final String? spriteFile;

  final String? style;
  final double? viewOffset;

  // Raw mod data
  final List<dynamic>? engineSlots;
  final List<ShipWeaponSlot>? weaponSlots;

  /// Typed view of [engineSlots], parsed lazily for engine glow rendering.
  late final List<ShipEngineSlot> engineSlotsParsed =
      engineSlots?.map(ShipEngineSlot.fromRaw).nonNulls.toList() ?? const [];

  final Map<String, String>? builtInWeapons;
  final List<String>? builtInMods;
  final List<String>? builtInWings;
  final List<double>? moduleAnchor;

  // Metadata
  final String? modId;
  final String? modName;

  // Skin metadata
  final bool isSkin;
  final String? baseHullId;

  // Derived UI property
  final Color? color;

  @MappableField(hook: SkipSerializationHook())
  late ModVariant? modVariant;

  /// The mod that supplied the `.ship` or `.skin` file (hull shape and sprite).
  /// Can differ from [modVariant] when a mod overrides only the CSV row. Null
  /// for vanilla or when no `.ship` file exists.
  @MappableField(hook: SkipSerializationHook())
  ModVariant? spriteModVariant;

  /// Mod attribution for the details dialog. Rebuilt each load, not serialized.
  @MappableField(hook: SkipSerializationHook())
  ItemModSources? modSources;

  /// The ship_data.csv file this ship was loaded from.
  @MappableField(hook: FileHook())
  File? csvFile;

  /// The .ship or .skin file for this hull (null if not found during parsing).
  @MappableField(hook: FileHook())
  File? dataFile;

  /// Every mod's own `.ship`/`.skin` file for this hull, the effective one
  /// first. Usually just the one; a mod that rewrites another mod's hull makes
  /// it two or more. Rebuilt each load, not serialized.
  @MappableField(hook: SkipSerializationHook())
  List<ModDataFile> dataFiles = const [];

  /// Every `ship_data.csv` with a row for this hull, the one the game uses
  /// first. Rebuilt each load, not serialized.
  @MappableField(hook: SkipSerializationHook())
  List<ModDataFile> csvFiles = const [];

  Ship({
    required this.id,
    this.name,
    this.designation,
    this.techManufacturer,
    this.systemId,
    this.fleetPts,
    this.hitpoints,
    this.armorRating,
    this.maxFlux,
    this.fluxDissipation,
    this.ordnancePoints,
    this.fighterBays,
    this.maxSpeed,
    this.acceleration,
    this.deceleration,
    this.maxTurnRate,
    this.turnAcceleration,
    this.mass,
    this.shieldType,
    this.defenseId,
    this.shieldArc,
    this.shieldUpkeep,
    this.shieldEfficiency,
    this.phaseCost,
    this.phaseUpkeep,
    this.minCrew,
    this.maxCrew,
    this.cargo,
    this.fuel,
    this.fuelPerLY,
    this.range,
    this.maxBurn,
    this.baseValue,
    this.crPercentPerDay,
    this.crToDeploy,
    this.peakCrSec,
    this.crLossPerSec,
    this.suppliesRec,
    this.suppliesMo,
    this.salaryFromData,
    this.salMult,
    this.partsPerDmodFromData,
    List<String>? hints,
    List<String>? tags,
    this.rarity,
    this.breakProb,
    this.minPieces,
    this.maxPieces,
    this.travelDrive,
    List<double>? bounds,
    List<double>? center,
    this.collisionRadius,
    this.height,
    this.width,
    this.hullSize,
    List<double>? shieldCenter,
    this.shieldRadius,
    this.spriteName,
    this.spriteFile,
    this.style,
    this.viewOffset,
    this.engineSlots,
    this.weaponSlots,
    this.builtInWeapons,
    List<String>? builtInMods,
    List<String>? builtInWings,
    List<double>? moduleAnchor,
    this.modId,
    this.modName,
    this.isSkin = false,
    this.baseHullId,
    this.color,
  })  : hints = shareStringList(hints),
       tags = shareStringList(tags),
       builtInMods = shareStringList(builtInMods),
       builtInWings = shareStringList(builtInWings),
       bounds = packNumbersOrNull(bounds),
       center = packNumbersOrNull(center),
       shieldCenter = packNumbersOrNull(shieldCenter),
       moduleAnchor = packNumbersOrNull(moduleAnchor);

  /// An instance field made one of these per ship, and there are thousands of
  /// them all saying the same four words.
  static const shipSizesMap = {
    "frigate": "Frigate",
    "destroyer": "Destroyer",
    "cruiser": "Cruiser",
    "capital_ship": "Capital",
  };

  String hullSizeForDisplay() {
    return shipSizesMap[hullSize?.toLowerCase()] ??
        hullSize?.toTitleCase() ??
        "(unknown)";
  }

  String hullNameForDisplay() => name ?? designation ?? id;

  /// Values for the free-text search index. Same content as [toMap] except
  /// [bounds], but built directly from fields — the mapper encode (mostly
  /// nested [weaponSlots]) is far too slow to run for every ship.
  Map<String, dynamic> toSearchMap() => {
        'id': id,
        'name': name,
        'designation': designation,
        'techManufacturer': techManufacturer,
        'systemId': systemId,
        'fleetPts': fleetPts,
        'hitpoints': hitpoints,
        'armorRating': armorRating,
        'maxFlux': maxFlux,
        'fluxDissipation': fluxDissipation,
        'ordnancePoints': ordnancePoints,
        'fighterBays': fighterBays,
        'maxSpeed': maxSpeed,
        'acceleration': acceleration,
        'deceleration': deceleration,
        'maxTurnRate': maxTurnRate,
        'turnAcceleration': turnAcceleration,
        'mass': mass,
        'shieldType': shieldType,
        'defenseId': defenseId,
        'shieldArc': shieldArc,
        'shieldUpkeep': shieldUpkeep,
        'shieldEfficiency': shieldEfficiency,
        'phaseCost': phaseCost,
        'phaseUpkeep': phaseUpkeep,
        'minCrew': minCrew,
        'maxCrew': maxCrew,
        'cargo': cargo,
        'fuel': fuel,
        'fuelPerLY': fuelPerLY,
        'range': range,
        'maxBurn': maxBurn,
        'baseValue': baseValue,
        'crPercentPerDay': crPercentPerDay,
        'crToDeploy': crToDeploy,
        'peakCrSec': peakCrSec,
        'crLossPerSec': crLossPerSec,
        'suppliesRec': suppliesRec,
        'suppliesMo': suppliesMo,
        'salaryFromData': salaryFromData,
        'salMult': salMult,
        'partsPerDmodFromData': partsPerDmodFromData,
        'hints': hints,
        'tags': tags,
        'rarity': rarity,
        'breakProb': breakProb,
        'minPieces': minPieces,
        'maxPieces': maxPieces,
        'travelDrive': travelDrive,
        'center': center,
        'collisionRadius': collisionRadius,
        'height': height,
        'width': width,
        'hullSize': hullSize,
        'shieldCenter': shieldCenter,
        'shieldRadius': shieldRadius,
        'spriteName': spriteName,
        'spriteFile': spriteFile,
        'style': style,
        'viewOffset': viewOffset,
        'engineSlots': engineSlots,
        'weaponSlots': weaponSlots
            ?.map(
              (s) =>
                  '${s.id} ${s.mount} ${s.size} ${s.type} ${s.angle} '
                  '${s.arc} ${s.locations} ${s.position} ${s.renderOrderMod}',
            )
            .toList(),
        'builtInWeapons': builtInWeapons,
        'builtInMods': builtInMods,
        'builtInWings': builtInWings,
        'moduleAnchor': moduleAnchor,
        'modId': modId,
        'modName': modName,
        'isSkin': isSkin,
        'baseHullId': baseHullId,
        'color': color?.toHex(),
        'csvFile': csvFile?.path,
        'dataFile': dataFile?.path,
      };

  /// Number of weapon slots that accept mountable weapons (excludes
  /// decorative, system, built-in, launch bay, and station module slots).
  late final int mountableWeaponSlotCount =
      weaponSlots?.where((s) => s.isMountable).length ?? 0;

  late final Map<SlotSpec, int> _mountableSlotCounts = () {
    final counts = <SlotSpec, int>{};
    for (final s in weaponSlots ?? <ShipWeaponSlot>[]) {
      if (!s.isMountable) continue;
      final key = (s.typeUppercase, s.sizeUppercase);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }();

  int countMountableSlots({String? type, String? size}) {
    int count = 0;
    for (final entry in _mountableSlotCounts.entries) {
      if (type != null && entry.key.$1 != type) continue;
      if (size != null && entry.key.$2 != size) continue;
      count += entry.value;
    }
    return count;
  }

  /// Whether this hull is a station (orbital station, battlestation, etc.).
  late final bool isStation = hints?.contains('STATION') ?? false;

  /// Whether this ship has any STATION-type weapon slots (i.e., docks modules).
  late final bool hasStationSlots =
      weaponSlots?.any((s) => s.isStationModule) ?? false;

  double? get deploymentPoints => suppliesRec;

  /// Crew salary per month, before skills and hullmods, as the game works it
  /// out. Null for a hull with no crew.
  late final ShipLogisticsValue? crewSalary = crewSalaryFor(
    hullSize: hullSize,
    minCrew: minCrew,
    suppliesPerMonth: suppliesMo,
    salaryMult: salMult,
    salary: salaryFromData,
  );

  /// Domain-grade parts per d-mod repair, as the game calculates it. Null where
  /// the game shows none (stations, unrecoverable hulls).
  late final ShipLogisticsValue? partsPerDmod = partsPerDmodFor(
    hullSize: hullSize,
    baseValue: baseValue,
    partsPerDmod: partsPerDmodFromData,
    hints: hints,
    tags: tags,
  );

  /// Base sensor value for this hull size (same for profile and strength).
  late final int? _baseSensorValue = switch (hullSize?.toLowerCase()) {
    'frigate' => 30,
    'destroyer' => 60,
    'cruiser' => 90,
    'capital_ship' => 150,
    _ => null,
  };

  /// Sensor profile, adjusted for built-in hullmods.
  late final double? sensorProfile = _computeSensorProfile();

  double? _computeSensorProfile() {
    final base = _baseSensorValue;
    if (base == null) return null;
    var value = base.toDouble();
    final mods = builtInMods ?? [];
    if (mods.contains('civgrade')) value *= 2.0;
    if (mods.contains('degraded_engines')) value *= 1.5;
    if (mods.contains('faulty_grid')) value *= 1.5;
    if (mods.contains('insulatedengine')) value *= 0.5;
    return value;
  }

  /// Sensor strength, adjusted for built-in hullmods.
  late final double? sensorStrength = _computeSensorStrength();

  double? _computeSensorStrength() {
    final base = _baseSensorValue;
    if (base == null) return null;
    var value = base.toDouble();
    final mods = builtInMods ?? [];
    if (mods.contains('civgrade')) value *= 0.5;
    if (mods.contains('glitched_sensors')) value *= 0.5;
    // if (mods.contains('hiressensors')) value += base; // Applies to whole fleet, not individual ships
    return value;
  }
}
