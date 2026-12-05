import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/catalog/widgets/browser_startup_cover.dart';
import 'package:trios/themes/theme.dart';

/// Stands in for the browser. Counts how many times it's made, so a test can
/// tell whether removing the cover rebuilt it from scratch.
class _FakeBrowser extends StatefulWidget {
  const _FakeBrowser({required this.onCreated});

  final VoidCallback onCreated;

  @override
  State<_FakeBrowser> createState() => _FakeBrowserState();
}

class _FakeBrowserState extends State<_FakeBrowser> {
  @override
  void initState() {
    super.initState();
    widget.onCreated();
  }

  @override
  Widget build(BuildContext context) => const Text('page');
}

Widget _app(Widget child) => MaterialApp(
  theme: ThemeData(extensions: const [TriOSThemeExtension()]),
  home: Scaffold(body: child),
);

final _loadingText = find.text('Loading browser...');

void main() {
  // The spinner never stops, so these tests pump single frames rather than
  // waiting for animations to settle.

  testWidgets('the loading indicator shows a spinner and its text', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const BrowserLoadingIndicator()));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_loadingText, findsOneWidget);
  });

  testWidgets('covers the browser until it shows a page', (tester) async {
    late VoidCallback showingPage;
    await tester.pumpWidget(
      _app(
        BrowserStartupCover(
          builder: (onShowingPage) {
            showingPage = onShowingPage;
            return _FakeBrowser(onCreated: () {});
          },
        ),
      ),
    );

    // The browser is built underneath so it can start loading.
    expect(find.text('page'), findsOneWidget);
    expect(_loadingText, findsOneWidget);

    showingPage();
    await tester.pump();

    expect(find.text('page'), findsOneWidget);
    expect(_loadingText, findsNothing);
  });

  testWidgets('removing the cover keeps the same browser', (tester) async {
    var created = 0;
    late VoidCallback showingPage;
    await tester.pumpWidget(
      _app(
        BrowserStartupCover(
          builder: (onShowingPage) {
            showingPage = onShowingPage;
            return _FakeBrowser(onCreated: () => created++);
          },
        ),
      ),
    );
    expect(created, 1);

    showingPage();
    await tester.pump();

    expect(created, 1);
  });

  testWidgets('a second page, or one after the browser is gone, is ignored', (
    tester,
  ) async {
    late VoidCallback showingPage;
    await tester.pumpWidget(
      _app(
        BrowserStartupCover(
          builder: (onShowingPage) {
            showingPage = onShowingPage;
            return _FakeBrowser(onCreated: () {});
          },
        ),
      ),
    );

    showingPage();
    showingPage();
    await tester.pump();
    expect(_loadingText, findsNothing);

    // A late report from a browser that's been closed.
    await tester.pumpWidget(_app(const SizedBox()));
    showingPage();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a browser built again starts covered again', (tester) async {
    late VoidCallback showingPage;
    Widget cover(Key key) => _app(
      BrowserStartupCover(
        key: key,
        builder: (onShowingPage) {
          showingPage = onShowingPage;
          return _FakeBrowser(onCreated: () {});
        },
      ),
    );

    await tester.pumpWidget(cover(const ValueKey(1)));
    showingPage();
    await tester.pump();
    expect(_loadingText, findsNothing);

    await tester.pumpWidget(cover(const ValueKey(2)));
    expect(_loadingText, findsOneWidget);
  });
}
