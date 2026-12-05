import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:trios/catalog/forum_post_dialog/inline_span_builder.dart';
import 'package:trios/catalog/forum_post_dialog/post_table_style.dart';
import 'package:trios/catalog/forum_post_dialog/spoiler_block.dart';
import 'package:trios/widgets/moving_tooltip.dart';

/// Parses [html] and returns a list of block-level Flutter widgets styled
/// against the current theme. Designed for SMF BBC-output (fractalsoftworks
/// forum).
///
/// Unsupported tags degrade gracefully to their text content. `<script>` and
/// `<style>` are dropped entirely. Empty / malformed input returns `[]`.
///
/// [onImageTap] gets a picture's full address when a picture outside a link
/// is clicked. See [postPictureUrls] for the post's list of pictures.
List<Widget> htmlToWidgets(
  String html,
  BuildContext context, {
  required void Function(String href) onLinkTap,
  required void Function(String? href) onLinkHover,
  String? baseUrl,
  void Function(String url)? onImageTap,
}) {
  if (html.isEmpty) return const [];
  dom.Document doc;
  try {
    doc = html_parser.parse(spoilerTagsAsHtml(html));
  } catch (_) {
    return const [];
  }

  final body = doc.body;
  if (body == null) return const [];

  final inlineCtx = InlineBuildContext(
    buildContext: context,
    onLinkTap: onLinkTap,
    onLinkHover: onLinkHover,
    baseUrl: baseUrl,
    onImageTap: onImageTap,
  );
  return _renderNodes(body.nodes, context, inlineCtx);
}

/// The full address of each picture in [html] that [htmlToWidgets] lets the
/// user click, in the order they appear, without repeats. Pictures inside a
/// link and SVG pictures are left out.
List<String> postPictureUrls(String html, {String? baseUrl}) {
  if (html.isEmpty) return const [];
  final dom.Document doc;
  try {
    doc = html_parser.parse(html);
  } catch (_) {
    return const [];
  }
  final urls = <String>{};
  for (final img in doc.querySelectorAll('img')) {
    final src = img.attributes['src'];
    if (src == null || src.isEmpty) continue;
    if (_isInsideLink(img)) continue;
    final resolved = resolvePostUrl(src, baseUrl);
    if (isSvgPictureUrl(resolved)) continue;
    urls.add(resolved);
  }
  return urls.toList();
}

bool _isInsideLink(dom.Element el) {
  for (var parent = el.parent; parent != null; parent = parent.parent) {
    final href = parent.attributes['href'];
    // Links to "#..." aren't drawn as links, so their pictures stay clickable.
    if (parent.localName?.toLowerCase() == 'a' &&
        href != null &&
        href.isNotEmpty &&
        !href.startsWith('#')) {
      return true;
    }
  }
  return false;
}

List<Widget> _renderNodes(
  List<dom.Node> nodes,
  BuildContext context,
  InlineBuildContext inlineCtx, {
  TextAlign? inheritedAlign,
}) {
  final widgets = <Widget>[];
  // Buffer contiguous inline content into a single Text.rich.
  final inlineBuffer = <dom.Node>[];
  nodes = tidyPostBreaks(nodes);

  void flushInline() {
    if (inlineBuffer.isEmpty) return;
    final baseStyle =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final spans = buildInlineSpansFromNodes(inlineBuffer, baseStyle, inlineCtx);
    inlineBuffer.clear();
    if (spans.isEmpty) return;
    widgets.add(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.0),
        child: SelectableText.rich(
          TextSpan(children: spans, style: baseStyle),
          textAlign: inheritedAlign ?? TextAlign.start,
        ),
      ),
    );
  }

  for (final node in nodes) {
    if (node is dom.Text) {
      if (node.text.trim().isEmpty) continue;
      inlineBuffer.add(node);
      continue;
    }
    if (node is! dom.Element) continue;

    final tag = node.localName?.toLowerCase() ?? '';

    if (tag == 'script' || tag == 'style') continue;

    if (_isInlineTag(tag) && !_isCodeBlock(node)) {
      inlineBuffer.add(node);
      continue;
    }

    // A line break just before a block only ends the line, as in a browser.
    // Drawn as text, it would add a blank line.
    // (Blank text is never buffered, so the break would be last.)
    if (inlineBuffer.isNotEmpty && _isLineBreak(inlineBuffer.last)) {
      inlineBuffer.removeLast();
    }

    flushInline();
    widgets.addAll(
      _renderBlock(node, context, inlineCtx, inheritedAlign: inheritedAlign),
    );
  }

  flushInline();
  return widgets;
}

