import 'dart:math';

import 'package:intl/intl.dart';
import 'package:trios/utils/extensions.dart';

// Crew salary and domain-grade parts per d-mod repair, calculated the same way
// as the game's ship loader (0.98.5a). Both can be set in `ship_data.csv` or a
// `.skin` file. When they are blank, the game calculates a value from other
// stats, and these functions do the same.
//
// The numbers below are the vanilla values from the game's settings.json.

/// `shipSalaryBySize`: crew salary per supply per month, by hull size.
const shipSalaryBySize = {
  'frigate': 50,
  'destroyer': 50,
  'cruiser': 75,
  'capital_ship': 150,
};

/// What the game uses for a hull size missing from [shipSalaryBySize].
const fallbackShipSalary = 100;

/// `defaultDModRepairPartsBaseValueDivisor`.
const dModRepairPartsBaseValueDivisor = 15000;

/// `minDModRepairCostInParts`: the fewest parts a d-mod repair can cost.
const minDModRepairPartsBySize = {
  'frigate': 1,
  'destroyer': 2,
  'cruiser': 4,
  'capital_ship': 8,
};

/// The game's base value for a hull whose row leaves it blank.
const _defaultBaseValue = 100;

const _sizeNames = {
  'frigate': 'frigate',
  'destroyer': 'destroyer',
  'cruiser': 'cruiser',
  'capital_ship': 'capital',
};

/// A crew salary or parts number for one hull.
class ShipLogisticsValue {
  final int value;

  /// How the game calculated the value, for hover text. Null when the ship's
  /// data sets the value.
  final String? calculation;

  const ShipLogisticsValue(this.value, {this.calculation});

  /// True when the ship's data leaves the value blank and the game
  /// calculates it.
  bool get isCalculated => calculation != null;

  /// Hover text explaining where the value comes from.
  String get description => calculation ?? 'Value from ship data.';
}

/// The crew salary per month for a hull, before skills and hullmods.
///
/// Returns null for a hull with no crew, which the game shows no salary for.
/// A [salary] from the data wins. Otherwise the salary is the hull size's
/// rate × [suppliesPerMonth] × [salaryMult] (1 when blank), rounded.
ShipLogisticsValue? crewSalaryFor({
  required String? hullSize,
  required double? minCrew,
  required double? suppliesPerMonth,
  required double? salaryMult,
  required double? salary,
}) {
  if ((minCrew ?? 0) < 1) return null;
  if (salary != null) return ShipLogisticsValue(salary.toInt());

  final size = hullSize?.toLowerCase();
  final rate = shipSalaryBySize[size];
  final supplies = suppliesPerMonth ?? 0;
  final mult = salaryMult ?? 1;
  final value = ((rate ?? fallbackShipSalary) * supplies * mult).round();

  final rateLine = rate != null
      ? 'Rate (${_sizeNames[size]}): $rate'
      : 'Rate (default): $fallbackShipSalary';
  final multLine = salaryMult != null
      ? '× Salary multiplier: ${_fmt(mult)}'
      : '× Salary multiplier: 1 (default)';
  return ShipLogisticsValue(
    value,
    calculation: [
      _defaultHeader,
      rateLine,
      '× Supplies/month: ${_fmt(supplies)}',
      multLine,
      '= ${value.asCredits()}',
    ].join('\n'),
  );
}

/// Whether the game shows a parts cost for repairing this hull's d-mods.
///
/// It doesn't for stations, fighters, ships that can't be recovered (unless
/// tagged `auto_rec`) or ships tagged `unrestorable`.
bool showsDModRepairParts({
  required String? hullSize,
  required List<String>? hints,
  required List<String>? tags,
}) {
  final hintSet = {for (final h in hints ?? const <String>[]) h.toUpperCase()};
  final tagSet = {for (final t in tags ?? const <String>[]) t.toLowerCase()};
  if (hullSize?.toLowerCase() == 'fighter') return false;
  if (hintSet.contains('STATION')) return false;
  if (hintSet.contains('UNBOARDABLE') && !tagSet.contains('auto_rec')) {
    return false;
  }
  if (tagSet.contains('unrestorable')) return false;
  return true;
}

/// The domain-grade parts it takes to repair one d-mod on this hull.
///
/// Returns null where the game shows no parts cost (see
/// [showsDModRepairParts]). A [partsPerDmod] from the data wins. Otherwise
/// the cost is [baseValue] ÷ 15,000, rounded, and at least the hull size's
/// minimum. The cost is never below 1.
ShipLogisticsValue? partsPerDmodFor({
  required String? hullSize,
  required double? baseValue,
  required double? partsPerDmod,
  required List<String>? hints,
  required List<String>? tags,
}) {
  if (!showsDModRepairParts(hullSize: hullSize, hints: hints, tags: tags)) {
    return null;
  }
  if (partsPerDmod != null) {
    return ShipLogisticsValue(max(1, partsPerDmod.toInt()));
  }

  final size = hullSize?.toLowerCase();
  // The game stores base value as a whole number.
  final value = (baseValue ?? _defaultBaseValue).truncate();
  final fromValue = (value / dModRepairPartsBaseValueDivisor).round();
  final minimum = minDModRepairPartsBySize[size];
  final parts = max(1, max(fromValue, minimum ?? 1));

  final divisor = NumberFormat.decimalPattern().format(
    dModRepairPartsBaseValueDivisor,
  );
  return ShipLogisticsValue(
    parts,
    calculation: [
      _defaultHeader,
      'Base value: ${value.asCredits()}',
      '÷ $divisor, rounded: $fromValue',
      if (minimum != null && fromValue < minimum)
        'Minimum (${_sizeNames[size]}): $minimum'
      else if (fromValue < 1)
        'Minimum: 1',
      '= $parts',
    ].join('\n'),
  );
}

/// First line of the hover text for a value the game calculates.
const _defaultHeader = 'Default value (calculated):';

/// Whole numbers without decimals, others with up to 2.
String _fmt(num n) {
  if (n == n.roundToDouble()) return n.round().toString();
  return n
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
