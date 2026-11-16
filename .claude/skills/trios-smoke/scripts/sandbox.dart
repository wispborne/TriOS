// Builds and removes the sandbox a TriOS smoke run uses.
//
//   dart sandbox.dart create  <sandbox> --game <game folder> [options]
//   dart sandbox.dart destroy <sandbox>
//
// Options for create:
//   --mod <id or folder>      copy this mod from the game's mods folder and enable it
//   --mod-off <id or folder>  copy it without enabling it
//   --window <W>x<H>          window size (default 1400x900)
//   --set <key>=<value>       one TriOS setting, value as JSON (--set debugMode=true)
//
// The sandbox:
//   data/   TriOS's settings, caches and log (TRIOS_DATA_DIR)
//   game/   a stand-in game folder: links to the real game's big read-only
//           folders, copies of everything TriOS can write to
//   out/    pictures and results
//
// Uses only the Dart SDK, so it runs without `pub get`.

import 'dart:convert';
import 'dart:io';

const marker = '.trios-smoke-sandbox';
const junctionList = 'junctions.txt';

/// Folders in the game folder that become real folders in the sandbox, so
/// their files are copies. Everything else in the game folder is a link.
/// Paths are lower case with forward slashes.
const realFolders = {
  'starsector-core',
  'starsector-core/data',
  // TriOS touches rules.csv here when rules hot reload is on.
  'starsector-core/data/campaign',
};

/// Folders copied whole. TriOS edits settings.json in this one.
const copiedFolders = {'starsector-core/data/config'};

/// Left out. The sandbox gets empty ones of its own.
const skippedAtRoot = {'mods', 'saves', 'screenshots'};

void main(List<String> args) {
  if (args.length < 2 || !{'create', 'destroy'}.contains(args[0])) {
    stderr.writeln(
      'usage: dart sandbox.dart create <sandbox> --game <game folder> '
      '[--mod <id>]... [--mod-off <id>]... [--window WxH] [--set key=value]...\n'
      '       dart sandbox.dart destroy <sandbox>',
    );
    exit(64);
  }
  final sandbox = Directory(args[1]).absolute;
  try {
    if (args[0] == 'create') {
      create(sandbox, args.sublist(2));
    } else {
      destroy(sandbox);
    }
  } on _Stop catch (stop) {
    stderr.writeln('sandbox: ${stop.message}');
    exit(1);
  }
}

class _Stop implements Exception {
  final String message;
  _Stop(this.message);
}

// ------------------------------------------------------------------- create

