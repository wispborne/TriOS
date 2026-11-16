// The live session of the trios-smoke skill: TriOS stays open in the sandbox
// and does one command at a time, sent over HTTP on this machine only.
// `smoke.sh do <sandbox> help` lists the commands.
//
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:trios/trios/navigation.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:window_manager/window_manager.dart';

import 'smoke.dart';

final _help = '''
Commands. Send with: smoke.sh do <sandbox> <command> [key=value]...

Looking
  screen [covered=0]         list the texts, tooltips (tip), text boxes (field) and failed parts of the page (error) on screen with their positions
         [in=<x1>,<y1>,<x2>,<y2>]  only that part of the window
         [has=<part of a text>]    only items containing it
         [kind=text|tip|field|error]
  shot name=<name>           save a picture to out/<name>.png
  errors                     errors TriOS logged or threw since the last time you asked
  copied                     texts TriOS copied since the last time you asked (TriOS has a clipboard of its own here; yours is left alone)
  opened                     links and folders TriOS asked the system to open since the last time you asked (they are recorded, never opened)
  log [lines=40]             the end of the TriOS log
  settings [key=<name>]      the TriOS settings as they are now, or the ones whose name contains <name>

Acting. Say what to act on with ONE of:
    text=<exact text>  has=<part of a text>  tip=<part of a tooltip>
    type=<widget class name>  field=<number of the text box, from 0>  at=<x>,<y>
  and n=<number> when several match (0 is the first, matches nothing covers come first).
  tap ... [shift=1]          left click, with Shift held when shift=1
  rtap ...                   right click
  dtap ...                   double click
  hover ... [ms=700]         rest the mouse on it, for tooltips
  type ... value=<text>      replace the text in a text box. field=<n> counts the boxes as `screen kind=field covered=0` lists them; at=<x>,<y> takes the box at that point
  scroll ... dy=<pixels>     turn the mouse wheel; positive is down
  drag ... by=<dx>,<dy>      press, move, release
  key name=<key>             Enter also submits a one-line text box. escape, enter, tab, backspace, delete, space, arrows (arrowDown...), f1-f12, or one letter or digit

Other
  tab name=<tool>            open a tab: ${TriOSTools.values.map((t) => t.name).join(' ')}
  wait ms=<milliseconds>     let TriOS run
  waitfor ... [timeout=20]   wait until something matching is on screen (seconds)
  waitgone ... [timeout=20]  wait until nothing matches
  window size=<W>x<H>        resize the TriOS window
  window show=front|back     bring the window forward to watch, or send it back
  quit                       close TriOS and end the session

Several at once: smoke.sh run <sandbox> <command> [key=value]... -- <command> ...
  They run in order and stop at the first that fails. One call for a whole
  run of clicks and looks is much quicker than one call each.

Every acting command answers "ok" or says what went wrong. "ok, but ..." means it clicked and you should check where: several things matched, or something covers the target. Act, then look.''';