bool _isInlineTag(String tag) {
  const inline = {
    'a',
    'b',
    'strong',
    'i',
    'em',
    'u',
    'del',
    's',
    'strike',
    'sub',
    'sup',
    'tt',
    'code',
    'span',
    'br',
    'img',
    'font',
    'small',
    'big',
  };
  return inline.contains(tag);
}

bool _hasClass(dom.Element el, String name) =>
    el.className.split(RegExp(r'\s+')).contains(name);

bool _isLineBreak(dom.Node node) =>
    node is dom.Element && node.localName?.toLowerCase() == 'br';

bool _isBlankText(dom.Node node) => node is dom.Text && node.text.trim().isEmpty;

/// [nodes] without the line breaks at the start and end, and with no more
/// than two line breaks in a row.
///
/// Forum posts are full of line breaks. A spoiler, a code block or a centred
/// block often starts or ends with a few, which only add a gap.
@visibleForTesting
List<dom.Node> tidyPostBreaks(List<dom.Node> nodes) {
  bool isGap(dom.Node node) => _isLineBreak(node) || _isBlankText(node);

  var start = 0;
  var end = nodes.length;
  while (start < end && isGap(nodes[start])) {
    start++;
  }
  while (end > start && isGap(nodes[end - 1])) {
    end--;
  }

  final tidied = <dom.Node>[];
  var breaksInARow = 0;
  for (final node in nodes.sublist(start, end)) {
    if (_isLineBreak(node)) {
      breaksInARow++;
      if (breaksInARow > 2) continue;
    } else if (!_isBlankText(node)) {
      breaksInARow = 0;
    }
    tidied.add(node);
  }
  return tidied;
}

/// The new forum's code block: a bare `<code class="bbc_code">` that the forum
/// draws as a block. The old forum put a `<pre>` round it.
bool _isCodeBlock(dom.Element el) =>
    el.localName?.toLowerCase() == 'code' &&
    _hasClass(el, 'bbc_code') &&
    el.parent?.localName?.toLowerCase() != 'pre';

/// One value out of a `style` attribute, or null.
String? _styleValue(String? style, String property) {
  if (style == null) return null;
  for (final declaration in style.split(';')) {
    final colon = declaration.indexOf(':');
    if (colon < 0) continue;
    if (declaration.substring(0, colon).trim().toLowerCase() == property) {
      return declaration.substring(colon + 1).trim().toLowerCase();
    }
  }
  return null;
}

/// How a `<div>` in a post lines up its text, or null when it doesn't say.
/// The old forum used an `align` attribute or a style. The new forum uses the
/// `centertext`, `righttext` and `lefttext` classes.
@visibleForTesting
TextAlign? postDivAlign(dom.Element div) {
  final align =
      div.attributes['align']?.trim().toLowerCase() ??
      _styleValue(div.attributes['style'], 'text-align') ??
      (_hasClass(div, 'centertext')
          ? 'center'
          : _hasClass(div, 'righttext')
          ? 'right'
          : _hasClass(div, 'lefttext')
          ? 'left'
          : null);
  return switch (align) {
    'center' => TextAlign.center,
    'right' => TextAlign.right,
    'left' => TextAlign.left,
    'justify' => TextAlign.justify,
    _ => null,
  };
}

/// The text of a code block, with its line breaks kept and the blank lines at
/// the start and end taken off.
@visibleForTesting
String postCodeText(dom.Element el) {
  final text = StringBuffer();
  void add(dom.Node node) {
    if (node is dom.Text) {
      text.write(node.text);
    } else if (_isLineBreak(node)) {
      text.write('\n');
    } else if (node is dom.Element) {
      node.nodes.forEach(add);
    }
  }

  el.nodes.forEach(add);
  return text
      .toString()
      .replaceFirst(RegExp(r'^[ \t ]*\n+'), '')
      .replaceFirst(RegExp(r'\s+$'), '');
}

