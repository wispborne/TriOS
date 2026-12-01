import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trios/trios/drag_drop_handler.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('trios_drag_drop_test');
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  group('isModInstallDrop', () {
    test('a mod archive installs mods', () {
      final archive = File('${tempDir.path}/SomeMod.zip')..createSync();
      expect(isModInstallDrop([archive], []), isTrue);
    });

    test('archive extensions are matched without regard to case', () {
      final archive = File('${tempDir.path}/SomeMod.7Z')..createSync();
      expect(isModInstallDrop([archive], []), isTrue);
    });

    test('a folder installs mods', () {
      // Dropped folders arrive as File objects, so test it that way.
      final folder = Directory('${tempDir.path}/SomeMod')..createSync();
      expect(isModInstallDrop([File(folder.path)], []), isTrue);
    });

    test('a web link installs mods', () {
      expect(
        isModInstallDrop([], [Uri.parse('https://example.com/mod.zip')]),
        isTrue,
      );
    });

    test('a log file does not install mods', () {
      final log = File('${tempDir.path}/starsector.log')..createSync();
      expect(isModInstallDrop([log], []), isFalse);
    });

    test('a log file dropped with an archive installs mods', () {
      final log = File('${tempDir.path}/starsector.log')..createSync();
      final archive = File('${tempDir.path}/SomeMod.rar')..createSync();
      expect(isModInstallDrop([log, archive], []), isTrue);
    });

    test('an empty drop does not install mods', () {
      expect(isModInstallDrop([], []), isFalse);
    });
  });
}