void create(Directory sandbox, List<String> options) {
  String? gamePath;
  final mods = <String>[];
  final modsOff = <String>[];
  var window = '1400x900';
  final overrides = <String, Object?>{};

  for (var i = 0; i < options.length; i++) {
    String value() {
      if (i + 1 >= options.length) throw _Stop('${options[i]} needs a value');
      return options[++i];
    }

    switch (options[i]) {
      case '--game':
        gamePath = value();
      case '--mod':
        mods.add(value());
      case '--mod-off':
        modsOff.add(value());
      case '--window':
        window = value();
      case '--set':
        final pair = value();
        final split = pair.indexOf('=');
        if (split < 1) throw _Stop('--set needs key=value, got "$pair"');
        final raw = pair.substring(split + 1);
        Object? parsed;
        try {
          parsed = jsonDecode(raw);
        } catch (_) {
          parsed = raw;
        }
        overrides[pair.substring(0, split)] = parsed;
      default:
        throw _Stop('unknown option ${options[i]}');
    }
  }

  gamePath ??= Platform.environment['TRIOS_SMOKE_GAME'];
  if (gamePath == null || gamePath.isEmpty) {
    throw _Stop('pass --game <game folder> or set TRIOS_SMOKE_GAME');
  }
  final game = Directory(gamePath).absolute;
  final core = Directory(_join(game.path, 'starsector-core'));
  if (!core.existsSync()) {
    throw _Stop(
      '${game.path} has no starsector-core folder. Only the Windows game '
      'layout is supported so far.',
    );
  }
  _refuseRiskyPlace(sandbox, game);

  if (sandbox.existsSync()) {
    if (!File(_join(sandbox.path, marker)).existsSync()) {
      throw _Stop(
        '${sandbox.path} exists and is not a sandbox. Pick a new folder.',
      );
    }
    destroy(sandbox);
  }
  sandbox.createSync(recursive: true);
  File(_join(sandbox.path, marker)).writeAsStringSync('TriOS smoke sandbox\n');
  final junctions = File(_join(sandbox.path, junctionList))
    ..writeAsStringSync('');

  final standIn = Directory(_join(sandbox.path, 'game'));
  _stage(game, standIn, '', junctions);

  final modsDir = Directory(_join(standIn.path, 'mods'))..createSync();
  Directory(_join(standIn.path, 'saves')).createSync();
  final enabledIds = <String>[];
  for (final name in [...mods, ...modsOff]) {
    final source = _findMod(game, name);
    final target = Directory(_join(modsDir.path, _name(source.path)));
    _copyTree(source, target);
    final id = _modId(source);
    if (mods.contains(name) && id != null) enabledIds.add(id);
    stdout.writeln('mod: ${_name(source.path)}${id == null ? '' : ' ($id)'}');
  }
  File(
    _join(modsDir.path, 'enabled_mods.json'),
  ).writeAsStringSync(jsonEncode({'enabledMods': enabledIds}));

  final data = Directory(_join(sandbox.path, 'data'))..createSync();
  File(_join(data.path, marker)).writeAsStringSync('TriOS smoke sandbox\n');
  Directory(_join(sandbox.path, 'out')).createSync();

  final size = window.toLowerCase().split('x');
  if (size.length != 2 ||
      double.tryParse(size[0]) == null ||
      double.tryParse(size[1]) == null) {
    throw _Stop('--window needs WIDTHxHEIGHT, got "$window"');
  }
  final settings = <String, Object?>{
    'gameDir': standIn.path,
    // False, not missing: missing opens the first-run dialog, and true
    // would send crash reports from test runs.
    'allowCrashReporting': false,
    // False, not missing or true: true makes TriOS point the
    // starsector-mod:// link handler in the registry at the test build.
    'deepLinkProtocolRegistered': false,
    'showChangelogNextLaunch': false,
    // Otherwise a real game running on this PC changes what TriOS allows.
    'checkIfGameIsRunning': false,
    'windowXPos': 40.0,
    'windowYPos': 40.0,
    'windowWidth': double.parse(size[0]),
    'windowHeight': double.parse(size[1]),
    'isMaximized': false,
    ...overrides,
  };
  File(
    _join(data.path, 'trios_settings-v1.json'),
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(settings));

  stdout.writeln('sandbox: ${sandbox.path}');
  stdout.writeln('data:    ${data.path}');
  stdout.writeln('game:    ${standIn.path}');
}

/// A sandbox inside the real game or the real TriOS data folder could end
/// with real files being deleted when the sandbox is.
void _refuseRiskyPlace(Directory sandbox, Directory game) {
  final place = _norm(sandbox.path);
  final risky = <String>[_norm(game.path)];
  final appData = Platform.environment['APPDATA'];
  if (appData != null) risky.add(_norm(_join(appData, 'org.wisp')));
  for (final folder in risky) {
    if (place == folder || place.startsWith('$folder/')) {
      throw _Stop('${sandbox.path} is inside $folder. Pick another place.');
    }
    if (folder.startsWith('$place/')) {
      throw _Stop('${sandbox.path} contains $folder. Pick another place.');
    }
  }
}

/// Copies files and links folders from [source] into [target], except the
/// folders named at the top of this file.
void _stage(Directory source, Directory target, String relative, File log) {
  target.createSync(recursive: true);
  for (final entity in source.listSync(followLinks: false)) {
    final name = _name(entity.path);
    final rel = (relative.isEmpty ? name : '$relative/$name').toLowerCase();
    final to = _join(target.path, name);
    final type = FileSystemEntity.typeSync(entity.path);
    if (type == FileSystemEntityType.file) {
      File(entity.path).copySync(to);
    } else if (type == FileSystemEntityType.directory) {
      if (relative.isEmpty && skippedAtRoot.contains(rel)) continue;
      if (realFolders.contains(rel)) {
        _stage(Directory(entity.path), Directory(to), rel, log);
      } else if (copiedFolders.contains(rel)) {
        _copyTree(Directory(entity.path), Directory(to));
      } else {
        _link(to, entity.path, log);
      }
    }
  }
}