/// The video id of a YouTube embed, or null when [src] is not one. The forum
/// writes embeds with or without `https:`.
String? _youTubeId(String? src) => RegExp(
  r'^(?:https?:)?//(?:www\.)?(?:youtube\.com|youtube-nocookie\.com)/embed/'
  r'([A-Za-z0-9_-]{11})(?:[?#&].*)?$',
).firstMatch(src?.trim() ?? '')?[1];

/// A YouTube embed's address as the video's own page, or null when [src] is
/// not a YouTube embed.
@visibleForTesting
String? youTubeWatchUrl(String? src) => switch (_youTubeId(src)) {
  final id? => 'https://www.youtube.com/watch?v=$id',
  null => null,
};

/// A `[spoiler]` or `[spoiler=Title]` tag, or its closing `[/spoiler]`, left
/// as plain text by the forum. The forum leaves every spoiler tag in a post as
/// text when they don't pair up (one post opened four and closed three).
final RegExp _spoilerTag = RegExp(
  r'\[(/?)spoiler(?:=([^\]]*))?\]',
  caseSensitive: false,
);

/// An HTML tag, for checking that a spoiler's text opens and closes the same
/// tags.
final RegExp _htmlTag = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)[^>]*>');

/// Tags with no closing tag.
const Set<String> _voidTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

/// [html] with each pair of spoiler tags left as text written as the forum's
/// own spoiler, so it is drawn as a fold like any other spoiler.
///
/// Tags pair up the way they nest: a closing tag closes the latest opening
/// tag still open. An opening tag that is never closed stays as text, and so
/// does a closing tag with nothing to close. A pair also stays as text when
/// the HTML between its tags does not close every tag it opens, because
/// making it a fold would cut through those tags.
@visibleForTesting
String spoilerTagsAsHtml(String html) {
  final tags = _spoilerTag.allMatches(html).toList();
  if (tags.isEmpty) return html;

  final open = <RegExpMatch>[];
  final replacements = <int, String>{};
  for (final tag in tags) {
    if (tag[1]!.isEmpty) {
      open.add(tag);
      continue;
    }
    if (open.isEmpty) continue;
    final start = open.removeLast();
    if (!_closesWhatItOpens(html.substring(start.end, tag.start))) continue;

    var title = (start[2] ?? '').trim();
    if (title.length >= 2 &&
        (title.startsWith('"') && title.endsWith('"') ||
            title.startsWith("'") && title.endsWith("'"))) {
      title = title.substring(1, title.length - 1).trim();
    }
    replacements[start.start] =
        '<div class="sp-wrap"><div class="sp-head">'
        '${title.replaceAll('<', '&lt;').replaceAll('>', '&gt;')}</div>'
        '<div class="sp-body folded">';
    replacements[tag.start] = '</div></div>';
  }
  if (replacements.isEmpty) return html;

  final out = StringBuffer();
  var at = 0;
  for (final tag in tags) {
    final replacement = replacements[tag.start];
    if (replacement == null) continue;
    out.write(html.substring(at, tag.start));
    out.write(replacement);
    at = tag.end;
  }
  out.write(html.substring(at));
  return out.toString();
}

/// True when [html] closes every tag it opens, in order, and closes none it
/// did not open.
bool _closesWhatItOpens(String html) {
  final open = <String>[];
  for (final tag in _htmlTag.allMatches(html)) {
    final name = tag[2]!.toLowerCase();
    if (_voidTags.contains(name)) continue;
    if (tag[1]!.isEmpty) {
      if (!tag[0]!.endsWith('/>')) open.add(name);
    } else if (open.isEmpty || open.removeLast() != name) {
      return false;
    }
  }
  return open.isEmpty;
}

