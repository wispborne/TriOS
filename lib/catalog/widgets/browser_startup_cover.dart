import 'package:material_ui/material_ui.dart';
import 'package:trios/widgets/rainbow/themed_progress_indicator.dart';

/// A spinner with "Loading browser..." under it, shown while the built-in
/// browser starts.
class BrowserLoadingIndicator extends StatelessWidget {
  const BrowserLoadingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: .min,
        spacing: 16,
        children: [
          const ThemedCircularProgressIndicator(),
          Text(
            'Loading browser...',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}

/// Covers the built-in browser with a [BrowserLoadingIndicator] until it
/// shows its first page. Until then the browser is blank.
///
/// [builder] builds the browser and is given the callback to call once a
/// page is showing. A new cover (as when the browser is built again) starts
/// covered.
class BrowserStartupCover extends StatefulWidget {
  final Widget Function(VoidCallback onShowingPage) builder;

  const BrowserStartupCover({super.key, required this.builder});

  @override
  State<BrowserStartupCover> createState() => _BrowserStartupCoverState();
}

class _BrowserStartupCoverState extends State<BrowserStartupCover> {
  bool _isShowingPage = false;

  void _onShowingPage() {
    if (_isShowingPage || !mounted) return;
    setState(() => _isShowingPage = true);
  }

  @override
  Widget build(BuildContext context) {
    // The browser stays in the same place in the tree either way, so
    // removing the cover doesn't rebuild it.
    return Stack(
      fit: .expand,
      children: [
        widget.builder(_onShowingPage),
        if (!_isShowingPage)
          ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: const BrowserLoadingIndicator(),
          ),
      ],
    );
  }
}
