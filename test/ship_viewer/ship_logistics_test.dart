import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:trios/ship_viewer/models/ship.dart';
import 'package:trios/ship_viewer/models/ship_logistics.dart';

/// Crew salary for a hull with crew, the data leaving salary blank unless
/// [salary] is given.
ShipLogisticsValue? _salary({
  String? hullSize = 'FRIGATE',
  double? minCrew = 10,
  double? supplies,
  double? mult,
  double? salary,
}) => crewSalaryFor(
  hullSize: hullSize,
  minCrew: minCrew,
  suppliesPerMonth: supplies,
  salaryMult: mult,
  salary: salary,
);

ShipLogisticsValue? _parts({
  String? hullSize = 'FRIGATE',
  double? baseValue,
  double? parts,
  List<String>? hints,
  List<String>? tags,
}) => partsPerDmodFor(
  hullSize: hullSize,
  baseValue: baseValue,
  partsPerDmod: parts,
  hints: hints,
  tags: tags,
);

void main() {
  // The hover text formats numbers for the current locale.
  setUpAll(() => Intl.defaultLocale = 'en_US');

  group('crew salary', () {
    test('uses the rate for each hull size', () {
      expect(_salary(hullSize: 'FRIGATE', supplies: 10)!.value, 500);
      expect(_salary(hullSize: 'DESTROYER', supplies: 10)!.value, 500);
      expect(_salary(hullSize: 'CRUISER', supplies: 10)!.value, 750);
      expect(_salary(hullSize: 'CAPITAL_SHIP', supplies: 10)!.value, 1500);
    });

    test('reads the hull size in any case', () {
      expect(_salary(hullSize: 'capital_ship', supplies: 10)!.value, 1500);
    });

    test('uses the fallback rate for an unknown hull size', () {
      expect(_salary(hullSize: null, supplies: 10)!.value, 1000);
      expect(_salary(hullSize: 'WEIRD', supplies: 10)!.value, 1000);
    });

    test('a blank salary mult counts as 1', () {
      final value = _salary(supplies: 5)!;
      expect(value.value, 250);
      expect(value.isCalculated, isTrue);
      expect(value.calculation, contains('× Salary multiplier: 1 (default)'));
    });

    test('applies the salary mult', () {
      expect(_salary(supplies: 5, mult: 0.5)!.value, 125);
      expect(_salary(supplies: 12, mult: 2)!.value, 1200);
    });

    test('rounds half up, like the game', () {
      // 75 × 1 × 0.5 = 37.5
      expect(_salary(hullSize: 'CRUISER', supplies: 1, mult: 0.5)!.value, 38);
      // 50 × 1 × 0.004 = 0.2
      expect(_salary(supplies: 1, mult: 0.004)!.value, 0);
    });

    test('blank supplies/month gives no salary', () {
      expect(_salary(supplies: null)!.value, 0);
    });

    test('a salary from the data wins over the calculated one', () {
      final value = _salary(supplies: 5, mult: 2, salary: 300)!;
      expect(value.value, 300);
      expect(value.isCalculated, isFalse);
      expect(value.description, 'Value from ship data.');
    });

    test('a salary from the data drops any fraction, like the game', () {
      expect(_salary(salary: 299.9)!.value, 299);
    });

    test('a salary of 0 from the data is kept', () {
      expect(_salary(supplies: 5, salary: 0)!.value, 0);
    });

    test('a hull with no crew has no salary', () {
      expect(_salary(minCrew: 0, supplies: 5), isNull);
      expect(_salary(minCrew: null, supplies: 5), isNull);
      expect(_salary(minCrew: 0.5, supplies: 5), isNull);
      expect(_salary(minCrew: 0, salary: 300), isNull);
      expect(_salary(minCrew: 1, supplies: 5), isNotNull);
    });

    test('the hover text shows the sum', () {
      expect(
        _salary(hullSize: 'CAPITAL_SHIP', supplies: 40, mult: 0.5)!.calculation,
        'Default value (calculated):\n'
        'Rate (capital): 150\n'
        '× Supplies/month: 40\n'
        '× Salary multiplier: 0.5\n'
        '= 3,000¢',
      );
      expect(
        _salary(hullSize: null, supplies: 2.5)!.calculation,
        'Default value (calculated):\n'
        'Rate (default): 100\n'
        '× Supplies/month: 2.5\n'
        '× Salary multiplier: 1 (default)\n'
        '= 250¢',
      );
    });
  });

  group('parts per d-mod', () {
    test('divides base value by 15,000 and rounds', () {
      expect(_parts(hullSize: 'CRUISER', baseValue: 100000)!.value, 7);
      expect(_parts(hullSize: 'CAPITAL_SHIP', baseValue: 500000)!.value, 33);
      expect(_parts(hullSize: 'CAPITAL_SHIP', baseValue: 700000)!.value, 47);
    });

    test('rounds half up, like the game', () {
      // 22,500 ÷ 15,000 = 1.5
      expect(_parts(baseValue: 22500)!.value, 2);
      // 22,499 ÷ 15,000 = 1.4999…
      expect(_parts(baseValue: 22499)!.value, 1);
    });

    test('drops any fraction of the base value before dividing', () {
      // 22,499.9 is stored by the game as 22,499.
      expect(_parts(baseValue: 22499.9)!.value, 1);
    });

    test('is raised to the minimum for each hull size', () {
      expect(_parts(hullSize: 'FRIGATE', baseValue: 100)!.value, 1);
      expect(_parts(hullSize: 'DESTROYER', baseValue: 100)!.value, 2);
      expect(_parts(hullSize: 'CRUISER', baseValue: 100)!.value, 4);
      expect(_parts(hullSize: 'CAPITAL_SHIP', baseValue: 100)!.value, 8);
    });

    test('a blank base value counts as 100', () {
      expect(_parts(hullSize: 'CRUISER', baseValue: null)!.value, 4);
    });

    test('is at least 1 for an unknown hull size', () {
      expect(_parts(hullSize: null, baseValue: 0)!.value, 1);
    });

    test('parts from the data win over the calculated value', () {
      final value = _parts(
        hullSize: 'CAPITAL_SHIP',
        baseValue: 1e6,
        parts: 50,
      )!;
      expect(value.value, 50);
      expect(value.isCalculated, isFalse);
    });

    test('parts from the data are never below 1', () {
      expect(_parts(parts: 0)!.value, 1);
      expect(_parts(parts: -3)!.value, 1);
    });

    test('parts from the data ignore the hull size minimum', () {
      expect(_parts(hullSize: 'CAPITAL_SHIP', parts: 2)!.value, 2);
    });

    test('the hover text shows the sum, and the minimum when it applies', () {
      expect(
        _parts(hullSize: 'CRUISER', baseValue: 100000)!.calculation,
        'Default value (calculated):\n'
        'Base value: 100,000¢\n'
        '÷ 15,000, rounded: 7\n'
        '= 7',
      );
      expect(
        _parts(hullSize: 'CRUISER', baseValue: 12000)!.calculation,
        'Default value (calculated):\n'
        'Base value: 12,000¢\n'
        '÷ 15,000, rounded: 1\n'
        'Minimum (cruiser): 4\n'
        '= 4',
      );
      expect(
        _parts(hullSize: null, baseValue: 0)!.calculation,
        endsWith('÷ 15,000, rounded: 0\nMinimum: 1\n= 1'),
      );
    });

    group('hidden where the game hides it', () {
      test('stations', () {
        expect(_parts(hints: ['STATION'], baseValue: 1e6), isNull);
      });

      test('fighters', () {
        expect(_parts(hullSize: 'FIGHTER', baseValue: 1e6), isNull);
      });

      test('ships that can not be recovered', () {
        expect(_parts(hints: ['UNBOARDABLE']), isNull);
      });

      test('ships that can not be recovered but are tagged auto_rec', () {
        expect(_parts(hints: ['UNBOARDABLE'], tags: ['auto_rec']), isNotNull);
      });

      test('ships tagged unrestorable', () {
        expect(_parts(tags: ['unrestorable']), isNull);
        expect(_parts(tags: ['UNRESTORABLE'], parts: 5), isNull);
      });

      test('hints and tags are read in any case', () {
        expect(_parts(hints: ['station']), isNull);
        expect(_parts(hints: ['unboardable'], tags: ['AUTO_REC']), isNotNull);
      });

      test('other hints and tags are fine', () {
        expect(
          _parts(hints: ['CIVILIAN', 'CARRIER'], tags: ['rare_bp']),
          isNotNull,
        );
      });
    });
  });

  group('Ship reads the stats from its own fields', () {
    Ship ship(Map<String, dynamic> row) => ShipMapper.fromMap({
      'id': 'test',
      'hullsize': 'FRIGATE',
      'min crew': 15,
      ...row,
    })..modVariant = null;

    test('a vanilla-style row with both blank', () {
      final wolf = ship({'supplies/mo': 5, 'base value': 12000});
      expect(wolf.crewSalary!.value, 250);
      expect(wolf.crewSalary!.isCalculated, isTrue);
      expect(wolf.partsPerDmod!.value, 1);
      expect(wolf.partsPerDmod!.isCalculated, isTrue);
    });

    test('a row with every column filled in', () {
      final s = ship({
        'supplies/mo': 5,
        'base value': 12000,
        'salary': 99,
        'salmult': 3,
        'parts/dmod': 6,
      });
      expect(s.salMult, 3);
      expect(s.crewSalary!.value, 99);
      expect(s.crewSalary!.isCalculated, isFalse);
      expect(s.partsPerDmod!.value, 6);
      expect(s.partsPerDmod!.isCalculated, isFalse);
    });

    test('text that is not a number counts as blank', () {
      final s = ship({
        'supplies/mo': 5,
        'salary': 'lots',
        'salmult': '',
        'parts/dmod': 'x',
      });
      expect(s.salaryFromData, isNull);
      expect(s.salMult, isNull);
      expect(s.partsPerDmodFromData, isNull);
      expect(s.crewSalary!.value, 250);
    });

    test('text in the CR and supplies columns counts as blank', () {
      // These columns used to throw on text, which dropped the whole ship.
      final s = ship({
        'cr %/day': 'x',
        'cr to deploy': 'x',
        'peak cr sec': 'x',
        'cr loss/sec': 'x',
        'supplies/rec': 'x',
        'supplies/mo': 'x',
      });
      expect(s.crPercentPerDay, isNull);
      expect(s.crToDeploy, isNull);
      expect(s.peakCrSec, isNull);
      expect(s.crLossPerSec, isNull);
      expect(s.suppliesRec, isNull);
      expect(s.suppliesMo, isNull);
      expect(s.crewSalary!.value, 0);
    });

    test('the raw values are written back out under the game\'s names', () {
      final map = ship({'salary': 99, 'salmult': 3, 'parts/dmod': 6}).toMap();
      expect(map['salary'], 99);
      expect(map['salmult'], 3);
      expect(map['parts/dmod'], 6);
    });
  });
}