List<Widget> _renderBlock(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx, {
  TextAlign? inheritedAlign,
}) {
  final tag = el.localName?.toLowerCase() ?? '';
  final theme = Theme.of(context);

  // Resolve alignment: element's own style takes priority, then inherited.
  final ownAlign = _textAlignFromStyle(el.attributes['style']);
  final effectiveAlign = ownAlign ?? inheritedAlign;

  // Spoiler block detection.
  if (tag == 'div' && el.className.contains('sp-wrap')) {
    return [_renderSpoiler(el, context, inlineCtx)];
  }
  // The new forum's spoiler.
  if (tag == 'details') {
    return [_renderDetailsSpoiler(el, context, inlineCtx)];
  }
  // The "Code  Select  Expand" line the new forum puts above a code block.
  if (tag == 'div' && _hasClass(el, 'codeheader')) return const [];
  if (_isCodeBlock(el)) return [_renderPre(el, context)];

  switch (tag) {
    case 'p':
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4.0),
          child: _buildInlineText(
            el,
            context,
            inlineCtx,
            textAlign: effectiveAlign,
          ),
        ),
      ];

    case 'div':
      final ownDivAlign = postDivAlign(el);
      final divAlign = ownDivAlign ?? effectiveAlign;
      final children = _renderNodes(
        el.nodes,
        context,
        inlineCtx,
        inheritedAlign: divAlign,
      );
      if (children.isEmpty) return const [];
      final blockAlign = switch (ownDivAlign) {
        TextAlign.center => Alignment.center,
        TextAlign.right => Alignment.centerRight,
        _ => null,
      };
      if (blockAlign != null) {
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2.0),
            child: Column(
              crossAxisAlignment: blockAlign == Alignment.center
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.end,
              children: children
                  .map((c) => Align(alignment: blockAlign, child: c))
                  .toList(),
            ),
          ),
        ];
      }
      return children;

    case 'cite':
      // The new forum names who is quoted at the top of a quote. A quote
      // with no name just says "Quote", which says nothing.
      final words = el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (words.isEmpty || words.toLowerCase() == 'quote') return const [];
      return _renderNodes(el.nodes, context, inlineCtx);

    case 'h1':
      return [_heading(el, context, inlineCtx, theme.textTheme.headlineSmall)];
    case 'h2':
      return [_heading(el, context, inlineCtx, theme.textTheme.titleLarge)];
    case 'h3':
      return [_heading(el, context, inlineCtx, theme.textTheme.titleMedium)];
    case 'h4':
      return [_heading(el, context, inlineCtx, theme.textTheme.titleSmall)];
    case 'h5':
      return [_heading(el, context, inlineCtx, theme.textTheme.labelLarge)];
    case 'h6':
      return [_heading(el, context, inlineCtx, theme.textTheme.labelMedium)];

    case 'ul':
      // The new forum numbers a list with a style rather than with `<ol>`.
      final numbered =
          _styleValue(el.attributes['style'], 'list-style-type') == 'decimal';
      return [_renderList(el, context, inlineCtx, ordered: numbered)];
    case 'ol':
      return [_renderList(el, context, inlineCtx, ordered: true)];

    case 'blockquote':
      return [_renderBlockquote(el, context, inlineCtx)];

    case 'pre':
      return [_renderPre(el, context)];

    case 'hr':
      return [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 4.0),
          child: Divider(height: 1),
        ),
      ];

    case 'table':
      return [_renderTable(el, context, inlineCtx)];

    case 'iframe':
      final src = el.attributes['src'];
      if (src == null || src.isEmpty) return const [];
      if (_youTubeId(src) case final id?) {
        return [_YouTubePreview(videoId: id, inlineCtx: inlineCtx)];
      }
      return [_renderIframePlaceholder(src, context, inlineCtx.onLinkTap)];

    case 'marquee':
      return _renderNodes(
        el.nodes,
        context,
        inlineCtx,
        inheritedAlign: effectiveAlign,
      );

    default:
      // Unknown block-ish tag: recurse into children, preserving text.
      return _renderNodes(
        el.nodes,
        context,
        inlineCtx,
        inheritedAlign: effectiveAlign,
      );
  }
}

Widget _heading(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx,
  TextStyle? style,
) {
  return Padding(
    padding: const EdgeInsets.only(top: 6.0, bottom: 4.0),
    child: _buildInlineText(el, context, inlineCtx, overrideStyle: style),
  );
}

