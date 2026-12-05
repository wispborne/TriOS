import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/ship_viewer/widgets/ship_details_dialog.dart';
import 'package:trios/widgets/checkbox_with_label.dart';

void main() {
  Future<List<bool>> tapCheckbox(
    WidgetTester tester, {
    required bool value,
    required bool isEnabled,
  }) async {
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShowOriginalCheckbox(
            value: value,
            isEnabled: isEnabled,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show original'), warnIfMissed: false);
    await tester.pump();
    return changes;
  }

  testWidgets('ticking it turns it on', (tester) async {
    expect(await tapCheckbox(tester, value: false, isEnabled: true), [true]);
  });

  testWidgets('ticking it again turns it off', (tester) async {
    expect(await tapCheckbox(tester, value: true, isEnabled: true), [false]);
  });

  testWidgets('it does nothing when no other mod changes the ship', (
    tester,
  ) async {
    expect(await tapCheckbox(tester, value: false, isEnabled: false), isEmpty);
  });

  testWidgets('beside the mod lines, it is no taller than a small line', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // In a row in a scrolling column, as the details window shows it.
          body: SingleChildScrollView(
            child: Column(
              children: [
                Row(
                  children: [
                    const Text('Vanilla'),
                    ShowOriginalCheckbox(
                      value: false,
                      isEnabled: true,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(CheckboxWithLabel)).height,
      lessThanOrEqualTo(24),
    );
  });

  testWidgets('it shows unticked when no other mod changes the ship', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShowOriginalCheckbox(
            value: true,
            isEnabled: false,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
  });
}
