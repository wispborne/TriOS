import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:trios/widgets/safe_resize_image.dart';

void main() {
  testWidgets('very wide images keep a non-zero thumbnail height', (
    tester,
  ) async {
    final source = image.Image(width: 600, height: 2);
    final bytes = Uint8List.fromList(image.encodePng(source));
    final provider = SafeResizeImage(
      MemoryImage(bytes),
      maxWidth: 120,
      maxHeight: 120,
    );

    final imageInfo = await tester.runAsync(() => _resolve(provider));
    expect(imageInfo, isNotNull);
    addTearDown(imageInfo!.dispose);

    expect(imageInfo.image.width, 120);
    expect(imageInfo.image.height, 1);
  });

  test('preserves aspect ratio for ordinary thumbnails', () {
    final size = calculateSafeImageSize(
      intrinsicWidth: 600,
      intrinsicHeight: 300,
      maxWidth: 120,
      maxHeight: 120,
    );

    expect(size.width, 120);
    expect(size.height, 60);
  });

  test('very tall images keep a non-zero thumbnail width', () {
    final size = calculateSafeImageSize(
      intrinsicWidth: 2,
      intrinsicHeight: 600,
      maxWidth: 120,
      maxHeight: 120,
    );

    expect(size.width, 1);
    expect(size.height, 120);
  });

  test('does not upscale images that already fit', () {
    final size = calculateSafeImageSize(
      intrinsicWidth: 32,
      intrinsicHeight: 16,
      maxWidth: 120,
      maxHeight: 120,
    );

    expect(size.width, 32);
    expect(size.height, 16);
  });

  test('cache key includes the requested bounds', () async {
    final bytes = Uint8List.fromList(
      image.encodePng(image.Image(width: 2, height: 2)),
    );
    final source = MemoryImage(bytes);
    final smallKey = await SafeResizeImage(
      source,
      maxWidth: 60,
      maxHeight: 60,
    ).obtainKey(ImageConfiguration.empty);
    final largeKey = await SafeResizeImage(
      source,
      maxWidth: 120,
      maxHeight: 120,
    ).obtainKey(ImageConfiguration.empty);

    expect(smallKey, isNot(equals(largeKey)));
  });

  // A key that arrives at once lets a picture already in the image cache show
  // on the first frame, instead of one frame later.
  test('answers at once when the wrapped provider does', () {
    final bytes = Uint8List.fromList(
      image.encodePng(image.Image(width: 2, height: 2)),
    );
    final source = MemoryImage(bytes);

    final key = SafeResizeImage(
      source,
      maxWidth: 60,
      maxHeight: 60,
    ).obtainKey(ImageConfiguration.empty);

    expect(key, isA<SynchronousFuture<SafeResizeImageKey>>());
    SafeResizeImageKey? answer;
    key.then((value) => answer = value);
    expect(answer, isNotNull);
    expect(answer!.providerKey, same(source));
    expect(answer!.maxWidth, 60);
    expect(answer!.maxHeight, 60);
  });

  test('waits for a wrapped provider that answers later', () async {
    final source = _LateKeyProvider();
    final key = SafeResizeImage(
      source,
      maxWidth: 60,
      maxHeight: 60,
    ).obtainKey(ImageConfiguration.empty);

    expect(key, isNot(isA<SynchronousFuture<SafeResizeImageKey>>()));
    source.keyCompleter.complete('the key');

    final answer = await key;
    expect(answer.providerKey, 'the key');
    expect(answer.maxWidth, 60);
    expect(answer.maxHeight, 60);
  });

  test('passes on an error from a wrapped provider that answers later', () {
    final source = _LateKeyProvider();
    final key = SafeResizeImage(
      source,
      maxWidth: 60,
      maxHeight: 60,
    ).obtainKey(ImageConfiguration.empty);

    source.keyCompleter.completeError(StateError('no key'));

    expect(key, throwsA(isA<StateError>()));
  });
}

/// A provider whose key arrives only when the test completes [keyCompleter].
class _LateKeyProvider extends ImageProvider<Object> {
  final keyCompleter = Completer<Object>();

  @override
  Future<Object> obtainKey(ImageConfiguration configuration) =>
      keyCompleter.future;

  @override
  ImageStreamCompleter loadImage(Object key, ImageDecoderCallback decode) =>
      throw UnimplementedError('Not loaded in these tests.');
}

Future<ImageInfo> _resolve(ImageProvider<Object> provider) {
  final completer = Completer<ImageInfo>();
  late final ImageStreamListener listener;
  final stream = provider.resolve(ImageConfiguration.empty);
  listener = ImageStreamListener((imageInfo, _) {
    stream.removeListener(listener);
    completer.complete(imageInfo);
  }, onError: completer.completeError);
  stream.addListener(listener);
  return completer.future;
}
