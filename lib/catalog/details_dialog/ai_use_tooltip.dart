import 'package:material_ui/material_ui.dart';
import 'package:trios/catalog/ai_use_filter.dart';
import 'package:trios/catalog/models/catalog_extras.dart';
import 'package:trios/utils/extensions.dart';

/// The hover card for a mod's AI use: what AI was used for, the tools named,
/// and the author's own words. Laid out and worded like Starmodder's
/// (`aiUseTip` in `site/views/mod.js`), so both say the same thing.
class AiUseTooltip extends StatelessWidget {
  final CatalogAiUse aiUse;

  /// As wide as Starmodder's tooltip, so a long disclosure wraps instead of
  /// running across the screen.
  static const double maxWidth = 280;

  const AiUseTooltip({super.key, required this.aiUse});

  /// Whether there is anything to show. A mod with no uses, no tools and no
  /// disclosure gets no tooltip.
  static bool hasContent(CatalogAiUse aiUse) =>
      _uses(aiUse).isNotEmpty ||
      (aiUse.tools?.isNotEmpty ?? false) ||
      (aiUse.quote?.trim().isNotEmpty ?? false);

  /// Uses are listed only when the author says AI was used.
  static List<CatalogAiUseEntry> _uses(CatalogAiUse aiUse) =>
      aiUse.usesAi == true ? aiUse.uses ?? const [] : const [];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textStyle = theme.textTheme.bodySmall?.copyWith(height: 1.45);
    final uses = _uses(aiUse);
    final tools = aiUse.tools ?? const <String>[];
    final quote = aiUse.quote?.trim() ?? '';

    final sections = <List<Widget>>[
      if (uses.isNotEmpty)
        [
          const _SectionLabel('AI use'),
          for (final use in uses)
            _Bullet(text: aiUseSentence(use), style: textStyle),
        ],
      if (tools.isNotEmpty)
        [
          const _SectionLabel('Tools used'),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [for (final tool in tools) _ToolChip(tool)],
          ),
        ],
      if (quote.isNotEmpty)
        [
          const _SectionLabel('AI Disclosure'),
          Container(
            padding: const .only(left: 8),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: theme.dividerColor, width: 2),
              ),
            ),
            child: Text(withoutOuterQuotes(quote), style: textStyle),
          ),
        ],
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: Column(
        crossAxisAlignment: .start,
        mainAxisSize: .min,
        spacing: 8,
        children: [
          for (final section in sections)
            Column(
              crossAxisAlignment: .start,
              mainAxisSize: .min,
              spacing: 4,
              children: section,
            ),
        ],
      ),
    );
  }
}

/// A small, dim, all-caps heading, such as "AI USE".
class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text.toUpperCase(),
      style: theme.textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w600,
        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
      ),
    );
  }
}

/// One line of a bulleted list.
class _Bullet extends StatelessWidget {
  final String text;
  final TextStyle? style;

  const _Bullet({required this.text, required this.style});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: .start,
      spacing: 6,
      children: [
        Text('•', style: style),
        Expanded(child: Text(text, style: style)),
      ],
    );
  }
}

/// A tool name in a box with rounded corners, like Starmodder's badges.
class _ToolChip extends StatelessWidget {
  final String label;

  const _ToolChip(this.label);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface.withValues(alpha: 0.7);
    return Container(
      padding: const .symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

final Map<String, String> _areaLabels = {
  for (final group in aiUseGroups)
    for (final area in group.areas) area.key: area.label,
};

/// The display name of a part of a mod, e.g. "portraits" is "Portraits".
String aiUseAreaLabel(String key) => _areaLabels[key] ?? key.toTitleCase();

const Map<String, String> _howWords = {
  'generated': 'AI',
  'edited': 'AI with human edits',
  'assisted': 'AI-assisted',
};

const Map<String, String> _extentWords = {
  'all': 'entirely',
  'most': 'mostly',
  'some': 'partly',
};

/// One use as a short sentence, e.g. "Illustrations: partly AI." Details the
/// author didn't give are left out. An amount with no "how" still says "AI",
/// so a line never reads "Code: entirely."
String aiUseSentence(CatalogAiUseEntry use) {
  final area = aiUseAreaLabel(use.area);
  final how = _howWords[use.how] ?? ((use.extent?.isNotEmpty ?? false) ? 'AI' : null);
  final words = [?_extentWords[use.extent], ?how];
  final text = words.isEmpty ? '$area.' : '$area: ${words.join(' ')}.';
  return use.isOptional == true ? '$text Optional.' : text;
}

/// [quote] trimmed, without the quotation marks around the whole of it. The
/// tooltip already sets it off as a quote, so marks around it would be one
/// pair too many.
String withoutOuterQuotes(String quote) {
  final match = RegExp(
    r'^["“”](.*)["“”]$',
    dotAll: true,
  ).firstMatch(quote.trim());
  return match?.group(1) ?? quote.trim();
}
