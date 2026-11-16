// Runs the real TriOS app inside a sandbox and drives it from test code.
//
// Used by the trios-smoke skill (.claude/skills/trios-smoke/SKILL.md). Start
// runs through that skill's scripts: they build the sandbox and set
// TRIOS_DATA_DIR, and this file refuses to start TriOS without one.
//
// ignore_for_file: avoid_print, depend_on_referenced_packages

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
import 'package:trios/utils/extensions.dart' show openExternallyOverride;
import 'package:trios/utils/logging.dart' show logFileName;
import 'package:trios/widgets/moving_tooltip.dart';
import 'package:url_launcher_platform_interface/link.dart' show LinkDelegate;
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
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

/// What [Smoke.countMatches] found.
typedef MatchCount = ({int total, int reachable});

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

  /// The links and folders TriOS asked the system to open, oldest first.
  /// Nothing is opened during a smoke run: your browser and file manager
  /// stay as they are, and what TriOS asked for is recorded here.
  final List<String> opened = [];

  /// The texts TriOS copied, oldest first. A smoke run has a clipboard of its
  /// own: TriOS copies to it and pastes from it, and your real clipboard is
  /// neither read nor changed.
  final List<String> copied = [];
  String? _clipboard;

  /// How long each step took, in the order they ran.
  final Map<String, Duration> _stepTimes = {};
  final Stopwatch _sinceStart = Stopwatch();

  final List<String> _passed = [];
  final List<String> _failed = [];
  final List<String> _uncaught = [];
  final List<String> _errorDetails = [];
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
    _sinceStart.start();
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
      'TRIOS_SMOKE $verdict: ${_passed.length} ok, ${_failed.length} failed, '
      '${_seconds(_sinceStart.elapsed)} s in TriOS',
    );
    try {
      File(p.join(outDir.path, 'result.json')).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'verdict': verdict,
          'passed': _passed,
          'failed': _failed,
          'seconds': _sinceStart.elapsedMilliseconds / 1000,
          'stepSeconds': {
            for (final entry in _stepTimes.entries)
              entry.key: entry.value.inMilliseconds / 1000,
          },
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

    void recordOpened(String target) {
      opened.add(target);
      print('TRIOS_SMOKE opened: $target');
    }

    openExternallyOverride = recordOpened;
    UrlLauncherPlatform.instance = _RecordingUrlLauncher(recordOpened);
    _useOwnClipboard();

    app.main(const []);
    await waitFor(
      find.byType(AppShell),
      timeout: const Duration(seconds: 90),
      what: 'the TriOS window',
    );
    _recordErrorDetails();
    if (Platform.environment['TRIOS_SMOKE_WINDOW'] != 'front') {
      await _keepWindowBehind();
    }
    await wait(const Duration(milliseconds: 300));
    print('TRIOS_SMOKE started: data ${dataDir.path}, out ${outDir.path}');
  }

  /// Runs one named part of a test. A failure is recorded with a picture
  /// (`FAIL-<name>.png`) and the test carries on, so one start of TriOS
  /// reports every failure.
  Future<void> step(String name, Future<void> Function() body) async {
    print('TRIOS_SMOKE step: $name');
    final timer = Stopwatch()..start();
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
    _stepTimes[name] = timer.elapsed;
    print('TRIOS_SMOKE time: ${_seconds(timer.elapsed).padLeft(6)} s  $name');
  }

  static String _seconds(Duration time) =>
      (time.inMilliseconds / 1000).toStringAsFixed(1);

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

  /// TriOS logs only the first line of an error Flutter reports, such as a
  /// row too wide for its space. This keeps the part that says which widget
  /// it was, for [takeErrorDetails].
  void _recordErrorDetails() {
    final appHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      try {
        if (_errorDetails.length < 20) {
          _errorDetails.add(_whereItHappened(details));
        }
      } catch (_) {}
      appHandler?.call(details);
    };
  }

  /// Which widget each error Flutter reported since the last call was in.
  List<String> takeErrorDetails() {
    final taken = [..._errorDetails];
    _errorDetails.clear();
    return taken;
  }

  /// Turns errors TriOS logged or threw since the last call into failures.
  void _collectStrayErrors(String during) {
    final details = takeErrorDetails();
    for (final error in takeNewLogErrors()) {
      _fail(
        '$during: TriOS logged an error',
        [error, ...details].join('\n'),
      );
      details.clear();
    }
    for (final error in _uncaught) {
      _fail('$during: uncaught error in TriOS', error);
    }
    _uncaught.clear();
  }

  // ---------------------------------------------------------------- waiting

  /// How long TriOS gets after each click, key or scroll before the test
  /// goes on. It is short on purpose: a run has hundreds of actions, and
  /// what an action leads to should be waited for by name ([waitFor],
  /// [waitUntil]), which takes as long as it takes and no longer.
  static const _afterAction = Duration(milliseconds: 100);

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
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Waits until TriOS has written nothing to its log for [quiet]. A tab that
  /// is still reading its data keeps logging, and one that has finished goes
  /// quiet, so this is "wait until the tab has loaded" for a test that opens
  /// tabs it knows nothing else about. It always waits at least [quiet]. After
  /// [timeout] it goes on without failing.
  Future<void> waitUntilLogIsQuiet({
    Duration quiet = const Duration(milliseconds: 800),
    Duration timeout = const Duration(seconds: 6),
  }) async {
    int logSize() {
      try {
        return logFile.lengthSync();
      } catch (_) {
        return -1;
      }
    }

    final end = DateTime.now().add(timeout);
    var size = logSize();
    var lastChange = DateTime.now();
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 100));
      final sizeNow = logSize();
      if (sizeNow != size) {
        size = sizeNow;
        lastChange = DateTime.now();
      } else if (DateTime.now().difference(lastChange) >= quiet) {
        return;
      }
    }
  }

  Future<void> waitFor(
    Finder finder, {
    Duration timeout = const Duration(seconds: 20),
    String? what,
  }) => waitUntil(
    () => finder.evaluate().isNotEmpty,
    timeout: timeout,
    what: what ?? _named(finder),
  );

  Future<void> waitGone(
    Finder finder, {
    Duration timeout = const Duration(seconds: 20),
  }) => waitUntil(
    () => finder.evaluate().isEmpty,
    timeout: timeout,
    what: '${_named(finder)} to go away',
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

  /// The matches of [finder] that are inside the window: those a click can
  /// reach first, then covered ones. A match scrolled out of the window is
  /// left out, because a click there lands on nothing. With [readingOrder]
  /// each group runs top to bottom, then left to right, as [screen] lists
  /// things.
  List<Element> _matches(Finder finder, {bool readingOrder = false}) {
    final view = Offset.zero & binding.renderViews.first.size;
    final inWindow = <Element>[];
    for (final element in finder.evaluate()) {
      final box = element.renderObject;
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (view.contains(_middle(box))) inWindow.add(element);
    }
    if (readingOrder) {
      Offset at(Element e) => _middle(e.renderObject! as RenderBox);
      int row(Element e) => (at(e).dy / 12).round();
      inWindow.sort((a, b) {
        final byRow = row(a).compareTo(row(b));
        return byRow != 0 ? byRow : at(a).dx.compareTo(at(b).dx);
      });
    }
    bool reachable(Element e) => _isReachable(e.renderObject! as RenderBox);
    return [
      ...inWindow.where(reachable),
      ...inWindow.where((e) => !reachable(e)),
    ];
  }

  Offset _middle(RenderBox box) =>
      box.localToGlobal(box.size.center(Offset.zero));

  /// The [index]-th match of [finder], in the order of [_matches].
  Element _match(Finder finder, int index, {bool readingOrder = false}) {
    final matches = _matches(finder, readingOrder: readingOrder);
    if (matches.isEmpty) {
      if (finder.evaluate().isNotEmpty) {
        throw TestFailure(
          '${_named(finder)} matched only things '
          'outside the window. Scroll to it first. ${_whatIsOnScreen()}',
        );
      }
      throw TestFailure(
        'Nothing on screen matches ${_named(finder)}. '
        '${_whatIsOnScreen()}',
      );
    }
    if (index >= matches.length) {
      throw TestFailure(
        '${_named(finder)} matched ${matches.length} time(s), so there is '
        'no match '
        'number $index.',
      );
    }
    final match = matches[index];
    if (!_isReachable(match.renderObject! as RenderBox)) {
      print(
        'TRIOS_SMOKE note: something covers match $index of '
        '${_named(finder)}, so a '
        'click there lands on what is on top.',
      );
    }
    return match;
  }

  /// Where to click for [finder]: the middle of its [index]-th match inside
  /// the window, counting matches nothing covers before covered ones.
  Offset centerOf(Finder finder, {int index = 0}) =>
      _middle(_match(finder, index).renderObject! as RenderBox);

  bool exists(Finder finder) => finder.evaluate().isNotEmpty;

  /// What [finder] looks for, in words, for a message.
  ///
  /// A finder's own `toString` also lists the widgets it found last time.
  /// When those have just been removed, as a closed menu's are, it throws.
  static String _named(Finder finder) => finder.describeMatch(Plurality.many);

  /// How many things inside the window match [finder], and how many of
  /// those a click can reach.
  MatchCount countMatches(Finder finder) {
    final matches = _matches(finder);
    final reachable = matches
        .where((e) => _isReachable(e.renderObject! as RenderBox))
        .length;
    return (total: matches.length, reachable: reachable);
  }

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

  /// Clicks at [at]. With [shift], the Shift key is held during the click.
  Future<void> clickAt(
    Offset at, {
    int buttons = kPrimaryButton,
    bool shift = false,
  }) async {
    await moveMouse(at);
    await tester.pump(const Duration(milliseconds: 50));
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    try {
      await _pressAndRelease(at, buttons);
    } finally {
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
    await wait(_afterAction);
  }

  Future<void> _pressAndRelease(Offset at, int buttons) async {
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
  }

  /// Waits up to five seconds for the thing an action is aimed at. A menu or
  /// dialog takes a moment to open, and until then its items are missing or
  /// covered. Carries on after that, so the action reports what is wrong.
  Future<void> _awaitTarget(Finder finder, int index) async {
    final end = DateTime.now().add(const Duration(seconds: 5));
    // A menu slides and grows as it opens. Its items can be clicked while
    // they are still moving, and a click aimed at where one was misses. So
    // the target has to be in the same place twice in a row.
    Offset? placeBefore;
    while (DateTime.now().isBefore(end)) {
      final matches = _matches(finder);
      if (_aRouteIsMoving()) {
        // A dialog or popup menu is still opening or closing. A click now
        // can land on something that is on its way out, and Flutter's
        // gesture code then fails an assertion.
        placeBefore = null;
      } else if (index < matches.length &&
          _isReachable(matches[index].renderObject! as RenderBox)) {
        final place = _middle(matches[index].renderObject! as RenderBox);
        if (place == placeBefore) return;
        placeBefore = place;
      } else {
        placeBefore = null;
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// True while a dialog, popup menu or page is sliding or fading in or out.
  bool _aRouteIsMoving() {
    // Each open route has one of these. The class is private to Flutter, so
    // it is found by name and its `route` read without a type.
    for (final element in find
        .byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_ModalScopeStatus',
        )
        .evaluate()) {
      try {
        final route = (element.widget as dynamic).route as ModalRoute<Object?>;
        final status = route.animation?.status;
        if (status == AnimationStatus.forward ||
            status == AnimationStatus.reverse) {
          return true;
        }
      } catch (_) {
        // A Flutter version that names things differently. Carry on without
        // this check.
        return false;
      }
    }
    return false;
  }

  /// Clicks [finder]. Waits a few seconds for it to be on screen and
  /// uncovered first, so a click on a menu item can follow the click that
  /// opens the menu.
  Future<void> tap(Finder finder, {int index = 0, bool shift = false}) async {
    await _awaitTarget(finder, index);
    await clickAt(centerOf(finder, index: index), shift: shift);
  }

  Future<void> rightClick(Finder finder, {int index = 0}) async {
    await _awaitTarget(finder, index);
    await clickAt(centerOf(finder, index: index), buttons: kSecondaryButton);
  }

  Future<void> doubleClickAt(Offset at) async {
    await moveMouse(at);
    final mouse = await _ensureMouse();
    await mouse.down(at);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 80));
    await mouse.down(at);
    await mouse.up();
    await wait(_afterAction);
  }

  Future<void> doubleClick(Finder finder, {int index = 0}) async {
    await _awaitTarget(finder, index);
    await doubleClickAt(centerOf(finder, index: index));
  }

  /// Rests the test mouse on [finder] long enough for a tooltip to show.
  Future<void> hover(
    Finder finder, {
    int index = 0,
    Duration time = const Duration(milliseconds: 500),
  }) async {
    await _awaitTarget(finder, index);
    final at = centerOf(finder, index: index);
    // Come in from beside it, so the widget sees the mouse enter.
    await moveMouse(at + const Offset(3, 3));
    await moveMouse(at);
    await wait(time);
  }

  /// Types [value] into a text box, replacing what is there. [index] counts
  /// the text boxes in the order `screen` lists them, those nothing covers
  /// first.
  Future<void> enterText(Finder field, String value, {int index = 0}) async {
    final editable = find.descendant(
      of: field,
      matching: find.byType(EditableText),
      matchRoot: true,
    );
    await _awaitTarget(editable, index);
    final match = _match(editable, index, readingOrder: true);
    await clickAt(_middle(match.renderObject! as RenderBox));
    _setText((match as StatefulElement).state as EditableTextState, value);
    await wait(_afterAction);
  }

  /// Clicks at [at] and types [value] into the text box that click put the
  /// cursor in.
  Future<void> enterTextAt(Offset at, String value) async {
    await clickAt(at);
    final box = _focusedTextBox();
    if (box == null) {
      throw TestFailure(
        'The click at $at did not put the cursor in a text box.',
      );
    }
    _setText(box, value);
    await wait(_afterAction);
  }

  void _setText(EditableTextState box, String value) {
    box.userUpdateTextEditingValue(
      TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      ),
      SelectionChangedCause.keyboard,
    );
  }

  /// The text box that has the cursor, if one has.
  EditableTextState? _focusedTextBox() => FocusManager.instance.primaryFocus
      ?.context
      ?.findAncestorStateOfType<EditableTextState>();

  /// Presses a key, such as [LogicalKeyboardKey.escape].
  ///
  /// Enter in a one-line text box also submits it, as the keyboard does for
  /// a user, unless something else used the key first (such as a list of
  /// suggestions).
  Future<void> pressKey(LogicalKeyboardKey key) async {
    final handled = await tester.sendKeyEvent(key);
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    final box = _focusedTextBox();
    if (isEnter && !handled && box != null && box.widget.maxLines == 1) {
      box.performAction(box.widget.textInputAction ?? TextInputAction.done);
    }
    await wait(_afterAction);
  }

  /// Turns the mouse wheel at [at]. A positive [dy] scrolls down.
  Future<void> scrollAt(Offset at, double dy) async {
    await moveMouse(at);
    await tester.sendEventToBinding(
      PointerScrollEvent(device: 1, position: at, scrollDelta: Offset(0, dy)),
    );
    await wait(_afterAction);
  }

  /// Turns the mouse wheel at [at] until [finder] is inside the window.
  /// A positive [dy] scrolls down. Use it for things further down a list
  /// or panel: finders skip what is scrolled out of the window.
  Future<void> scrollUntilVisible(
    Finder finder,
    Offset at, {
    double dy = 300,
    int maxScrolls = 40,
  }) async {
    for (var i = 0; i < maxScrolls; i++) {
      if (countMatches(finder).total > 0) return;
      await scrollAt(at, dy);
    }
    if (countMatches(finder).total > 0) return;
    throw TestFailure(
      'Scrolled $maxScrolls times at $at and ${_named(finder)} never came '
      'into the '
      'window.',
    );
  }

  /// True when the [index]-th match of [finder] is inside the window and
  /// nothing covers it.
  bool isReachable(Finder finder, {int index = 0}) {
    final matches = _matches(finder);
    return index < matches.length &&
        _isReachable(matches[index].renderObject! as RenderBox);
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
    await wait(_afterAction);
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
    await wait(_afterAction);
    container.read(AppState.navigationRequest.notifier).state =
        NavigationRequest(destination: tool);
    // Long enough for the new tab to be on screen. What a test needs from the
    // tab after that, it waits for by name.
    await wait(const Duration(milliseconds: 300));
  }

  // ---------------------------------------------------------------- looking

  /// Saves a PNG of what TriOS is drawing to `<out>/<name>.png`. It works
  /// while other windows cover TriOS. The page in the built-in browser is
  /// part of the picture.
  Future<File> shot(String name) async {
    // A dialog that is still fading in makes a washed-out picture.
    final end = DateTime.now().add(const Duration(seconds: 1));
    while (_aRouteIsMoving() && DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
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
  ///
  /// A page with a grid has hundreds of items. [within] keeps the items whose
  /// middle is inside a part of the window, [has] those whose text contains
  /// it (capitals ignored), and [kind] one kind.
  String describeScreen({
    int limit = 400,
    bool coveredToo = true,
    Rect? within,
    String? has,
    String? kind,
  }) {
    final view = binding.renderViews.first;
    final size = view.size;
    final scale = view.flutterView.devicePixelRatio;
    final lines = <String>[
      'window ${size.width.round()}x${size.height.round()}, '
          'pictures are ${scale}x that size',
    ];
    var shown = 0;
    final wanted = has?.toLowerCase();
    final seen = <String>{};
    final all = [
      for (final item in screen())
        if ((item.reachable || coveredToo) &&
            (within == null || within.contains(item.rect.center)) &&
            (wanted == null || item.text.toLowerCase().contains(wanted)) &&
            (kind == null || item.kind == kind) &&
            // A button often holds the same text twice, one copy covered.
            seen.add(
              '${item.kind} ${item.rect.center.dx.round()} '
              '${item.rect.center.dy.round()} ${item.text}',
            ))
          item,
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

  /// Answers Flutter's clipboard calls here, and passes everything else on
  /// that channel to the system as usual. Code that uses the
  /// `super_clipboard` package (copying a picture) still reaches the real
  /// clipboard.
  void _useOwnClipboard() {
    const channel = 'flutter/platform';
    const codec = JSONMethodCodec();
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(channel, (message) async {
      final call = codec.decodeMethodCall(message);
      switch (call.method) {
        case 'Clipboard.setData':
          final text = (call.arguments as Map)['text'] as String? ?? '';
          _clipboard = text;
          copied.add(text);
          print('TRIOS_SMOKE copied: $text');
          return codec.encodeSuccessEnvelope(null);
        case 'Clipboard.getData':
          final text = _clipboard;
          return codec.encodeSuccessEnvelope(
            text == null ? null : {'text': text},
          );
        case 'Clipboard.hasStrings':
          return codec.encodeSuccessEnvelope({
            'value': _clipboard?.isNotEmpty ?? false,
          });
      }
      return messenger.delegate.send(channel, message);
    });
  }

  /// What TriOS copied since the last call.
  List<String> takeCopied() {
    final taken = [...copied];
    copied.clear();
    return taken;
  }

  /// What TriOS asked the system to open since the last call.
  List<String> takeOpened() {
    final taken = [...opened];
    opened.clear();
    return taken;
  }

  /// Errors TriOS threw and never caught, since the last call.
  List<String> takeUncaughtErrors() {
    final errors = [..._uncaught];
    _uncaught.clear();
    return errors;
  }

  // ---------------------------------------------------------------- window

  /// False while someone is meant to watch TriOS: the live command
  /// `window show=front` turns it off, and `show=back` turns it on again.
  bool keepWindowBehind = true;

  /// Puts the TriOS window behind the others and gives the keyboard back to
  /// the window that was in front, then keeps it there. It does that on a
  /// timer, so the test does not wait for it.

  Future<void> _keepWindowBehind() async {
    if (!Platform.isWindows) return;
    try {
      final window = await windowManager.getId();
      sendWindowBack(window);
      // For the whole run, not only the start. TriOS also comes forward
      // later by itself, for example when an install link arrives, and a
      // window that jumps in front of someone's work gets closed by hand.
      Timer.periodic(const Duration(milliseconds: 300), (timer) {
        if (keepWindowBehind) sendWindowBack(window);
      });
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

/// Stands in for the url_launcher plugin, so `launchUrl` records the link
/// where the real one would open the browser.
class _RecordingUrlLauncher extends UrlLauncherPlatform {
  _RecordingUrlLauncher(this.record);

  final void Function(String url) record;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    record(url);
    return true;
  }

  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => true;
}

/// The lines of a Flutter error report that say what went wrong and in
/// which widget.
String _whereItHappened(FlutterErrorDetails details) {
  final lines = details.toString().split('\n');
  final kept = <String>[];
  var afterMarker = 0;
  for (final raw in lines) {
    if (kept.length >= 10) break;
    final line = raw.trim();
    if (line.isEmpty) continue;
    final isMarker = line.contains('error-causing widget');
    // The two lines after the marker name the widget and its file and line.
    final wanted =
        kept.isEmpty || isMarker || afterMarker > 0 || line.contains('creator:');
    if (isMarker) {
      afterMarker = 2;
    } else if (afterMarker > 0) {
      afterMarker--;
    }
    if (wanted) {
      kept.add(line.length > 400 ? '${line.substring(0, 400)}...' : line);
    }
  }
  return kept.join('\n');
}