Widget _buildInlineText(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx, {
  TextStyle? overrideStyle,
  TextAlign? textAlign,
}) {
  final baseStyle =
      overrideStyle ??
      Theme.of(context).textTheme.bodyMedium ??
      const TextStyle();
  final spans = buildInlineSpans(el, baseStyle, inlineCtx);
  if (spans.isEmpty) return const SizedBox.shrink();
  // Resolve text alignment from the element's own style if not overridden.
  final align = textAlign ?? _textAlignFromStyle(el.attributes['style']);
  return SelectableText.rich(
    TextSpan(children: spans, style: baseStyle),
    textAlign: align ?? TextAlign.start,
  );
}

/// Extracts a [TextAlign] from an inline `style` attribute, if present.
TextAlign? _textAlignFromStyle(String? style) {
  if (style == null) return null;
  final lower = style.toLowerCase();
  if (lower.contains('text-align') == false) return null;
  if (lower.contains('center')) return TextAlign.center;
  if (lower.contains('right')) return TextAlign.right;
  if (lower.contains('justify')) return TextAlign.justify;
  return null;
}

Widget _renderList(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx, {
  required bool ordered,
}) {
  final items = <Widget>[];
  var index = 1;
  for (final child in el.children) {
    if (child.localName?.toLowerCase() != 'li') continue;
    final marker = ordered ? '${index++}.' : '•';
    items.add(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 24,
              child: Text(
                marker,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.right,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _renderNodes(child.nodes, context, inlineCtx),
              ),
            ),
          ],
        ),
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4.0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: items,
    ),
  );
}

Widget _renderBlockquote(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx,
) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4.0),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: theme.colorScheme.primary, width: 3),
        ),
        color: theme.colorScheme.surfaceContainer.withValues(alpha: 0.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _renderNodes(el.nodes, context, inlineCtx),
      ),
    ),
  );
}

Widget _renderPre(dom.Element el, BuildContext context) {
  final theme = Theme.of(context);
  // Flatten all descendants' text (hljs spans included).
  final text = postCodeText(el);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4.0),
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8.0),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4.0),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText(
          text,
          style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
        ),
      ),
    ),
  );
}

Widget _renderTable(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx,
) {
  final theme = Theme.of(context);
  final tableStyle = postTablePartStyle(el);
  final rows = <_PostTableRow>[];

  void collectRows(dom.Element from) {
    for (final c in from.children) {
      final t = c.localName?.toLowerCase();
      if (t == 'tr') {
        final cells = c.children
            .where(
              (e) =>
                  e.localName?.toLowerCase() == 'td' ||
                  e.localName?.toLowerCase() == 'th',
            )
            .toList();
        rows.add(_PostTableRow(c, cells));
      } else if (t == 'tbody' || t == 'thead' || t == 'tfoot') {
        collectRows(c);
      }
    }
  }

  collectRows(el);
  final maxCols = rows.fold(0, (most, r) => max(most, r.cells.length));
  if (maxCols == 0) return const SizedBox.shrink();

  // Columns are as wide as what is in them, as on the forum, and narrow to
  // fit when there isn't room. A table or column the author gave a width in
  // percent shares the room out instead.
  final firstCellWidths = [
    for (final cell in rows.first.cells) postTablePartStyle(cell).width,
  ];
  final sharesRoom =
      tableStyle.width != null ||
      firstCellWidths.any((w) => w?.isPercent ?? false);
  final columnWidths = <int, TableColumnWidth>{
    for (final (i, width) in firstCellWidths.indexed)
      if (width != null)
        i: width.isPercent
            ? FlexColumnWidth(width.value)
            : _AtLeastColumnWidth(width.value),
  };

  final tableRows = <TableRow>[
    for (final row in rows)
      TableRow(
        decoration: switch (postTablePartStyle(row.tr).background) {
          final colour? => BoxDecoration(
            color: _postTableFill(colour, theme),
          ),
          null => null,
        },
        children: [
          for (var i = 0; i < maxCols; i++)
            i < row.cells.length
                ? _renderTableCell(
                    row.cells[i],
                    tableStyle,
                    context,
                    inlineCtx,
                  )
                : const SizedBox.shrink(),
        ],
      ),
  ];

  final radius = tableStyle.round == null
      ? null
      : BorderRadius.circular(tableStyle.round!);
  Widget table = Table(
    border: tableStyle.line == null
        ? null
        : TableBorder.all(
            color: _postTableLine(tableStyle.line!, theme),
            borderRadius: radius ?? BorderRadius.zero,
          ),
    columnWidths: columnWidths,
    defaultColumnWidth: sharesRoom
        ? FlexColumnWidth(100 / maxCols)
        : const IntrinsicColumnWidth(),
    defaultVerticalAlignment: TableCellVerticalAlignment.top,
    children: tableRows,
  );
  if (tableStyle.background != null || radius != null) {
    table = Container(
      decoration: BoxDecoration(
        color: tableStyle.background == null
            ? null
            : _postTableFill(tableStyle.background!, theme),
        borderRadius: radius,
      ),
      clipBehavior: radius == null ? Clip.none : Clip.antiAlias,
      child: table,
    );
  }
  table = switch (tableStyle.width) {
    PostTableWidth(isPercent: true, :final value) => FractionallySizedBox(
      widthFactor: value / 100,
      alignment: Alignment.centerLeft,
      child: table,
    ),
    PostTableWidth(:final value) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: value),
      child: table,
    ),
    null => table,
  };

  return Padding(padding: const EdgeInsets.symmetric(vertical: 4.0), child: table);
}

