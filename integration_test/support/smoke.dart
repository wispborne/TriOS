// Runs the real TriOS app inside a sandbox and drives it from test code.
//
// Used by the trios-smoke skill (.claude/skills/trios-smoke/SKILL.md). Start
// runs through that skill's scripts: they build the sandbox and set
// TRIOS_DATA_DIR, and this file refuses to start TriOS without one.
//
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:trios/app_shell.dart';
import 'package:trios/main.dart' as app;
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/navigation.dart';
import 'package:trios/trios/navigation_request.dart';
import 'package:trios/utils/logging.dart' show logFileName;
import 'package:trios/widgets/moving_tooltip.dart';
import 'package:win32/win32.dart' as win32;
import 'package:window_manager/window_manager.dart';

/// The file the sandbox script puts in the data folder. TriOS is only started
/// when it is there, so a wrong TRIOS_DATA_DIR can never point a test at real
/// settings.
const sandboxMarkerFileName = '.trios-smoke-sandbox';

/// Starts TriOS in the sandbox and runs [body] against it.
///
/// One per test file: TriOS can only start once per process.
void smokeTest(
  String description,
  Future<void> Function(Smoke s) body, {
  Duration timeout = const Duration(minutes: 15),
}) {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(description, (tester) async {
    // Let TriOS draw frames on its own, as it does for a user.
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    final smoke = Smoke._(tester, binding);
    await smoke._run(body);
  }, timeout: Timeout(timeout));
}

/// One thing on screen that [Smoke.screen] found.
class SeenItem {
  /// "text", "tip" (something with a hover tooltip) or "field" (a text box).
  final String kind;
  final String text;
  final Rect rect;

  /// False when something else covers it, such as an open dialog.
  final bool reachable;

  const SeenItem(this.kind, this.text, this.rect, this.reachable);
}

class Smoke {
  Smoke._(this.tester, this.binding);

  final WidgetTester tester;
  final IntegrationTestWidgetsFlutterBinding binding;

  late final Directory dataDir;
  late final Directory outDir;

  /// Lines in the TriOS log marked as errors fail the step they happen in,
  /// unless one of these matches.
  final List<Pattern> ignoreLogErrors = [];

  final List<String> _passed = [];
  final List<String> _failed = [];
  final List<String> _uncaught = [];
  int _logBytesRead = 0;
  TestGesture? _mouse;
  Offset _mouseAt = const Offset(5, 5);

  // ---------------------------------------------------------------- running

