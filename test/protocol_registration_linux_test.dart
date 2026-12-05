import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trios/trios/deep_link/protocol_registration.dart';

typedef FakeCall = List<String>;

/// Records every program run and answers from [responses], keyed by program
/// name. A program missing from [responses] exits with code 0 and no output.
/// A response of null means the program is not installed.
class FakeRunner {
  final Map<String, ProcessResult?> responses;
  final calls = <FakeCall>[];

  FakeRunner([this.responses = const {}]);

  Future<ProcessResult> call(String executable, List<String> arguments) async {
    calls.add([executable, ...arguments]);
    if (responses.containsKey(executable)) {
      final response = responses[executable];
      if (response == null) {
        throw ProcessException(executable, arguments, 'No such file', 2);
      }
      return response;
    }
    return ProcessResult(0, 0, '', '');
  }

  List<String> get programsRun => calls.map((c) => c.first).toList();
}

ProcessResult exited(int code, {String stdout = '', String stderr = ''}) =>
    ProcessResult(0, code, stdout, stderr);

void main() {
  group('runRegistrationStep', () {
    test('returns null when the program exits with code 0', () async {
      final error = await runRegistrationStep(FakeRunner().call, 'xdg-mime', [
        'default',
      ]);
      expect(error, isNull);
    });

    test('names xdg-utils when xdg-mime is missing', () async {
      final error = await runRegistrationStep(
        FakeRunner({'xdg-mime': null}).call,
        'xdg-mime',
        ['default'],
      );
      expect(error, contains("'xdg-mime' was not found"));
      expect(error, contains("'xdg-utils'"));
    });

    test(
      'names desktop-file-utils when update-desktop-database is missing',
      () async {
        final error = await runRegistrationStep(
          FakeRunner({'update-desktop-database': null}).call,
          'update-desktop-database',
          ['/x'],
        );
        expect(error, contains("'update-desktop-database' was not found"));
        expect(error, contains("'desktop-file-utils'"));
      },
    );

    test('names no package for a program it does not know', () async {
      final error = await runRegistrationStep(
        FakeRunner({'foo': null}).call,
        'foo',
        [],
      );
      expect(error, "The program 'foo' was not found.");
    });

    test('reports the exit code and error output on failure', () async {
      final error = await runRegistrationStep(
        FakeRunner({'xdg-mime': exited(3, stderr: 'bad mime type\n')}).call,
        'xdg-mime',
        ['default', 'a.desktop'],
      );
      expect(error, contains("'xdg-mime default a.desktop' failed"));
      expect(error, contains('exit code 3'));
      expect(error, endsWith('\nbad mime type'));
    });

    test('falls back to standard output when error output is empty', () async {
      final error = await runRegistrationStep(
        FakeRunner({'xdg-mime': exited(1, stdout: 'some output')}).call,
        'xdg-mime',
        [],
      );
      expect(error, endsWith('\nsome output'));
    });

    test('omits the output line when the program printed nothing', () async {
      final error = await runRegistrationStep(
        FakeRunner({'xdg-mime': exited(1)}).call,
        'xdg-mime',
        [],
      );
      expect(error, "'xdg-mime ' failed (exit code 1).");
    });
  });

  group('LinuxProtocolRegistrar', () {
    late Directory tempDir;
    late Directory applicationsDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('trios_protocol_test');
      // Not created yet: register() must create it.
      applicationsDir = Directory('${tempDir.path}/share/applications');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    LinuxProtocolRegistrar registrar(FakeRunner runner) =>
        LinuxProtocolRegistrar(
          applicationsDir: applicationsDir,
          executablePath: '/opt/My Games/TriOS/TriOS',
          run: runner.call,
        );

    test('writes the desktop file and runs both programs in order', () async {
      final runner = FakeRunner();
      final r = registrar(runner);

      final result = await r.register();

      expect(result.succeeded, isTrue);
      expect(result.error, isNull);
      expect(r.desktopFile.readAsStringSync(), r.desktopEntry);
      expect(r.desktopEntry, contains('Exec="/opt/My Games/TriOS/TriOS" %u'));
      expect(
        r.desktopEntry,
        contains('MimeType=x-scheme-handler/starsector-mod;'),
      );
      expect(runner.calls, [
        [
          'xdg-mime',
          'default',
          LinuxProtocolRegistrar.desktopFileName,
          'x-scheme-handler/starsector-mod',
        ],
        ['update-desktop-database', applicationsDir.path],
      ]);
    });

    test('fails and cleans up when xdg-mime is missing', () async {
      final runner = FakeRunner({'xdg-mime': null});
      final r = registrar(runner);

      final result = await r.register();

      expect(result.succeeded, isFalse);
      expect(result.error, contains("'xdg-utils'"));
      expect(r.desktopFile.existsSync(), isFalse);
      // Stops at the first failure.
      expect(runner.programsRun, ['xdg-mime']);
    });

    test('fails when xdg-mime exits with an error', () async {
      final runner = FakeRunner({
        'xdg-mime': exited(4, stderr: 'xdg-mime: no method available'),
      });
      final r = registrar(runner);

      final result = await r.register();

      expect(result.succeeded, isFalse);
      expect(result.error, contains('exit code 4'));
      expect(result.error, contains('no method available'));
      expect(r.desktopFile.existsSync(), isFalse);
      expect(runner.programsRun, ['xdg-mime']);
    });

    test(
      'fails and cleans up when update-desktop-database is missing',
      () async {
        final runner = FakeRunner({'update-desktop-database': null});
        final r = registrar(runner);

        final result = await r.register();

        expect(result.succeeded, isFalse);
        expect(result.error, contains("'desktop-file-utils'"));
        expect(r.desktopFile.existsSync(), isFalse);
        expect(runner.programsRun, ['xdg-mime', 'update-desktop-database']);
      },
    );

    test(
      'fails without running anything if the file cannot be written',
      () async {
        // A plain file where the applications folder should be.
        applicationsDir.parent.createSync(recursive: true);
        File(applicationsDir.path).writeAsStringSync('not a folder');
        final runner = FakeRunner();

        final result = await registrar(runner).register();

        expect(result.succeeded, isFalse);
        expect(result.error, startsWith('Could not write'));
        expect(runner.calls, isEmpty);
      },
    );

    test('isRegistered is true after a successful register', () async {
      final runner = FakeRunner({
        'xdg-mime': exited(
          0,
          stdout: '${LinuxProtocolRegistrar.desktopFileName}\n',
        ),
      });
      final r = registrar(runner);
      await r.register();

      expect(await r.isRegistered(), isTrue);
    });

    test('isRegistered is false when another program is the default', () async {
      final runner = FakeRunner({
        'xdg-mime': exited(0, stdout: 'firefox.desktop\n'),
      });
      final r = registrar(runner);
      await r.register();

      expect(await r.isRegistered(), isFalse);
    });

    test('isRegistered is false when TriOS was moved', () async {
      final runner = FakeRunner({
        'xdg-mime': exited(
          0,
          stdout: '${LinuxProtocolRegistrar.desktopFileName}\n',
        ),
      });
      await registrar(runner).register();

      final moved = LinuxProtocolRegistrar(
        applicationsDir: applicationsDir,
        executablePath: '/home/me/TriOS-new/TriOS',
        run: runner.call,
      );
      expect(await moved.isRegistered(), isFalse);
    });

    test('isRegistered is false when xdg-mime is missing', () async {
      final r = registrar(FakeRunner({'xdg-mime': null}));
      expect(await r.isRegistered(), isFalse);
    });

    test(
      'unregister removes the file even if the database tool is missing',
      () async {
        final r = registrar(FakeRunner());
        await r.register();
        expect(r.desktopFile.existsSync(), isTrue);

        final missingTool = LinuxProtocolRegistrar(
          applicationsDir: applicationsDir,
          executablePath: r.executablePath,
          run: FakeRunner({'update-desktop-database': null}).call,
        );
        await missingTool.unregister();

        expect(r.desktopFile.existsSync(), isFalse);
      },
    );
  });

  test('failureMessage includes the reason', () {
    const result = ProtocolRegistrationResult.failure('Reason here.');
    expect(
      ProtocolRegistration.failureMessage(result),
      endsWith('\n\nReason here.'),
    );
  });
}
