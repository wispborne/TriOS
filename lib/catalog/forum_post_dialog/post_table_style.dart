import 'package:html/dom.dart' as dom;
import 'package:material_ui/material_ui.dart';
import 'package:trios/catalog/forum_post_dialog/inline_span_builder.dart';

/// A width the author gave a table or a table cell: pixels or a percentage.
class PostTableWidth {
  final double value;
  final bool isPercent;

  const PostTableWidth.pixels(this.value) : isPercent = false;

  const PostTableWidth.percent(this.value) : isPercent = true;

  @override
  bool operator ==(Object other) =>
      other is PostTableWidth &&
      other.value == value &&
      other.isPercent == isPercent;

  @override
  int get hashCode => Object.hash(value, isPercent);

  @override
  String toString() => isPercent ? '$value%' : '${value}px';
}

/// How the author styled one table, row or cell of a post.
///
/// The forum's complex tables (class `ct_table`) set their colours, padding,
/// corners, lines and widths with style values of their own: `--ct-bg`,
/// `--ct-pad`, `--ct-td-color` and so on. A plain table sets none of them, so
/// every value here is null for one. This follows Starmodder's rules
/// (`Mod_Repo_Scraper/lib/site/post_html.dart`).
class PostTablePartStyle {
  /// The background, as the author wrote it. Left out when it is the same as
  /// the colour behind it: the post draws backgrounds see-through, so the two
  /// would add up to a darker patch.
  final Color? background;

  /// A table's line colour (`--ct-border`), or a cell's own line colour
  /// (`--ct-td-border`). A cell's line is left out when it is the colour of
  /// what is behind it, which is how authors hide a table's lines.
  final Color? line;

  /// The padding of a table's cells (`--ct-pad`), or of one cell
  /// (`--ct-td-pad`).
  final EdgeInsets? padding;

  /// How round a table's corners are.
  final double? round;

  /// The width the author gave a table or a cell.
  final PostTableWidth? width;

  /// A cell's text colour.
  final Color? textColor;

  const PostTablePartStyle({
    this.background,
    this.line,
    this.padding,
    this.round,
    this.width,
    this.textColor,
  });
}

/// The style of [node], which is a `<table>`, `<tr>`, `<td>` or `<th>`.
PostTablePartStyle postTablePartStyle(dom.Element node) {
  final table = _closestTable(node);
  if (table == null || !_hasClass(table, 'ct_table')) {
    return const PostTablePartStyle();
  }
  final style = node.attributes['style'];

  Color? background(String property) {
    final colour = _colour(_styleValue(style, property));
    return colour == colourBehindPostTablePart(node) ? null : colour;
  }

  switch (node.localName?.toLowerCase()) {
    case 'table':
      return PostTablePartStyle(
        background: background('--ct-bg'),
        line: _colour(_styleValue(style, '--ct-border')),
        padding: _padding(_styleValue(style, '--ct-pad')),
        round: _pixels(_styleValue(style, '--ct-round'), max: 40),
        width: _width(_styleValue(style, 'width')),
      );
    case 'tr':
      return PostTablePartStyle(background: background('--ct-tr-bg'));
    default:
      final line = _colour(_styleValue(style, '--ct-td-border'));
      final behind =
          _colour(_styleValue(style, '--ct-td-bg')) ??
          colourBehindPostTablePart(node);
      return PostTablePartStyle(
        background: background('--ct-td-bg'),
        line: line == behind ? null : line,
        padding: _padding(_styleValue(style, '--ct-td-pad')),
        width: _width(_styleValue(style, 'width')),
        textColor: _colour(_styleValue(style, '--ct-td-color')),
      );
  }
}

/// The background colour drawn behind [node] by the tables it sits in: its
/// row, then its table, then the cell that table sits in, and so on out. Null
/// when none of them sets one.
@visibleForTesting
Color? colourBehindPostTablePart(dom.Element node) {
  for (var at = node.parent; at != null; at = at.parent) {
    final property = switch (at.localName?.toLowerCase()) {
      'td' || 'th' => '--ct-td-bg',
      'tr' => '--ct-tr-bg',
      'table' => '--ct-bg',
      _ => null,
    };
    if (property == null) continue;
    final colour = _colour(_styleValue(at.attributes['style'], property));
    if (colour != null) return colour;
  }
  return null;
}

/// The nearest table [node] sits in, counting [node] itself, or null.
dom.Element? _closestTable(dom.Node? node) {
  for (var at = node; at != null; at = at.parent) {
    if (at is dom.Element && at.localName?.toLowerCase() == 'table') {
      return at;
    }
  }
  return null;
}

bool _hasClass(dom.Element el, String name) =>
    el.className.split(RegExp(r'\s+')).contains(name);

String? _styleValue(String? style, String property) {
  if (style == null) return null;
  for (final declaration in style.split(';')) {
    final colon = declaration.indexOf(':');
    if (colon < 0) continue;
    if (declaration.substring(0, colon).trim().toLowerCase() == property) {
      final value = declaration.substring(colon + 1).trim().toLowerCase();
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

Color? _colour(String? value) =>
    value == null ? null : parsePostCssColor(value);

final RegExp _pixelValue = RegExp(r'^(\d{1,4}(?:\.\d{1,2})?)px$');
final RegExp _percentValue = RegExp(r'^(\d{1,3}(?:\.\d{1,2})?)%$');

/// A length in pixels no bigger than [max]. A bare `0` counts as `0px`.
double? _pixels(String? value, {required double max}) {
  if (value == null) return null;
  if (value == '0') return 0;
  final match = _pixelValue.firstMatch(value);
  if (match == null) return null;
  final pixels = double.parse(match[1]!);
  return pixels > max ? null : pixels;
}

/// A CSS `padding` of one to four lengths in pixels, each at most 40px.
EdgeInsets? _padding(String? value) {
  if (value == null) return null;
  final parts = value.split(RegExp(r'\s+'));
  if (parts.length > 4) return null;
  final sizes = [for (final part in parts) _pixels(part, max: 40)];
  if (sizes.contains(null)) return null;
  final s = sizes.cast<double>();
  return switch (s.length) {
    1 => EdgeInsets.all(s[0]),
    2 => EdgeInsets.symmetric(vertical: s[0], horizontal: s[1]),
    3 => EdgeInsets.fromLTRB(s[1], s[0], s[1], s[2]),
    _ => EdgeInsets.fromLTRB(s[3], s[0], s[1], s[2]),
  };
}

/// A width in pixels (at most 1000) or a percentage (at most 100).
PostTableWidth? _width(String? value) {
  if (value == null) return null;
  final percent = _percentValue.firstMatch(value);
  if (percent != null) {
    final number = double.parse(percent[1]!);
    return number <= 100 ? PostTableWidth.percent(number) : null;
  }
  final pixels = _pixels(value, max: 1000);
  return pixels == null ? null : PostTableWidth.pixels(pixels);
}
