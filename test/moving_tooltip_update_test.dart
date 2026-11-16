import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/widgets/moving_tooltip.dart';

void main() {
  setUp(resetTooltipScrollStateForTest);
  tearDown(resetTooltipScrollStateForTest);

  testWidgets('an open tooltip shows new content when the content changes', (
    tester,
  ) async {
    final message = ValueNotifier('before the click');
    addTearDown(message.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ValueListenableBuilder(
              valueListenable: message,
              builder: (context, text, _) => MovingTooltipWidget(
                tooltipWidget: Text(text),
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(SizedBox)));
    await tester.pump();
    expect(find.text('before the click'), findsOneWidget);

    // The mouse stays where it is, as it does when a click changes the text.
    message.value = 'after the click';
    await tester.pump();
    await tester.pump();
    expect(find.text('after the click'), findsOneWidget);
    expect(find.text('before the click'), findsNothing);
  });
}