void _link(String link, String target, File log) {
  if (Platform.isWindows) {
    final result = Process.runSync('cmd', ['/c', 'mklink', '/J', link, target]);
    if (result.exitCode != 0) {
      throw _Stop('could not link $link: ${result.stderr}${result.stdout}');
    }
  } else {
    Link(link).createSync(target);
  }
  log.writeAsStringSync('$link\n', mode: FileMode.append);
}

void _copyTree(Directory source, Directory target) {
  target.createSync(recursive: true);
  for (final entity in source.listSync(followLinks: false)) {
    final to = _join(target.path, _name(entity.path));
    final type = FileSystemEntity.typeSync(entity.path);
    if (type == FileSystemEntityType.file) {
      File(entity.path).copySync(to);
    } else if (type == FileSystemEntityType.directory) {
      _copyTree(Directory(entity.path), Directory(to));
    }
  }
}

/// A mod in the real mods folder, by folder name or by mod id. With several
/// versions of one id, the last folder name in sorted order wins.
Directory _findMod(Directory game, String name) {
  final asPath = Directory(name);
  if (asPath.isAbsolute && asPath.existsSync()) return asPath;
  final modsDir = Directory(_join(game.path, 'mods'));
  final byName = Directory(_join(modsDir.path, name));
  if (byName.existsSync()) return byName;
  final matches = <Directory>[
    for (final entity in modsDir.listSync())
      if (entity is Directory && _modId(entity) == name) entity,
  ]..sort((a, b) => a.path.compareTo(b.path));
  if (matches.isEmpty) {
    throw _Stop('no mod with folder name or id "$name" in ${modsDir.path}');
  }
  return matches.last;
}

String? _modId(Directory mod) {
  final info = File(_join(mod.path, 'mod_info.json'));
  if (!info.existsSync()) return null;
  final text = utf8.decode(info.readAsBytesSync(), allowMalformed: true);
  return RegExp(r'"id"\s*:\s*"([^"]+)"').firstMatch(text)?.group(1);
}

// ------------------------------------------------------------------ destroy

void destroy(Directory sandbox) {
  if (!sandbox.existsSync()) return;
  if (!File(_join(sandbox.path, marker)).existsSync()) {
    throw _Stop('${sandbox.path} is not a sandbox ($marker is missing).');
  }
  // Links first, each on its own, so nothing is ever deleted through one.
  final log = File(_join(sandbox.path, junctionList));
  if (log.existsSync()) {
    for (final link in log.readAsLinesSync()) {
      if (link.trim().isNotEmpty) _unlink(link.trim());
    }
  }
  // Then make sure none is left before deleting the rest.
  final left = <String>[];
  _findLinks(sandbox, left);
  for (final link in left) {
    _unlink(link);
  }
  left.clear();
  _findLinks(sandbox, left);
  if (left.isNotEmpty) {
    throw _Stop(
      'could not remove these links, so nothing was deleted:\n'
      '${left.join('\n')}',
    );
  }
  sandbox.deleteSync(recursive: true);
  stdout.writeln('removed ${sandbox.path}');
}

void _unlink(String link) {
  if (FileSystemEntity.typeSync(link, followLinks: false) ==
      FileSystemEntityType.notFound) {
    return;
  }
  if (Platform.isWindows) {
    // rmdir without /s removes a junction and leaves what it points at.
    Process.runSync('cmd', ['/c', 'rmdir', link]);
  } else {
    Link(link).deleteSync();
  }
}

void _findLinks(Directory folder, List<String> found) {
  for (final entity in folder.listSync(followLinks: false)) {
    if (FileSystemEntity.isLinkSync(entity.path)) {
      found.add(entity.path);
    } else if (FileSystemEntity.typeSync(entity.path, followLinks: false) ==
        FileSystemEntityType.directory) {
      _findLinks(Directory(entity.path), found);
    }
  }
}

// ------------------------------------------------------------------ helpers

String _join(String a, String b) =>
    a.endsWith(Platform.pathSeparator) ? '$a$b' : '$a${Platform.pathSeparator}$b';

String _name(String path) {
  final clean = path.replaceAll('\\', '/');
  return clean.substring(clean.lastIndexOf('/') + 1);
}

String _norm(String path) {
  var clean = path.replaceAll('\\', '/').toLowerCase();
  while (clean.endsWith('/')) {
    clean = clean.substring(0, clean.length - 1);
  }
  return clean;
}
