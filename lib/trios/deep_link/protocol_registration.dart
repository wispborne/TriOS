import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:trios/trios/constants.dart';
import 'package:trios/trios/deep_link/deep_link_parser.dart';
import 'package:trios/utils/logging.dart';

/// Runs an external program, like [Process.run]. Swappable in tests.
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Outcome of [ProtocolRegistration.register].
class ProtocolRegistrationResult {
  /// Why registration failed, worded for the user. Null on success.
  final String? error;

  const ProtocolRegistrationResult.success() : error = null;

  const ProtocolRegistrationResult.failure(String this.error);

  bool get succeeded => error == null;

  @override
  String toString() => succeeded
      ? 'ProtocolRegistrationResult(success)'
      : 'ProtocolRegistrationResult(failure: $error)';
}

/// Registers or unregisters the `starsector-mod://` protocol handler
/// on the current platform.
///
/// - **Windows**: Writes/removes registry keys under HKCU\Software\Classes.
/// - **macOS**: Handled via Info.plist at build time (always registered).
/// - **Linux**: Copies/removes a .desktop file and runs xdg-mime
///   (see [LinuxProtocolRegistrar]).
class ProtocolRegistration {
  /// Registers the protocol handler on the current platform.
  ///
  /// Never throws. On failure, the result's [ProtocolRegistrationResult.error]
  /// says what went wrong, for showing to the user.
  static Future<ProtocolRegistrationResult> register() async {
    ProtocolRegistrationResult result;
    try {
      if (Platform.isWindows) {
        result = await _registerWindows();
      } else if (Platform.isLinux) {
        result = await LinuxProtocolRegistrar.forCurrentUser().register();
      } else {
        // macOS: registration is via Info.plist, no runtime action needed.
        result = const ProtocolRegistrationResult.success();
      }
    } catch (e) {
      result = ProtocolRegistrationResult.failure(e.toString());
    }

    if (result.succeeded) {
      Fimber.i('Protocol handler registered for $deepLinkScheme://');
    } else {
      Fimber.e('Failed to register protocol handler: ${result.error}');
    }
    return result;
  }

  /// Unregisters the protocol handler on the current platform.
  static Future<void> unregister() async {
    try {
      if (Platform.isWindows) {
        await _unregisterWindows();
      } else if (Platform.isLinux) {
        await LinuxProtocolRegistrar.forCurrentUser().unregister();
      }
      Fimber.i('Protocol handler unregistered for $deepLinkScheme://');
    } catch (e) {
      Fimber.e('Failed to unregister protocol handler', ex: e);
    }
  }

  /// Re-registers the handler if it is missing or points at a different
  /// TriOS executable, e.g. after the user moved the TriOS folder.
  static Future<void> ensureRegistered() async {
    if (await isRegistered()) return;
    Fimber.i('Protocol handler missing or points elsewhere, re-registering.');
    await register();
  }

  /// Checks if the protocol handler is registered and points at this
  /// TriOS executable.
  static Future<bool> isRegistered() async {
    try {
      if (Platform.isWindows) {
        return await _isRegisteredWindows();
      } else if (Platform.isMacOS) {
        // Always registered via Info.plist.
        return true;
      } else if (Platform.isLinux) {
        return await LinuxProtocolRegistrar.forCurrentUser().isRegistered();
      }
    } catch (e) {
      Fimber.w('Error checking protocol registration', ex: e);
    }
    return false;
  }

  /// Text shown when [register] fails.
  static String failureMessage(ProtocolRegistrationResult result) =>
      "${Constants.appName} could not be set up to open 'Install with "
      "${Constants.appName}' links.\n\n${result.error}";

  // ── Windows ──────────────────────────────────────────────────────────

  static String get _windowsCommand => '"${Platform.resolvedExecutable}" "%1"';

  static Future<ProtocolRegistrationResult> _registerWindows() async {
    final command = _windowsCommand;

    // Use reg.exe to write keys — avoids needing to import win32_registry
    // directly here (keeps this file platform-agnostic at the import level).
    final regPath = r'HKCU\Software\Classes\' + deepLinkScheme;

    final steps = [
      ['add', regPath, '/ve', '/d', 'URL:Starsector Mod Protocol', '/f'],
      ['add', regPath, '/v', 'URL Protocol', '/d', '', '/f'],
      ['add', '$regPath\\shell\\open\\command', '/ve', '/d', command, '/f'],
    ];
    // Exit codes are not checked here (unlike Linux); reg.exe is always
    // present and writing to HKCU does not need elevation.
    for (final args in steps) {
      await Process.run('reg', args);
    }
    return const ProtocolRegistrationResult.success();
  }

  static Future<void> _unregisterWindows() async {
    final regPath = r'HKCU\Software\Classes\' + deepLinkScheme;
    await Process.run('reg', ['delete', regPath, '/f']);
  }