/// Serves commands until `quit` arrives or nothing has been asked for
/// [idleLimit].
Future<void> serveLiveCommands(
  Smoke s, {
  Duration idleLimit = const Duration(minutes: 30),
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final info = File(p.join(s.outDir.path, 'live.json'));
  info.writeAsStringSync(
    jsonEncode({'port': server.port, 'pid': pid, 'started': '${DateTime.now()}'}),
  );
  print('TRIOS_SMOKE live session on port ${server.port}');

  final done = Completer<void>();
  var lastCommand = DateTime.now();
  final idleTimer = Timer.periodic(const Duration(seconds: 30), (_) {
    if (DateTime.now().difference(lastCommand) > idleLimit &&
        !done.isCompleted) {
      print('TRIOS_SMOKE live session idle for $idleLimit, closing');
      done.complete();
    }
  });

  // One command at a time, in the order they arrive.
  Future<void> queue = Future.value();
  server.listen((request) {
    queue = queue.then((_) async {
      lastCommand = DateTime.now();
      final command = request.uri.pathSegments.isEmpty
          ? 'help'
          : request.uri.pathSegments.first;
      final answer = command == 'batch'
          ? await _runSeveral(s, request.uri.queryParameters)
          : await _answer(s, command, request.uri.queryParameters);
      request.response.headers.contentType = ContentType(
        'text',
        'plain',
        charset: 'utf-8',
      );
      request.response.write(answer);
      await request.response.close();
      if (command == 'quit' && !done.isCompleted) done.complete();
    });
  });

  await done.future;
  idleTimer.cancel();
  await server.close(force: true);
  // live.json stays until TriOS has closed: smoke.sh removes it then, and
  // until then it tells smoke.sh that the program is still in use.
}

/// One command's answer. A failure is an answer too, starting "FAILED".
Future<String> _answer(Smoke s, String command, Map<String, String> a) async {
  try {
    return await _run(s, command, a);
  } catch (e) {
    // The list of what is on screen is long, and `screen` gives it.
    var why = '$e';
    final list = why.indexOf(' On screen, not counting');
    if (list > 0) why = '${why.substring(0, list)} Look with: screen';
    return 'FAILED: $why';
  }
}

/// Runs the commands of one `smoke.sh run`, in order, and stops at the first
/// that fails. Each arrives as `<number>._=<command>` plus
/// `<number>.<key>=<value>` for what it takes.
Future<String> _runSeveral(Smoke s, Map<String, String> query) async {
  final commands = <int, Map<String, String>>{};
  for (final entry in query.entries) {
    final dot = entry.key.indexOf('.');
    final number = dot < 0 ? null : int.tryParse(entry.key.substring(0, dot));
    if (number == null) continue;
    commands.putIfAbsent(number, () => {})[entry.key.substring(dot + 1)] =
        entry.value;
  }
  final order = commands.keys.toList()..sort();
  final answers = <String>[];
  for (final number in order) {
    final a = commands[number]!;
    final command = a.remove('_') ?? '';
    final shown = [
      command,
      for (final entry in a.entries) '${entry.key}=${entry.value}',
    ].join(' ');
    final answer = await _answer(s, command, a);
    answers.add('> $shown\n$answer');
    if (answer.startsWith('FAILED')) {
      final left = order.length - order.indexOf(number) - 1;
      if (left > 0) answers.add('FAILED: stopped there, $left not run.');
      break;
    }
  }
  return answers.join('\n');
}

Future<String> _run(Smoke s, String command, Map<String, String> a) async {
  switch (command) {
    case 'help':
      return _help;
    case 'quit':
      return 'closing';

    case 'screen':
      Rect? within;
      if (a['in'] case final area?) {
        final n = area.split(',').map((v) => double.tryParse(v.trim())).toList();
        if (n.length != 4 || n.contains(null)) {
          throw 'in needs four numbers, like in=0,100,700,500';
        }
        within = Rect.fromLTRB(n[0]!, n[1]!, n[2]!, n[3]!);
      }
      return s.describeScreen(
        coveredToo: a['covered'] != '0',
        within: within,
        has: a['has'],
        kind: a['kind'],
      );
    case 'settings':
      final all = s.read(appSettings).toMap();
      final part = a['key']?.toLowerCase();
      final lines = [
        for (final entry in all.entries)
          if (part == null || entry.key.toLowerCase().contains(part))
            '${entry.key}: ${jsonEncode(entry.value)}',
      ];
      return lines.isEmpty ? 'no setting has "$part" in its name' : lines.join('\n');
    case 'shot':
      final file = await s.shot(a['name'] ?? 'shot');
      return file.path;
    case 'errors':
      final errors = s.takeNewLogErrors();
      final uncaught = s.takeUncaughtErrors();
      final details = s.takeErrorDetails();
      if (errors.isEmpty && uncaught.isEmpty) return 'no new errors';
      return [
        for (final e in errors) 'LOGGED: $e',
        for (final e in uncaught) 'UNCAUGHT: $e',
        for (final e in details) 'WHERE: $e',
      ].join('\n\n');
    case 'opened':
      final opened = s.takeOpened();
      return opened.isEmpty ? 'nothing opened' : opened.join('\n');
    case 'copied':
      final copied = s.takeCopied();
      return copied.isEmpty ? 'nothing copied' : copied.join('\n');
    case 'log':
      final lines = s.logFile.existsSync()
          ? const LineSplitter().convert(
              utf8.decode(s.logFile.readAsBytesSync(), allowMalformed: true),
            )
          : const <String>[];
      final count = int.tryParse(a['lines'] ?? '') ?? 40;
      return lines.skip(lines.length > count ? lines.length - count : 0).join('\n');

    case 'tap':
      final note = _targetNote(s, a);
      await s.clickAt(_where(s, a), shift: a['shift'] == '1');
      return 'ok$note';
    case 'rtap':
      final note = _targetNote(s, a);
      await s.clickAt(_where(s, a), buttons: kSecondaryButton);
      return 'ok$note';
    case 'dtap':
      final note = _targetNote(s, a);
      await s.doubleClickAt(_where(s, a));
      return 'ok$note';
    case 'hover':
      final note = _targetNote(s, a);
      final at = _where(s, a);
      await s.moveMouse(at + const Offset(3, 3));
      await s.moveMouse(at);
      await s.wait(Duration(milliseconds: int.tryParse(a['ms'] ?? '') ?? 700));
      return 'ok$note';
    case 'type':
      final value = a['value'] ?? '';
      if (a['at'] case final at?) {
        await s.enterTextAt(_point(at, 'at'), value);
        return 'ok';
      }
      final field = a.containsKey('field') || !_hasTarget(a)
          ? s.fields
          : _finder(s, a);
      await s.enterText(
        field,
        value,
        index: int.tryParse(a['field'] ?? a['n'] ?? '') ?? 0,
      );
      return 'ok';
    case 'scroll':
      await s.scrollAt(_where(s, a), double.tryParse(a['dy'] ?? '') ?? 300);
      return 'ok';
    case 'drag':
      await s.dragFrom(_where(s, a), _point(a['by'], 'by'));
      return 'ok';
    case 'key':
      await s.pressKey(_key(a['name'] ?? ''));
      return 'ok';

    case 'tab':
      final name = a['name'] ?? '';
      final tool = TriOSTools.values.where((t) => t.name == name).firstOrNull;
      if (tool == null) {
        return 'FAILED: no tab named "$name". Tabs: '
            '${TriOSTools.values.map((t) => t.name).join(' ')}';
      }
      await s.openTab(tool);
      return 'ok';
    case 'wait':
      await s.wait(Duration(milliseconds: int.tryParse(a['ms'] ?? '') ?? 1000));
      return 'ok';
    case 'waitfor':
      await s.waitFor(_finder(s, a), timeout: _timeout(a));
      return 'ok';
    case 'waitgone':
      await s.waitGone(_finder(s, a), timeout: _timeout(a));
      return 'ok';
    case 'window':
      if (a['size'] case final size?) {
        final at = _point(size.toLowerCase().replaceAll('x', ','), 'size');
        await windowManager.setSize(Size(at.dx, at.dy));
      }
      if (a['show'] == 'front') {
        s.keepWindowBehind = false;
        await windowManager.show();
      } else if (a['show'] == 'back' && Platform.isWindows) {
        s.keepWindowBehind = true;
        s.sendWindowBack(await windowManager.getId());
      }
      await s.wait(const Duration(milliseconds: 500));
      return 'ok';

    default:
      return 'FAILED: no command "$command".\n\n$_help';
  }
}

const _targetKeys = ['text', 'has', 'tip', 'type', 'at'];

bool _hasTarget(Map<String, String> a) => _targetKeys.any(a.containsKey);

Finder _finder(Smoke s, Map<String, String> a) {
  if (a['text'] case final text?) return s.text(text);
  if (a['has'] case final part?) return s.textHas(part);
  if (a['tip'] case final tip?) return s.tip(tip);
  if (a['type'] case final type?) return s.type(type);
  if (a.containsKey('field')) return s.fields;
  throw 'Say what to act on: text=, has=, tip=, type=, field= or at=x,y.';
}

/// A warning to add to "ok" when the click may not have gone where the
/// caller meant. Empty when the target is clear.
String _targetNote(Smoke s, Map<String, String> a) {
  if (a.containsKey('at')) return '';
  final finder = _finder(s, a);
  final count = s.countMatches(finder);
  if (count.total == 0) return '';
  final picked = a.containsKey('n') || a.containsKey('field');
  final index = int.tryParse(a['field'] ?? a['n'] ?? '') ?? 0;
  if (!s.isReachable(finder, index: index)) {
    return ', but something covers it, so the click landed on what is on '
        'top. Look with: screen covered=0';
  }
  if (count.reachable > 1 && !picked) {
    return ', but ${count.reachable} things match and this acted on the '
        'first. Pick one with n=<number>, or list them with screen has= '
        'or kind=tip.';
  }
  return '';
}

Offset _where(Smoke s, Map<String, String> a) {
  if (a['at'] case final at?) return _point(at, 'at');
  final index = int.tryParse(a['field'] ?? a['n'] ?? '') ?? 0;
  return s.centerOf(_finder(s, a), index: index);
}

Offset _point(String? value, String name) {
  final parts = (value ?? '').split(',');
  final x = parts.length == 2 ? double.tryParse(parts[0].trim()) : null;
  final y = parts.length == 2 ? double.tryParse(parts[1].trim()) : null;
  if (x == null || y == null) throw '$name needs two numbers, like $name=120,45';
  return Offset(x, y);
}

Duration _timeout(Map<String, String> a) =>
    Duration(seconds: int.tryParse(a['timeout'] ?? '') ?? 20);

LogicalKeyboardKey _key(String name) {
  const named = {
    'escape': LogicalKeyboardKey.escape,
    'esc': LogicalKeyboardKey.escape,
    'enter': LogicalKeyboardKey.enter,
    'tab': LogicalKeyboardKey.tab,
    'backspace': LogicalKeyboardKey.backspace,
    'slash': LogicalKeyboardKey.slash,
    'delete': LogicalKeyboardKey.delete,
    'space': LogicalKeyboardKey.space,
    'arrowup': LogicalKeyboardKey.arrowUp,
    'arrowdown': LogicalKeyboardKey.arrowDown,
    'arrowleft': LogicalKeyboardKey.arrowLeft,
    'arrowright': LogicalKeyboardKey.arrowRight,
    'home': LogicalKeyboardKey.home,
    'end': LogicalKeyboardKey.end,
    'pageup': LogicalKeyboardKey.pageUp,
    'pagedown': LogicalKeyboardKey.pageDown,
    'f1': LogicalKeyboardKey.f1,
    'f2': LogicalKeyboardKey.f2,
    'f3': LogicalKeyboardKey.f3,
    'f4': LogicalKeyboardKey.f4,
    'f5': LogicalKeyboardKey.f5,
    'f6': LogicalKeyboardKey.f6,
    'f7': LogicalKeyboardKey.f7,
    'f8': LogicalKeyboardKey.f8,
    'f9': LogicalKeyboardKey.f9,
    'f10': LogicalKeyboardKey.f10,
    'f11': LogicalKeyboardKey.f11,
    'f12': LogicalKeyboardKey.f12,
  };
  final lower = name.toLowerCase();
  final key = named[lower];
  if (key != null) return key;
  if (lower.length == 1) {
    final found = LogicalKeyboardKey.findKeyByKeyId(lower.codeUnitAt(0));
    if (found != null) return found;
  }
  throw 'No key named "$name". See help.';
}