/// One row of a post's table, with its cells.
class _PostTableRow {
  final dom.Element tr;
  final List<dom.Element> cells;

  _PostTableRow(this.tr, this.cells);
}

Widget _renderTableCell(
  dom.Element cell,
  PostTablePartStyle tableStyle,
  BuildContext context,
  InlineBuildContext inlineCtx,
) {
  final theme = Theme.of(context);
  final style = postTablePartStyle(cell);
  // A cell that only has another table in it, such as one of a row of coloured
  // labels, leaves the spacing to that table.
  final holdsOnlyATable =
      cell.children.length == 1 &&
      cell.children.single.localName?.toLowerCase() == 'table' &&
      cell.nodes.every((n) => n is dom.Element || _isBlankText(n));
  final padding =
      style.padding ??
      tableStyle.padding ??
      (holdsOnlyATable
          ? const EdgeInsets.all(2.0)
          : const EdgeInsets.symmetric(vertical: 4.0, horizontal: 8.0));

  Widget content;
  if (style.textColor case final colour?) {
    // The cell's text is drawn from the theme, so the colour goes in a theme
    // of its own for this cell.
    final bodyMedium = theme.textTheme.bodyMedium?.copyWith(
      color: readablePostTextColor(context, colour),
    );
    content = Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(bodyMedium: bodyMedium),
      ),
      child: Builder(
        builder: (cellContext) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _renderNodes(cell.nodes, cellContext, inlineCtx),
        ),
      ),
    );
  } else {
    content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _renderNodes(cell.nodes, context, inlineCtx),
    );
  }

  if (style.background == null && style.line == null) {
    return Padding(padding: padding, child: content);
  }
  return Container(
    padding: padding,
    decoration: BoxDecoration(
      color: style.background == null
          ? null
          : _postTableFill(style.background!, theme),
      border: style.line == null
          ? null
          : Border.all(color: _postTableLine(style.line!, theme)),
    ),
    child: content,
  );
}

/// An author's table colour, toned to suit the theme. Authors chose them for
/// the forum's light pages. On a dark theme the colour becomes a faint wash
/// with its hue made stronger, so a pale green still reads as green. On a
/// light theme it stays close to the author's own.
Color _postTableFill(Color colour, ThemeData theme) {
  if (theme.brightness == Brightness.light) {
    return colour.withValues(alpha: 0.7);
  }
  final hsl = HSLColor.fromColor(colour);
  return hsl
      .withLightness(0.6)
      .withSaturation(min(1.0, hsl.saturation * 2))
      .toColor()
      .withValues(alpha: 0.2);
}