  static Future<bool> _isRegisteredWindows() async {
    try {
      final result = await Process.run('reg', [
        'query',
        r'HKCU\Software\Classes\' + deepLinkScheme + r'\shell\open\command',
        '/ve',
      ]);
      if (result.exitCode != 0) return false;
      // Windows paths are case-insensitive.
      return result.stdout.toString().toLowerCase().contains(
        _windowsCommand.toLowerCase(),
      );
    } catch (_) {
      return false;
    }
  }
}

/// Linux packages that provide the programs used to register the handler,
/// named in the error when a program is missing. The names are the same on
/// Debian/Ubuntu, Fedora and Arch.
@visibleForTesting
const linuxPackageForProgram = {
  'xdg-mime': 'xdg-utils',
  'update-desktop-database': 'desktop-file-utils',
};

/// Runs one external program as part of registration.
///
/// Returns null if it ran and exited with code 0. Otherwise returns why it
/// failed, worded for the user: either the program could not be found (naming
/// the package that provides it, if known), or it exited with an error.
@visibleForTesting
Future<String?> runRegistrationStep(
  ProcessRunner run,
  String executable,
  List<String> arguments,
) async {
  final ProcessResult result;
  try {
    result = await run(executable, arguments);
  } on ProcessException catch (e) {
    Fimber.w('Could not run $executable: $e');
    final package = linuxPackageForProgram[executable];
    return package != null
        ? "The program '$executable' was not found. "
              "Install the '$package' package and try again."
        : "The program '$executable' was not found.";
  }

  if (result.exitCode == 0) return null;

  final stderr = result.stderr.toString().trim();
  final stdout = result.stdout.toString().trim();
  final output = stderr.isNotEmpty ? stderr : stdout;
  return "'$executable ${arguments.join(' ')}' failed "
      "(exit code ${result.exitCode})."
      "${output.isNotEmpty ? '\n$output' : ''}";
}

/// Linux registration: a `.desktop` file in the user's applications folder
/// that claims `x-scheme-handler/starsector-mod`, made the default with
/// `xdg-mime` and indexed with `update-desktop-database`.
class LinuxProtocolRegistrar {
  static const desktopFileName = 'trios-starsector-mod.desktop';

  final Directory applicationsDir;
  final String executablePath;
  final ProcessRunner run;

  LinuxProtocolRegistrar({
    required this.applicationsDir,
    required this.executablePath,
    this.run = Process.run,
  });

  factory LinuxProtocolRegistrar.forCurrentUser() => LinuxProtocolRegistrar(
    applicationsDir: Directory(
      '${Platform.environment['HOME']}/.local/share/applications',
    ),
    executablePath: Platform.resolvedExecutable,
  );

  File get desktopFile => File('${applicationsDir.path}/$desktopFileName');

  String get desktopEntry =>
      '''[Desktop Entry]
Name=TriOS
Exec="$executablePath" %u
Type=Application
MimeType=x-scheme-handler/$deepLinkScheme;
NoDisplay=true
''';

  /// Writes the desktop file and runs each program, stopping at the first
  /// failure. On failure the desktop file is removed again, so nothing is
  /// left half set up.
  Future<ProtocolRegistrationResult> register() async {
    try {
      if (!applicationsDir.existsSync()) {
        applicationsDir.createSync(recursive: true);
      }
      await desktopFile.writeAsString(desktopEntry);
    } catch (e) {
      return ProtocolRegistrationResult.failure(
        "Could not write '${desktopFile.path}'.\n$e",
      );
    }

    final steps = [
      [
        'xdg-mime',
        'default',
        desktopFileName,
        'x-scheme-handler/$deepLinkScheme',
      ],
      // Rebuild mimeinfo.cache so the desktop entry is discoverable as a
      // scheme handler. Without this, GNOME/GIO ignores the default
      // association above and clicking a link shows "No Apps Available".
      ['update-desktop-database', applicationsDir.path],
    ];
    for (final step in steps) {
      final error = await runRegistrationStep(run, step.first, step.sublist(1));
      if (error != null) {
        await _deleteDesktopFile();
        return ProtocolRegistrationResult.failure(error);
      }
    }
    return const ProtocolRegistrationResult.success();
  }

  Future<void> unregister() async {
    await _deleteDesktopFile();
    // Refresh the cache so the removed handler stops being advertised.
    final error = await runRegistrationStep(run, 'update-desktop-database', [
      applicationsDir.path,
    ]);
    if (error != null) {
      Fimber.w(
        'Could not refresh desktop database after unregistering: $error',
      );
    }
  }

  Future<bool> isRegistered() async {
    try {
      final result = await run('xdg-mime', [
        'query',
        'default',
        'x-scheme-handler/$deepLinkScheme',
      ]);
      final output = result.stdout.toString().trim();
      if (!output.contains('trios')) return false;
      return await desktopFile.exists() &&
          await desktopFile.readAsString() == desktopEntry;
    } catch (_) {
      return false;
    }
  }

  Future<void> _deleteDesktopFile() async {
    try {
      if (desktopFile.existsSync()) await desktopFile.delete();
    } catch (e) {
      Fimber.w('Could not delete ${desktopFile.path}: $e');
    }
  }
}