  Future<void> _run(Future<void> Function(Smoke s) body) async {
    final testErrorHandler = FlutterError.onError;

    // TriOS and everything this file does to it run in a zone of their own.
    // An error TriOS throws from a timer or an unawaited future is then
    // recorded here, where otherwise it would end the test half way with a
    // message about FlutterError.onError.
    final zone = Zone.current.fork(
      specification: ZoneSpecification(
        handleUncaughtError: (self, parent, zone, error, stack) {
          _uncaught.add('$error\n${_shortStack(stack)}');
        },
      ),
    );
    // Errors must not leave the zone as errors: a failed future never
    // arrives in the zone that awaits it. So they leave as values.
    final Object? thrown = await zone.run(() async {
      try {
        await _boot();
        await body(this);
        return null;
      } catch (e, stack) {
        return '$e\n${_shortStack(stack)}';
      }
    });
    if (thrown != null) {
      _fail('test body', thrown.toString());
      await zone.run(() => _tryShot('FAIL-test-body'));
    }
    _collectStrayErrors('after the last step');
    try {
      await _mouse?.removePointer();
    } catch (_) {}

    final verdict = _failed.isEmpty ? 'COMPLETE' : 'FAILED';
    print(
      'TRIOS_SMOKE $verdict: ${_passed.length} ok, ${_failed.length} failed',
    );
    try {
      File(p.join(outDir.path, 'result.json')).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'verdict': verdict,
          'passed': _passed,
          'failed': _failed,
        }),
      );
    } catch (_) {}

    // TriOS replaced the test's error handler with its own logger. The test
    // framework needs its own one back to report the result.
    FlutterError.onError = testErrorHandler;
    if (_failed.isNotEmpty) {
      fail('${_failed.length} failed:\n${_failed.join('\n')}');
    }
  }

  Future<void> _boot() async {
    final dataPath = Platform.environment['TRIOS_DATA_DIR'];
    if (dataPath == null || dataPath.isEmpty) {
      throw StateError(
        'TRIOS_DATA_DIR is not set, so TriOS would start on your real '
        'settings. Start the run with the trios-smoke skill scripts.',
      );
    }
    dataDir = Directory(dataPath);
    if (!File(p.join(dataPath, sandboxMarkerFileName)).existsSync()) {
      throw StateError(
        'TRIOS_DATA_DIR ($dataPath) was not made by the sandbox script: '
        '$sandboxMarkerFileName is missing. Not starting TriOS.',
      );
    }
    outDir = Directory(
      Platform.environment['TRIOS_SMOKE_OUT'] ??
          p.join(dataDir.parent.path, 'out'),
    )..createSync(recursive: true);

    ui.PlatformDispatcher.instance.onError = (error, stack) {
      _uncaught.add('$error\n${_shortStack(stack)}');
      return true;
    };

    // TriOS adds to the log a run before it left in this sandbox. Errors
    // from that run are not this run's.
    if (logFile.existsSync()) _logBytesRead = logFile.lengthSync();

    app.main(const []);
    await waitFor(
      find.byType(AppShell),
      timeout: const Duration(seconds: 90),
      what: 'the TriOS window',
    );
    if (Platform.environment['TRIOS_SMOKE_WINDOW'] != 'front') {
      await _keepWindowBehind();
    }
    await wait(const Duration(seconds: 1));
    print('TRIOS_SMOKE started: data ${dataDir.path}, out ${outDir.path}');
  }

  /// Runs one named part of a test. A failure is recorded with a picture
  /// (`FAIL-<name>.png`) and the test carries on, so one start of TriOS
  /// reports every failure.
  Future<void> step(String name, Future<void> Function() body) async {
    print('TRIOS_SMOKE step: $name');
    final failedBefore = _failed.length;
    try {
      await body();
    } catch (e, stack) {
      _fail(name, '$e\n${_shortStack(stack)}');
    }
    _collectStrayErrors(name);
    if (_failed.length == failedBefore) {
      _ok(name);
    } else {
      await _tryShot('FAIL-${_slug(name)}');
    }
  }

  /// Records one pass or fail line and carries on either way.
  void check(String what, bool ok, {String? detail}) {
    if (ok) {
      _ok(what);
    } else {
      _fail(what, detail ?? 'was false');
    }
  }

  void _ok(String name) {
    _passed.add(name);
    print('TRIOS_SMOKE ok: $name');
  }

  void _fail(String name, String detail) {
    _failed.add('$name: $detail');
    print('TRIOS_SMOKE FAIL: $name: $detail');
  }

  /// Turns errors TriOS logged or threw since the last call into failures.
  void _collectStrayErrors(String during) {
    for (final error in takeNewLogErrors()) {
      _fail('$during: TriOS logged an error', error);
    }
    for (final error in _uncaught) {
      _fail('$during: uncaught error in TriOS', error);
    }
    _uncaught.clear();
  }

  // ---------------------------------------------------------------- waiting

  /// Lets TriOS run for [time].
  Future<void> wait(Duration time) async {
    final end = DateTime.now().add(time);
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Waits until [condition] holds. Throws after [timeout].
  ///
  /// Use this, never `pumpAndSettle`: TriOS has animations that never stop.
  Future<void> waitUntil(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 20),
    String what = 'the condition',
  }) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      if (condition()) return;
      if (DateTime.now().isAfter(end)) {
        throw TestFailure(
          'Waited ${timeout.inSeconds} s for $what. ${_whatIsOnScreen()}',
        );
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> waitFor(
    Finder finder, {
    Duration timeout = const Duration(seconds: 20),
    String? what,
  }) => waitUntil(
    () => finder.evaluate().isNotEmpty,
    timeout: timeout,
    what: what ?? finder.toString(),
  );

  Future<void> waitGone(
    Finder finder, {
    Duration timeout = const Duration(seconds: 20),
  }) => waitUntil(
    () => finder.evaluate().isEmpty,
    timeout: timeout,
    what: '$finder to go away',
  );

  // ---------------------------------------------------------------- finding

  /// Something showing exactly [text].
  Finder text(String text) => find.text(text, findRichText: true);

  /// Something whose text contains [part].
  Finder textHas(Pattern part) => find.textContaining(part, findRichText: true);

  /// Something whose hover tooltip contains [message]. This is how to find
  /// icon buttons, which have no text of their own.
  Finder tip(String message) => find.byWidgetPredicate(
    (w) => _tooltipOf(w)?.contains(message) ?? false,
    description: 'tooltip containing "$message"',
  );

  /// A widget by the name of its class, such as `ModsGridPage`.
  Finder type(String className) => find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == className,
    description: 'widget of type $className',
  );

  /// The text boxes on screen, in tree order.
  Finder get fields => find.byType(EditableText);

  /// Where to click for [finder]: the middle of its [index]-th match,
  /// counting matches nothing covers before covered ones.
  Offset centerOf(Finder finder, {int index = 0}) {
    final boxes = <RenderBox>[];
    for (final element in finder.evaluate()) {
      final box = element.renderObject;
      if (box is RenderBox && box.attached && box.hasSize) boxes.add(box);
    }
    if (boxes.isEmpty) {
      throw TestFailure(
        'Nothing on screen matches $finder. ${_whatIsOnScreen()}',
      );
    }
    final ordered = [
      ...boxes.where(_isReachable),
      ...boxes.where((b) => !_isReachable(b)),
    ];
    if (index >= ordered.length) {
      throw TestFailure(
        '$finder matched ${ordered.length} time(s), so there is no match '
        'number $index.',
      );
    }
    final box = ordered[index];
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  bool exists(Finder finder) => finder.evaluate().isNotEmpty;

  // ------------------------------------------------------------------ input

  Future<TestGesture> _ensureMouse() async {
    var mouse = _mouse;
    if (mouse == null) {
      mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: _mouseAt);
      _mouse = mouse;
    }
    return mouse;
  }

  /// Moves the test mouse. Not the real one: yours stays where it is.
  Future<void> moveMouse(Offset to) async {
    final mouse = await _ensureMouse();
    await mouse.moveTo(to);
    _mouseAt = to;
    await tester.pump();
  }

  Future<void> clickAt(Offset at, {int buttons = kPrimaryButton}) async {
    await moveMouse(at);
    await tester.pump(const Duration(milliseconds: 50));
    if (buttons == kPrimaryButton) {
      final mouse = await _ensureMouse();
      await mouse.down(at);
      await tester.pump(const Duration(milliseconds: 50));
      await mouse.up();
    } else {
      // A pointer keeps the button it was made with, so another button
      // needs a pointer of its own.
      await _mouse?.removePointer();
      _mouse = null;
      final other = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await other.addPointer(location: at);
      await other.down(at);
      await tester.pump(const Duration(milliseconds: 50));
      await other.up();
      await other.removePointer();
      await _ensureMouse();
    }
    await wait(const Duration(milliseconds: 300));
  }

  Future<void> tap(Finder finder, {int index = 0}) =>
      clickAt(centerOf(finder, index: index));

  Future<void> rightClick(Finder finder, {int index = 0}) =>
      clickAt(centerOf(finder, index: index), buttons: kSecondaryButton);

  Future<void> doubleClickAt(Offset at) async {
    await moveMouse(at);
    final mouse = await _ensureMouse();
    await mouse.down(at);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 80));
    await mouse.down(at);
    await mouse.up();
    await wait(const Duration(milliseconds: 300));
  }

  Future<void> doubleClick(Finder finder, {int index = 0}) =>
      doubleClickAt(centerOf(finder, index: index));

  /// Rests the test mouse on [finder] long enough for a tooltip to show.
  Future<void> hover(
    Finder finder, {
    int index = 0,
    Duration time = const Duration(milliseconds: 700),
  }) async {
    final at = centerOf(finder, index: index);
    // Come in from beside it, so the widget sees the mouse enter.
    await moveMouse(at + const Offset(3, 3));
    await moveMouse(at);
    await wait(time);
  }

  /// Types [value] into a text box, replacing what is there.
  Future<void> enterText(Finder field, String value, {int index = 0}) async {
    final editable = find.descendant(
      of: field,
      matching: find.byType(EditableText),
      matchRoot: true,
    );
    await clickAt(centerOf(editable, index: index));
    final matches = editable.evaluate().toList();
    if (matches.isEmpty) throw TestFailure('No text box in $field.');
    final state =
        (matches[index.clamp(0, matches.length - 1)] as StatefulElement).state
            as EditableTextState;
    state.userUpdateTextEditingValue(
      TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      ),
      SelectionChangedCause.keyboard,
    );
    await wait(const Duration(milliseconds: 300));
  }

  /// Presses a key, such as [LogicalKeyboardKey.escape].
  Future<void> pressKey(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await wait(const Duration(milliseconds: 200));
  }

  /// Turns the mouse wheel at [at]. A positive [dy] scrolls down.
  Future<void> scrollAt(Offset at, double dy) async {
    await moveMouse(at);
    await tester.sendEventToBinding(
      PointerScrollEvent(device: 1, position: at, scrollDelta: Offset(0, dy)),
    );
    await wait(const Duration(milliseconds: 300));
  }

  Future<void> dragFrom(Offset from, Offset by) async {
    await moveMouse(from);
    final mouse = await _ensureMouse();
    await mouse.down(from);
    const steps = 10;
    for (var i = 1; i <= steps; i++) {
      await mouse.moveTo(from + by * (i / steps));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    _mouseAt = from + by;
    await wait(const Duration(milliseconds: 300));
  }

  // --------------------------------------------------------------- the app

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)));

  /// Reads app state, for example `s.read(AppState.mods)`.
  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  /// Switches tab the way the app's own links do.
  Future<void> openTab(TriOSTools tool) async {
    // A user changes tab with a click, and the press of that click closes
    // any open menu. Changing tab under an open menu leaves it attached to
    // a button that is no longer on screen, and Flutter's drawing breaks
    // from then on. So press in the corner first, and let go without
    // clicking anything.
    const corner = Offset(1, 1);
    await moveMouse(corner);
    final mouse = await _ensureMouse();
    await mouse.down(corner);
    await mouse.cancel();
    await wait(const Duration(milliseconds: 200));
    container.read(AppState.navigationRequest.notifier).state =
        NavigationRequest(destination: tool);
    await wait(const Duration(milliseconds: 800));
  }

  // ---------------------------------------------------------------- looking

  /// Saves a PNG of what TriOS is drawing to `<out>/<name>.png`. It works
  /// while other windows cover TriOS. Web pages shown inside TriOS are not
  /// part of the picture.
  Future<File> shot(String name) async {
    await tester.pump();
    final view = binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(view.paintBounds);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File(p.join(outDir.path, '${_slug(name)}.png'));
    file.writeAsBytesSync(bytes!.buffer.asUint8List());
    print('TRIOS_SMOKE shot: ${file.path}');
    return file;
  }

  Future<void> _tryShot(String name) async {
    try {
      await shot(name);
    } catch (e) {
      print('TRIOS_SMOKE could not save $name.png: $e');
    }
  }

  /// The texts, tooltips and text boxes on screen, top to bottom.
  List<SeenItem> screen() {
    final view = Offset.zero & binding.renderViews.first.size;
    final items = <SeenItem>[];

    void add(String kind, String text, Element element) {
      final box = element.renderObject;
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.isFinite || rect.isEmpty || !view.overlaps(rect)) return;
      items.add(SeenItem(kind, text, rect, _isReachable(box)));
    }

    // The red box Flutter draws where a part of the page failed to build.
    for (final element in find.byType(ErrorWidget).evaluate()) {
      add('error', (element.widget as ErrorWidget).message, element);
    }

    for (final element in find.byType(RichText).evaluate()) {
      // The text inside a text box is listed as the box.
      if (element.findAncestorWidgetOfExactType<EditableText>() != null) {
        continue;
      }
      final text = (element.widget as RichText).text.toPlainText().trim();
      if (text.isNotEmpty && !_isIconGlyphs(text)) add('text', text, element);
    }
    for (final element in find.byType(EditableText).evaluate()) {
      add('field', (element.widget as EditableText).controller.text, element);
    }
    for (final element in find.byWidgetPredicate(
      (w) => _tooltipOf(w) != null,
    ).evaluate()) {
      add('tip', _tooltipOf(element.widget)!, element);
    }

    // Reading order. Things within a few pixels of each other count as one row.
    int row(SeenItem item) => (item.rect.center.dy / 12).round();
    items.sort((a, b) {
      final byRow = row(a).compareTo(row(b));
      return byRow != 0 ? byRow : a.rect.left.compareTo(b.rect.left);
    });
    return items;
  }

  /// [screen] as text, one line per item: kind, middle point, text. Items
  /// something covers are marked `(covered)`. Points are in the units that
  /// [clickAt] takes.
  String describeScreen({int limit = 400, bool coveredToo = true}) {
    final view = binding.renderViews.first;
    final size = view.size;
    final scale = view.flutterView.devicePixelRatio;
    final lines = <String>[
      'window ${size.width.round()}x${size.height.round()}, '
          'pictures are ${scale}x that size',
    ];
    var shown = 0;
    final all = [
      for (final item in screen())
        if (item.reachable || coveredToo) item,
    ];
    for (final item in all) {
      if (shown++ >= limit) {
        lines.add('... ${all.length - limit} more');
        break;
      }
      final c = item.rect.center;
      var text = item.text.replaceAll(RegExp(r'\s+'), ' ');
      if (text.length > 100) text = '${text.substring(0, 100)}...';
      lines.add(
        '${item.kind.padRight(5)} '
        '[${c.dx.round().toString().padLeft(4)},'
        '${c.dy.round().toString().padLeft(4)}] '
        '"$text"${item.reachable ? '' : ' (covered)'}',
      );
    }
    return lines.join('\n');
  }

  /// For failure messages. Leaves out what a dialog or menu covers, so the
  /// dialog that is in the way is what the message shows.
  String _whatIsOnScreen() {
    try {
      return 'On screen, not counting what is covered:\n'
          '${describeScreen(limit: 60, coveredToo: false)}';
    } catch (e) {
      return '(could not list the screen: $e)';
    }
  }

  /// True when a click in the middle of [box] would land on it or on
  /// something inside it.
  bool _isReachable(RenderBox box) {
    final center = box.localToGlobal(box.size.center(Offset.zero));
    final HitTestResult result;
    try {
      result = tester.hitTestOnBinding(center);
    } catch (_) {
      // Flutter could not work out what is at that point, which happens
      // once drawing has broken. Listing the item is more use than not.
      return true;
    }
    for (final entry in result.path) {
      Object? target = entry.target;
      var depth = 0;
      while (target is RenderObject && depth++ < 12) {
        if (identical(target, box)) return true;
        target = target.parent;
      }
    }
    return false;
  }

  // ------------------------------------------------------------------ logs

  File get logFile => File(p.join(dataDir.path, logFileName));

  /// Error lines TriOS wrote to its log since the last call.
  List<String> takeNewLogErrors() {
    final file = logFile;
    if (!file.existsSync()) return const [];
    final List<int> bytes;
    try {
      bytes = file.readAsBytesSync();
    } catch (_) {
      return const [];
    }
    if (bytes.length < _logBytesRead) _logBytesRead = 0;
    final fresh = utf8.decode(
      bytes.sublist(_logBytesRead),
      allowMalformed: true,
    );
    _logBytesRead = bytes.length;

    // Error lines carry these two marks. A message of several lines repeats
    // the mark on each, so neighbouring lines are one error.
    final errors = <String>[];
    StringBuffer? current;
    for (final line in const LineSplitter().convert(fresh)) {
      final isError = line.contains('⛔') || line.contains('\u{1F47E}');
      if (isError) {
        final text = line.replaceFirst(RegExp('^[│ ]*(⛔|\u{1F47E}) ?'), '');
        if (current == null) {
          current = StringBuffer(text);
        } else if (current.length < 1500) {
          current.write('\n$text');
        }
      } else if (current != null) {
        errors.add(current.toString());
        current = null;
      }
    }
    if (current != null) errors.add(current.toString());
    return errors
        .where((e) => !ignoreLogErrors.any((ignored) => e.contains(ignored)))
        .toList();
  }

  /// Errors TriOS threw and never caught, since the last call.
  List<String> takeUncaughtErrors() {
    final errors = [..._uncaught];
    _uncaught.clear();
    return errors;
  }

  // ---------------------------------------------------------------- window

  /// Puts the TriOS window behind the others and gives the keyboard back to
  /// the window that was in front. TriOS brings itself forward while it
  /// starts, so this repeats for a few seconds.
  Future<void> _keepWindowBehind() async {
    if (!Platform.isWindows) return;
    try {
      final window = await windowManager.getId();
      for (var i = 0; i < 8; i++) {
        sendWindowBack(window);
        await tester.pump(const Duration(milliseconds: 400));
      }
    } catch (e) {
      print('TRIOS_SMOKE could not move the window back: $e');
    }
  }

  /// Windows only.
  void sendWindowBack(int window) {
    const hwndBottom = 1;
    const noSizeNoMoveNoActivate = 0x0001 | 0x0002 | 0x0010;
    const nextWindowBelow = 2;
    final hadKeyboard = win32.GetForegroundWindow() == window;
    win32.SetWindowPos(window, hwndBottom, 0, 0, 0, 0, noSizeNoMoveNoActivate);
    // Windows often shows TriOS without giving it the keyboard, because a
    // background program started it. Then there is nothing to hand back.
    if (!hadKeyboard) return;
    var next = win32.GetWindow(window, nextWindowBelow);
    // After the move TriOS is last, so look from the top instead.
    if (next == 0) next = win32.GetTopWindow(0);
    for (var i = 0; i < 200 && next != 0; i++) {
      if (next != window &&
          win32.IsWindowVisible(next) != 0 &&
          win32.IsIconic(next) == 0 &&
          win32.GetWindowTextLength(next) > 0) {
        win32.SetForegroundWindow(next);
        return;
      }
      next = win32.GetWindow(next, nextWindowBelow);
    }
  }

  // ---------------------------------------------------------------- helpers

  static String? _tooltipOf(Widget widget) {
    if (widget is MovingTooltipWidget) return _textInside(widget.tooltipWidget);
    if (widget.runtimeType.toString() == 'Tooltip') {
      try {
        final message = (widget as dynamic).message;
        if (message is String && message.isNotEmpty) return message;
      } catch (_) {}
    }
    return null;
  }

  /// The text of a tooltip made with `MovingTooltipWidget.text`, which wraps
  /// a `Text` in one or two single-child widgets.
  static String? _textInside(Widget? widget) {
    for (var depth = 0; depth < 5 && widget != null; depth++) {
      if (widget is Text) return widget.data ?? widget.textSpan?.toPlainText();
      try {
        widget = (widget as dynamic).child as Widget?;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// Icons are drawn as text in a font's private characters. They say
  /// nothing as text; icon buttons are found by their tooltip.
  static bool _isIconGlyphs(String text) => text.runes.every(
    (rune) => (rune >= 0xE000 && rune <= 0xF8FF) || rune >= 0xF0000,
  );

  static String _slug(String name) => name
      .replaceAll(RegExp(r'[^A-Za-z0-9_.-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  static String _shortStack(StackTrace stack) =>
      stack.toString().split('\n').take(12).join('\n');
}
