import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/catalog/catalog_mod_card.dart';
import 'package:trios/catalog/models/ai_summary_mode.dart';
import 'package:trios/catalog/models/catalog_mod.dart';
import 'package:trios/catalog/models/mod_image_source.dart';
import 'package:trios/catalog/models/mod_repo_entry.dart';
import 'package:trios/catalog/widgets/mod_summary/mod_summary_widget.dart';
import 'package:trios/themes/theme.dart';
import 'package:trios/trios/settings/app_settings_logic.dart';
import 'package:trios/widgets/safe_resize_image.dart';

const _url = 'https://example.invalid/mod-picture.png';
const _title = 'Picture Test Mod';

/// The image cache key that a [ModImage] of [size] reads the picture from.
SafeResizeImageKey _keyForSize(int size) {
  final provider = NetworkImage(_url);
  return SafeResizeImageKey(
    imageProvider: provider,
    providerKey: provider,
    maxWidth: size * 2,
    maxHeight: size * 2,
  );
}

/// The card's copy of the picture.
final _cardKey = _keyForSize(ModImage.cardSize);

/// The tooltip's sharper copy of the picture.
final _tooltipKey = _keyForSize(ModSummaryConfig.tooltip.imageSize.round());

/// Puts a picture into the image cache under [key], as if a widget had
/// loaded it. Returns a completer that finishes the load; until then the
/// picture counts as still loading. Nothing touches the network.
Completer<ImageInfo> _putInCache(SafeResizeImageKey key) {
  final load = Completer<ImageInfo>();
  PaintingBinding.instance.imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(load.future),
  );
  return load;
}

/// Puts a picture that has already loaded into the image cache under [key].
void _putLoadedInCache(SafeResizeImageKey key, ui.Image image) {
  PaintingBinding.instance.imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(
      SynchronousFuture(ImageInfo(image: image.clone())),
    ),
  );
}

Future<ui.Image> _makeImage(WidgetTester tester, int width, int height) async {
  final image = await tester.runAsync(
    () => createTestImage(width: width, height: height, cache: false),
  );
  addTearDown(image!.dispose);
  return image;
}

Future<void> _pumpTooltip(WidgetTester tester) {
  final mod = CatalogMod(
    entry: ModRepoEntry(id: 'picture_test', name: _title),
    title: _title,
    authors: '',
    catalogImage: const WebModImage(_url),
  );
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        effectiveCatalogAiSummaryModeProvider.overrideWithValue(
          AiSummaryMode.never,
        ),
      ],
      child: MaterialApp(
        theme: ThemeData(extensions: const [TriOSThemeExtension()]),
        home: Material(
          child: Center(
            child: SizedBox(
              width: 500,
              child: ModSummaryWidget(
                data: mod,
                config: ModSummaryConfig.tooltip,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The pictures on screen, in build order.
List<ui.Image?> _shownPictures(WidgetTester tester) => tester
    .widgetList<RawImage>(find.byType(RawImage))
    .map((raw) => raw.image)
    .toList();

double _titleLeft(WidgetTester tester) =>
    tester.getTopLeft(find.text(_title)).dx;

void main() {
  setUp(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  tearDown(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  test('the card and the tooltip read different copies of the picture', () {
    // If these were ever the same, the placeholder would be pointless, and
    // the tests below would not be testing anything.
    expect(_cardKey, isNot(equals(_tooltipKey)));
  });

  testWidgets(
    "shows the card's copy of the picture on the first frame while the "
    'sharper copy loads',
    (tester) async {
      final cardPicture = await _makeImage(tester, 120, 60);
      _putLoadedInCache(_cardKey, cardPicture);
      _putInCache(_tooltipKey); // Never finishes loading.

      await _pumpTooltip(tester);

      final shown = _shownPictures(tester);
      expect(shown, hasLength(1));
      expect(shown.single, isNotNull);
      expect(shown.single!.isCloneOf(cardPicture), isTrue);
    },
  );

  testWidgets('swaps in the sharper copy once it has loaded', (tester) async {
    final cardPicture = await _makeImage(tester, 120, 60);
    final sharpPicture = await _makeImage(tester, 240, 120);
    _putLoadedInCache(_cardKey, cardPicture);
    final sharpLoad = _putInCache(_tooltipKey);

    await _pumpTooltip(tester);
    sharpLoad.complete(ImageInfo(image: sharpPicture.clone()));
    await tester.pump();

    final shown = _shownPictures(tester);
    expect(shown, hasLength(1));
    expect(shown.single!.isCloneOf(sharpPicture), isTrue);
  });

  testWidgets('holds the full picture space while nothing has loaded', (
    tester,
  ) async {
    _putInCache(_cardKey); // Never finishes loading.
    _putInCache(_tooltipKey); // Never finishes loading.

    await _pumpTooltip(tester);

    expect(_shownPictures(tester).every((image) => image == null), isTrue);
    final pictureBox = find
        .ancestor(of: find.byType(ModImage), matching: find.byType(SizedBox))
        .first;
    final imageSize = ModSummaryConfig.tooltip.imageSize;
    expect(tester.getSize(pictureBox), Size(imageSize, imageSize));
  });

  testWidgets('a wide picture sits level with the middle of the text', (
    tester,
  ) async {
    // A banner: much wider than it is tall.
    final banner = await _makeImage(tester, 240, 40);
    _putInCache(_cardKey); // Never finishes loading.
    _putLoadedInCache(_tooltipKey, banner);

    await _pumpTooltip(tester);

    final picture = find.byType(RawImage);
    final pictureSize = tester.getSize(picture);
    expect(pictureSize, const Size(120, 20));
    // The text column beside the picture.
    final text = find.byWidgetPredicate(
      (widget) =>
          widget is Expanded &&
          widget.child.runtimeType.toString() == '_InfoColumn',
    );
    expect(text, findsOneWidget);
    expect(
      tester.getCenter(picture).dy,
      moreOrLessEquals(tester.getCenter(text).dy, epsilon: 0.5),
    );
  });

  testWidgets('the title does not move when the picture finishes loading', (
    tester,
  ) async {
    final sharpPicture = await _makeImage(tester, 240, 120);
    _putInCache(_cardKey); // Never finishes loading.
    final sharpLoad = _putInCache(_tooltipKey);

    await _pumpTooltip(tester);
    final titleLeftBefore = _titleLeft(tester);

    sharpLoad.complete(ImageInfo(image: sharpPicture.clone()));
    await tester.pump();

    expect(_shownPictures(tester).single!.isCloneOf(sharpPicture), isTrue);
    expect(_titleLeft(tester), titleLeftBefore);
  });
}
