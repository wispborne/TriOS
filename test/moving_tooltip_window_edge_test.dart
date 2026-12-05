import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/widgets/moving_tooltip.dart';

const _windowSize = Size(1000, 700);
const _edgeGap = 10.0;
const _tooltipKey = Key('tooltip');

/// Shows a [MovingTooltipWidget] over a 100x40 box at [boxTopLeft] and moves
/// the mouse to [mouse], then returns where the tooltip was drawn.
Future<Rect> _showTooltip(
  WidgetTester tester, {
  required String message,
  required Offset boxTopLeft,
  required Offset mouse,
}) async {
  tester.view.physicalSize = _windowSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Positioned(
              left: boxTopLeft.dx,
              top: boxTopLeft.dy,
              child: MovingTooltipWidget(
                tooltipWidget: Container(
                  key: _tooltipKey,
                  padding: const .all(8),
                  color: Colors.black,
                  // Tooltips sit outside the page, so give the text a size
                  // rather than the large fallback style.
                  child: Text(message, style: const TextStyle(fontSize: 14)),
                ),
                child: const SizedBox(width: 100, height: 40),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);
  await tester.pump();
  await gesture.moveTo(mouse);
  await tester.pump();

  return tester.getRect(find.byKey(_tooltipKey));
}

void main() {
  setUp(resetTooltipScrollStateForTest);
  tearDown(resetTooltipScrollStateForTest);

  final longText = List.filled(
    60,
    'A long mod summary that goes on and on.',
  ).join(' ');

  testWidgets('a long tooltip wraps to fit inside the window', (tester) async {
    final rect = await _showTooltip(
      tester,
      message: longText,
      boxTopLeft: const Offset(200, 100),
      mouse: const Offset(250, 120),
    );

    expect(rect.left, greaterThanOrEqualTo(_edgeGap));
    expect(rect.right, lessThanOrEqualTo(_windowSize.width - _edgeGap));
  });

  testWidgets('a tooltip near the right edge moves left to stay inside', (
    tester,
  ) async {
    final rect = await _showTooltip(
      tester,
      message: 'Short tooltip text',
      boxTopLeft: const Offset(880, 100),
      mouse: const Offset(950, 120),
    );

    expect(rect.right, lessThanOrEqualTo(_windowSize.width - _edgeGap));
    expect(rect.left, lessThan(950));
  });

  testWidgets('a short tooltip still opens next to the mouse', (tester) async {
    final rect = await _showTooltip(
      tester,
      message: 'Short tooltip text',
      boxTopLeft: const Offset(200, 100),
      mouse: const Offset(250, 120),
    );

    // The default offset puts it 5 pixels below and to the right.
    expect(rect.topLeft, const Offset(255, 125));
  });
}