/// An author's table line colour, toned to suit the theme.
Color _postTableLine(Color colour, ThemeData theme) =>
    theme.brightness == Brightness.light
    ? colour
    : colour.withValues(alpha: 0.4);

/// A column the author gave a width in pixels. It is at least that wide when
/// there is room, wider when what is in it needs more, and narrows to fit
/// when there isn't room.
class _AtLeastColumnWidth extends TableColumnWidth {
  final double width;

  const _AtLeastColumnWidth(this.width);

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      const IntrinsicColumnWidth().minIntrinsicWidth(cells, containerWidth);

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      max(
        width,
        const IntrinsicColumnWidth().maxIntrinsicWidth(cells, containerWidth),
      );
}

Widget _renderSpoiler(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx,
) {
  // SMF structure: sp-wrap > (sp-head, sp-body [folded]) ; sp-foot lives
  // inside sp-body as the close affordance.
  String label = 'Spoiler';
  dom.Element? bodyEl;
  for (final child in el.children) {
    final cls = child.className;
    if (cls.contains('sp-head')) {
      final text = child.text.trim();
      if (text.isNotEmpty) label = text;
    } else if (cls.contains('sp-body')) {
      bodyEl = child;
    }
  }
  final collapsed = bodyEl?.className.contains('folded') ?? true;
  final bodyWidgets = bodyEl == null
      ? const <Widget>[]
      : _renderNodes(
          bodyEl.nodes.where((n) {
            // Filter out the inner sp-foot "[close]" affordance.
            if (n is dom.Element && n.className.contains('sp-foot')) {
              return false;
            }
            return true;
          }).toList(),
          context,
          inlineCtx,
        );
  return SpoilerBlock(
    label: label,
    body: bodyWidgets,
    initiallyCollapsed: collapsed,
  );
}

/// The new forum's spoiler: a `<details>` with its title in a `<summary>`.
/// It starts shut, as on the forum, unless it has the `open` attribute.
Widget _renderDetailsSpoiler(
  dom.Element el,
  BuildContext context,
  InlineBuildContext inlineCtx,
) {
  final summary = el.children
      .where((c) => c.localName?.toLowerCase() == 'summary')
      .firstOrNull;
  final title = (summary?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return SpoilerBlock(
    label: title.isEmpty ? 'Spoiler' : title,
    body: _renderNodes(
      el.nodes.where((n) => n != summary).toList(),
      context,
      inlineCtx,
    ),
    initiallyCollapsed: !el.attributes.containsKey('open'),
  );
}

Widget _renderIframePlaceholder(
  String embedSrc,
  BuildContext context,
  void Function(String) onLinkTap,
) {
  final theme = Theme.of(context);
  final src = embedSrc;
  String label = src;
  try {
    final uri = Uri.parse(src);
    label = uri.host.isNotEmpty ? uri.host : src;
  } catch (_) {}
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6.0),
    child: InkWell(
      onTap: () => onLinkTap(src),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: theme.dividerColor),
          borderRadius: BorderRadius.circular(4.0),
          color: theme.colorScheme.surfaceContainer.withValues(alpha: 0.3),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.play_circle_outline, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Embedded video · $label',
                style: theme.textTheme.bodyMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A YouTube video in a post, drawn as its preview picture with a play mark.
/// Clicking it opens the video's page.
class _YouTubePreview extends StatelessWidget {
  final String videoId;
  final InlineBuildContext inlineCtx;

  const _YouTubePreview({required this.videoId, required this.inlineCtx});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = 'https://www.youtube.com/watch?v=$videoId';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: MovingTooltipWidget.text(
            message: 'Watch on YouTube',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => inlineCtx.onLinkHover(url),
              onExit: (_) => inlineCtx.onLinkHover(null),
              child: GestureDetector(
                onTap: () => inlineCtx.onLinkTap(url),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8.0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
                      Image.network(
                        'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                      Center(
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: theme.colorScheme.surface.withValues(
                              alpha: 0.8,
                            ),
                          ),
                          child: Icon(
                            Icons.play_arrow,
                            size: 40,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
