import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:trios/widgets/rainbow/themed_progress_indicator.dart';
import 'package:html/dom.dart' as dom;

/// Context for inline span building, threaded through recursive calls.
class InlineBuildContext {
  final BuildContext buildContext;
  final void Function(String href) onLinkTap;
  final void Function(String? href) onLinkHover;
  final String? baseUrl;

  /// Called with the picture's full address when a picture that isn't inside
  /// a link is clicked. Pictures can't be clicked when this is null.
  final void Function(String url)? onImageTap;

  InlineBuildContext({
    required this.buildContext,
    required this.onLinkTap,
    required this.onLinkHover,
    required this.baseUrl,
    this.onImageTap,
  });
}

/// Walks inline descendants of [node] and returns a list of `InlineSpan`s.
/// Handles SMF BBC-output inline tags and class/style conventions.
List<InlineSpan> buildInlineSpans(
  dom.Node node,
  TextStyle baseStyle,
  InlineBuildContext ctx,
) {
  final spans = <InlineSpan>[];
  for (final child in node.nodes) {
    spans.addAll(_nodeToSpans(child, baseStyle, ctx));
  }
  return spans;
}

/// Variant of [buildInlineSpans] that accepts an explicit list of sibling
/// nodes (useful when the caller is buffering inline runs without a shared
/// parent element).
List<InlineSpan> buildInlineSpansFromNodes(
  List<dom.Node> nodes,
  TextStyle baseStyle,
  InlineBuildContext ctx,
) {
  final spans = <InlineSpan>[];
  for (final child in nodes) {
    spans.addAll(_nodeToSpans(child, baseStyle, ctx));
  }
  return spans;
}

/// Expose the single-node span builder for callers that need it (e.g. the
/// block-level renderer when walking a mixed-content container).
List<InlineSpan> nodeToSpans(
  dom.Node node,
  TextStyle style,
  InlineBuildContext ctx,
) => _nodeToSpans(node, style, ctx);

List<InlineSpan> _nodeToSpans(
  dom.Node node,
  TextStyle style,
  InlineBuildContext ctx,
) {
  if (node is dom.Text) {
    final text = node.text;
    if (text.isEmpty) return const [];
    return [TextSpan(text: text, style: style)];
  }
  if (node is! dom.Element) return const [];

  final tag = node.localName?.toLowerCase() ?? '';

  // Dropped entirely.
  if (tag == 'script' || tag == 'style') return const [];

  // Line break.
  if (tag == 'br') return [TextSpan(text: '\n', style: style)];

  // Image as a WidgetSpan.
  if (tag == 'img') {
    final src = node.attributes['src'];
    if (src == null || src.isEmpty) return const [];
    final resolved = _resolveUrl(src, ctx.baseUrl);
    final alt = node.attributes['alt'];
    return [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: _InlineImage(
          url: resolved,
          alt: alt,
          onTap: ctx.onImageTap == null
              ? null
              : () => ctx.onImageTap!(resolved),
        ),
      ),
    ];
  }

  // Link — rendered as a WidgetSpan with GestureDetector so taps always
  // work (TextSpan.recognizer is unreliable inside Text.rich).
  if (tag == 'a') {
    final href = node.attributes['href'];
    if (href == null || href.isEmpty) {
      return buildInlineSpans(node, style, ctx);
    }
    // Anchor-only links (e.g. "#section") can't scroll inside the dialog.
    if (href.startsWith('#')) {
      return buildInlineSpans(node, style, ctx);
    }
    final resolved = _resolveUrl(href, ctx.baseUrl);

    // If the link wraps ONLY image(s), make each image tappable directly.
    if (_containsOnlyImages(node)) {
      return node.nodes.expand((child) {
        if (child is dom.Element && child.localName?.toLowerCase() == 'img') {
          final src = child.attributes['src'];
          if (src == null || src.isEmpty) return <InlineSpan>[];
          final imgResolved = _resolveUrl(src, ctx.baseUrl);
          final alt = child.attributes['alt'];
          return [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _LinkWrapper(
                url: resolved,
                onTap: () => ctx.onLinkTap(resolved),
                onHover: ctx.onLinkHover,
                child: _InlineImage(url: imgResolved, alt: alt),
              ),
            ),
          ];
        }
        return <InlineSpan>[];
      }).toList();
    }

    // Text link — build children as inline spans, then wrap the whole
    // thing in a single WidgetSpan with GestureDetector + MouseRegion.
    final linkStyle = style.copyWith(
      color: Theme.of(ctx.buildContext).colorScheme.primary,
      decoration: TextDecoration.underline,
    );
    final children = buildInlineSpans(node, linkStyle, ctx);
    return [
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: _LinkWrapper(
          url: resolved,
          onTap: () => ctx.onLinkTap(resolved),
          onHover: ctx.onLinkHover,
          child: Text.rich(TextSpan(children: children, style: linkStyle)),
        ),
      ),
    ];
  }

  // Style-mutating tags. Apply style change, recurse.
  TextStyle nextStyle = style;
  switch (tag) {
    case 'strong':
    case 'b':
      nextStyle = nextStyle.copyWith(fontWeight: FontWeight.bold);
      break;
    case 'em':
    case 'i':
      nextStyle = nextStyle.copyWith(fontStyle: FontStyle.italic);
      break;
    case 'u':
      nextStyle = _addDecoration(nextStyle, TextDecoration.underline);
      break;
    case 'del':
    case 's':
    case 'strike':
      nextStyle = _addDecoration(nextStyle, TextDecoration.lineThrough);
      break;
    case 'sub':
      nextStyle = nextStyle.copyWith(
        fontSize: (nextStyle.fontSize ?? 14) * 0.8,
        textBaseline: TextBaseline.alphabetic,
      );
      // Approximate sub/sup with a vertical offset via FontFeature not
      // available in TextStyle; just rely on smaller size here.
      break;
    case 'sup':
      nextStyle = nextStyle.copyWith(
        fontSize: (nextStyle.fontSize ?? 14) * 0.8,
        textBaseline: TextBaseline.alphabetic,
      );
      break;
    case 'tt':
    case 'code':
      nextStyle = nextStyle.copyWith(fontFamily: 'monospace');
      break;
    case 'span':
      nextStyle = _applySpanClassesAndStyle(node, nextStyle, ctx);
      break;
    default:
      // Unknown/transparent inline tag: recurse with current style.
      break;
  }

  return buildInlineSpans(node, nextStyle, ctx);
}

/// Apply SMF `bbc_*` classes plus any inline `style` attribute values that
/// the forum bundle actually uses (`font-size`, `color`).
TextStyle _applySpanClassesAndStyle(
  dom.Element el,
  TextStyle style,
  InlineBuildContext ctx,
) {
  var next = style;
  final classes = el.className.split(RegExp(r'\s+'));

  if (classes.contains('bbc_u')) {
    next = _addDecoration(next, TextDecoration.underline);
  }
  // The forum's [tt] typewriter text. The old forum wrote it as `<tt>`.
  if (classes.contains('monospace')) {
    next = next.copyWith(fontFamily: 'monospace');
  }
  // `hljs-*` spans are flattened transparently via the default recursion.

  final inline = el.attributes['style'];
  if (inline != null && inline.isNotEmpty) {
    final props = _parseInlineStyle(inline);

    final fontSize = props['font-size'];
    if (fontSize != null) {
      final scale = postFontSizeScale(fontSize);
      if (scale != null) {
        // Sized against body text, not the text around it, so a size inside
        // another size doesn't grow twice.
        final bodySize =
            Theme.of(ctx.buildContext).textTheme.bodyMedium?.fontSize ?? 14;
        next = next.copyWith(fontSize: bodySize * scale);
      }
    }

    final color = props['color'];
    if (color != null) {
      final parsed = _parseCssColor(color);
      if (parsed != null) {
        next = next.copyWith(
          color: _contrastSafeColor(ctx.buildContext, parsed),
        );
      }
    }

    final fontFamily = props['font-family'];
    if (fontFamily != null) {
      final resolved = _resolveFont(fontFamily, next);
      if (resolved != null) next = resolved;
    }
  }

  return next;
}

TextStyle _addDecoration(TextStyle style, TextDecoration deco) {
  final existing = style.decoration;
  if (existing == null || existing == TextDecoration.none) {
    return style.copyWith(decoration: deco);
  }
  return style.copyWith(decoration: TextDecoration.combine([existing, deco]));
}

Map<String, String> _parseInlineStyle(String style) {
  final result = <String, String>{};
  for (final part in style.split(';')) {
    final idx = part.indexOf(':');
    if (idx < 0) continue;
    final k = part.substring(0, idx).trim().toLowerCase();
    final v = part.substring(idx + 1).trim();
    if (k.isNotEmpty) result[k] = v;
  }
  return result;
}

/// Named font sizes, in points. These are the browser's own sizes, so
/// "medium" is 12pt, which is bigger than the forum's 10pt body text.
const _namedFontSizes = <String, double>{
  'xx-small': 6,
  'x-small': 7.5,
  'small': 9,
  'smaller': 10,
  'medium': 12,
  'large': 14,
  'larger': 14,
  'x-large': 18,
  'xx-large': 24,
};

/// How much bigger than body text a post's `font-size` is drawn, or null for
/// ordinary text or a size that can't be read.
///
/// Every size goes to one of four steps, the same ones Starmodder uses, so a
/// 48pt title doesn't take up the whole dialog. The forum's body text is 10pt.
/// Under 9.5pt is small, up to 11pt is ordinary, up to 13pt is big, up to 17pt
/// is bigger, and anything over that is biggest.
@visibleForTesting
double? postFontSizeScale(String value) {
  final text = value.trim().toLowerCase();
  var points = _namedFontSizes[text];
  if (points == null) {
    final match = RegExp(
      r'^(\d{1,3}(?:\.\d{1,3})?)\s*(pt|px|em)$',
    ).firstMatch(text);
    if (match == null) return null;
    final number = double.parse(match[1]!);
    points = switch (match[2]) {
      'px' => number * 0.75,
      'em' => number * 10,
      _ => number,
    };
  }
  if (points < 9.5) return 0.85;
  if (points < 11) return null;
  if (points < 13) return 1.15;
  if (points < 17) return 1.35;
  return 2.0;
}

/// A CSS colour value from a post as a [Color], or null when it can't be read.
Color? parsePostCssColor(String value) => _parseCssColor(value);

/// An author's text colour, or the normal text colour when the author's
/// can't be read on the current theme.
Color readablePostTextColor(BuildContext context, Color color) =>
    _contrastSafeColor(context, color);

Color? _parseCssColor(String value) {
  final v = value.trim().toLowerCase();
  if (v.startsWith('#')) {
    final hex = v.substring(1);
    if (hex.length == 3) {
      final r = int.parse(hex[0] * 2, radix: 16);
      final g = int.parse(hex[1] * 2, radix: 16);
      final b = int.parse(hex[2] * 2, radix: 16);
      return Color.fromARGB(255, r, g, b);
    }
    if (hex.length == 6) {
      return Color(int.parse('ff$hex', radix: 16));
    }
    if (hex.length == 8) {
      return Color(int.parse(hex, radix: 16));
    }
    return null;
  }
  final rgbMatch = RegExp(
    r'^rgba?\(\s*([0-9]+)\s*,\s*([0-9]+)\s*,\s*([0-9]+)(?:\s*,\s*([0-9.]+))?\s*\)$',
  ).firstMatch(v);
  if (rgbMatch != null) {
    final r = int.parse(rgbMatch.group(1)!);
    final g = int.parse(rgbMatch.group(2)!);
    final b = int.parse(rgbMatch.group(3)!);
    final a = double.tryParse(rgbMatch.group(4) ?? '1') ?? 1.0;
    return Color.fromARGB((a * 255).round(), r, g, b);
  }
  return _cssNamedColors[v];
}

/// Every CSS colour name. `transparent` is left out on purpose: text nobody
/// can see is drawn in the normal text colour instead.
const _cssNamedColors = <String, Color>{
  'aliceblue': Color(0xfff0f8ff),
  'antiquewhite': Color(0xfffaebd7),
  'aqua': Color(0xff00ffff),
  'aquamarine': Color(0xff7fffd4),
  'azure': Color(0xfff0ffff),
  'beige': Color(0xfff5f5dc),
  'bisque': Color(0xffffe4c4),
  'black': Color(0xff000000),
  'blanchedalmond': Color(0xffffebcd),
  'blue': Color(0xff0000ff),
  'blueviolet': Color(0xff8a2be2),
  'brown': Color(0xffa52a2a),
  'burlywood': Color(0xffdeb887),
  'cadetblue': Color(0xff5f9ea0),
  'chartreuse': Color(0xff7fff00),
  'chocolate': Color(0xffd2691e),
  'coral': Color(0xffff7f50),
  'cornflowerblue': Color(0xff6495ed),
  'cornsilk': Color(0xfffff8dc),
  'crimson': Color(0xffdc143c),
  'cyan': Color(0xff00ffff),
  'darkblue': Color(0xff00008b),
  'darkcyan': Color(0xff008b8b),
  'darkgoldenrod': Color(0xffb8860b),
  'darkgray': Color(0xffa9a9a9),
  'darkgreen': Color(0xff006400),
  'darkgrey': Color(0xffa9a9a9),
  'darkkhaki': Color(0xffbdb76b),
  'darkmagenta': Color(0xff8b008b),
  'darkolivegreen': Color(0xff556b2f),
  'darkorange': Color(0xffff8c00),
  'darkorchid': Color(0xff9932cc),
  'darkred': Color(0xff8b0000),
  'darksalmon': Color(0xffe9967a),
  'darkseagreen': Color(0xff8fbc8f),
  'darkslateblue': Color(0xff483d8b),
  'darkslategray': Color(0xff2f4f4f),
  'darkslategrey': Color(0xff2f4f4f),
  'darkturquoise': Color(0xff00ced1),
  'darkviolet': Color(0xff9400d3),
  'deeppink': Color(0xffff1493),
  'deepskyblue': Color(0xff00bfff),
  'dimgray': Color(0xff696969),
  'dimgrey': Color(0xff696969),
  'dodgerblue': Color(0xff1e90ff),
  'firebrick': Color(0xffb22222),
  'floralwhite': Color(0xfffffaf0),
  'forestgreen': Color(0xff228b22),
  'fuchsia': Color(0xffff00ff),
  'gainsboro': Color(0xffdcdcdc),
  'ghostwhite': Color(0xfff8f8ff),
  'gold': Color(0xffffd700),
  'goldenrod': Color(0xffdaa520),
  'gray': Color(0xff808080),
  'green': Color(0xff008000),
  'greenyellow': Color(0xffadff2f),
  'grey': Color(0xff808080),
  'honeydew': Color(0xfff0fff0),
  'hotpink': Color(0xffff69b4),
  'indianred': Color(0xffcd5c5c),
  'indigo': Color(0xff4b0082),
  'ivory': Color(0xfffffff0),
  'khaki': Color(0xfff0e68c),
  'lavender': Color(0xffe6e6fa),
  'lavenderblush': Color(0xfffff0f5),
  'lawngreen': Color(0xff7cfc00),
  'lemonchiffon': Color(0xfffffacd),
  'lightblue': Color(0xffadd8e6),
  'lightcoral': Color(0xfff08080),
  'lightcyan': Color(0xffe0ffff),
  'lightgoldenrodyellow': Color(0xfffafad2),
  'lightgray': Color(0xffd3d3d3),
  'lightgreen': Color(0xff90ee90),
  'lightgrey': Color(0xffd3d3d3),
  'lightpink': Color(0xffffb6c1),
  'lightsalmon': Color(0xffffa07a),
  'lightseagreen': Color(0xff20b2aa),
  'lightskyblue': Color(0xff87cefa),
  'lightslategray': Color(0xff778899),
  'lightslategrey': Color(0xff778899),
  'lightsteelblue': Color(0xffb0c4de),
  'lightyellow': Color(0xffffffe0),
  'lime': Color(0xff00ff00),
  'limegreen': Color(0xff32cd32),
  'linen': Color(0xfffaf0e6),
  'magenta': Color(0xffff00ff),
  'maroon': Color(0xff800000),
  'mediumaquamarine': Color(0xff66cdaa),
  'mediumblue': Color(0xff0000cd),
  'mediumorchid': Color(0xffba55d3),
  'mediumpurple': Color(0xff9370db),
  'mediumseagreen': Color(0xff3cb371),
  'mediumslateblue': Color(0xff7b68ee),
  'mediumspringgreen': Color(0xff00fa9a),
  'mediumturquoise': Color(0xff48d1cc),
  'mediumvioletred': Color(0xffc71585),
  'midnightblue': Color(0xff191970),
  'mintcream': Color(0xfff5fffa),
  'mistyrose': Color(0xffffe4e1),
  'moccasin': Color(0xffffe4b5),
  'navajowhite': Color(0xffffdead),
  'navy': Color(0xff000080),
  'oldlace': Color(0xfffdf5e6),
  'olive': Color(0xff808000),
  'olivedrab': Color(0xff6b8e23),
  'orange': Color(0xffffa500),
  'orangered': Color(0xffff4500),
  'orchid': Color(0xffda70d6),
  'palegoldenrod': Color(0xffeee8aa),
  'palegreen': Color(0xff98fb98),
  'paleturquoise': Color(0xffafeeee),
  'palevioletred': Color(0xffdb7093),
  'papayawhip': Color(0xffffefd5),
  'peachpuff': Color(0xffffdab9),
  'peru': Color(0xffcd853f),
  'pink': Color(0xffffc0cb),
  'plum': Color(0xffdda0dd),
  'powderblue': Color(0xffb0e0e6),
  'purple': Color(0xff800080),
  'rebeccapurple': Color(0xff663399),
  'red': Color(0xffff0000),
  'rosybrown': Color(0xffbc8f8f),
  'royalblue': Color(0xff4169e1),
  'saddlebrown': Color(0xff8b4513),
  'salmon': Color(0xfffa8072),
  'sandybrown': Color(0xfff4a460),
  'seagreen': Color(0xff2e8b57),
  'seashell': Color(0xfffff5ee),
  'sienna': Color(0xffa0522d),
  'silver': Color(0xffc0c0c0),
  'skyblue': Color(0xff87ceeb),
  'slateblue': Color(0xff6a5acd),
  'slategray': Color(0xff708090),
  'slategrey': Color(0xff708090),
  'snow': Color(0xfffffafa),
  'springgreen': Color(0xff00ff7f),
  'steelblue': Color(0xff4682b4),
  'tan': Color(0xffd2b48c),
  'teal': Color(0xff008080),
  'thistle': Color(0xffd8bfd8),
  'tomato': Color(0xffff6347),
  'turquoise': Color(0xff40e0d0),
  'violet': Color(0xffee82ee),
  'wheat': Color(0xfff5deb3),
  'white': Color(0xffffffff),
  'whitesmoke': Color(0xfff5f5f5),
  'yellow': Color(0xffffff00),
  'yellowgreen': Color(0xff9acd32),
};

/// Resolves a CSS `font-family` value to a [TextStyle] with the appropriate
/// font. Tries GoogleFonts first, then falls back to generic family keywords.
/// Returns `null` if no recognisable font is found (keeps the inherited style).
TextStyle? _resolveFont(String fontFamily, TextStyle base) {
  // CSS font-family can be a comma-separated list of names; try each in order.
  final candidates =
      fontFamily
          .split(',')
          .map((f) => f.trim().replaceAll(RegExp(r'''['"]'''), '').toLowerCase())
          .where((f) => f.isNotEmpty);

  for (final name in candidates) {
    // Generic CSS families → system defaults.
    final generic = _genericFontFamilies[name];
    if (generic != null) {
      return base.copyWith(fontFamily: generic);
    }

    // Exact-match lookup against known GoogleFonts.
    final googleFont = _googleFontBuilders[name];
    if (googleFont != null) {
      final gf = googleFont(base);
      return base.copyWith(
        fontFamily: gf.fontFamily,
        fontFamilyFallback: gf.fontFamilyFallback,
      );
    }
  }
  return null;
}

/// Generic CSS font-family keywords mapped to platform font families.
const _genericFontFamilies = <String, String>{
  'serif': 'serif',
  'sans-serif': 'sans-serif',
  'monospace': 'monospace',
  'cursive': 'cursive',
  'fantasy': 'fantasy',
  'system-ui': 'system-ui',
};

/// Common web/forum font names mapped to GoogleFonts builder functions.
/// Each builder merges the requested family into an existing [TextStyle].
final _googleFontBuilders = <String, TextStyle Function(TextStyle)>{
  // Sans-serif
  'arial': (s) => GoogleFonts.roboto(textStyle: s),
  'helvetica': (s) => GoogleFonts.roboto(textStyle: s),
  'helvetica neue': (s) => GoogleFonts.roboto(textStyle: s),
  'verdana': (s) => GoogleFonts.openSans(textStyle: s),
  'tahoma': (s) => GoogleFonts.openSans(textStyle: s),
  'trebuchet ms': (s) => GoogleFonts.openSans(textStyle: s),
  'calibri': (s) => GoogleFonts.lato(textStyle: s),
  'segoe ui': (s) => GoogleFonts.lato(textStyle: s),
  'roboto': (s) => GoogleFonts.roboto(textStyle: s),
  'open sans': (s) => GoogleFonts.openSans(textStyle: s),
  'lato': (s) => GoogleFonts.lato(textStyle: s),
  'montserrat': (s) => GoogleFonts.montserrat(textStyle: s),
  'nunito': (s) => GoogleFonts.nunito(textStyle: s),
  'poppins': (s) => GoogleFonts.poppins(textStyle: s),
  'inter': (s) => GoogleFonts.inter(textStyle: s),
  'oswald': (s) => GoogleFonts.oswald(textStyle: s),
  'raleway': (s) => GoogleFonts.raleway(textStyle: s),
  'ubuntu': (s) => GoogleFonts.ubuntu(textStyle: s),
  'noto sans': (s) => GoogleFonts.notoSans(textStyle: s),
  'source sans pro': (s) => GoogleFonts.sourceCodePro(textStyle: s),

  // Serif
  'times new roman': (s) => GoogleFonts.playfairDisplay(textStyle: s),
  'times': (s) => GoogleFonts.playfairDisplay(textStyle: s),
  'georgia': (s) => GoogleFonts.merriweather(textStyle: s),
  'garamond': (s) => GoogleFonts.ebGaramond(textStyle: s),
  'palatino': (s) => GoogleFonts.lora(textStyle: s),
  'palatino linotype': (s) => GoogleFonts.lora(textStyle: s),
  'book antiqua': (s) => GoogleFonts.lora(textStyle: s),
  'cambria': (s) => GoogleFonts.merriweather(textStyle: s),
  'playfair display': (s) => GoogleFonts.playfairDisplay(textStyle: s),
  'merriweather': (s) => GoogleFonts.merriweather(textStyle: s),
  'eb garamond': (s) => GoogleFonts.ebGaramond(textStyle: s),
  'lora': (s) => GoogleFonts.lora(textStyle: s),
  'noto serif': (s) => GoogleFonts.notoSerif(textStyle: s),
  'pt serif': (s) => GoogleFonts.ptSerif(textStyle: s),
  'roboto slab': (s) => GoogleFonts.robotoSlab(textStyle: s),
  'source serif pro': (s) => GoogleFonts.sourceSerif4(textStyle: s),

  // Monospace
  'courier new': (s) => GoogleFonts.robotoMono(textStyle: s),
  'courier': (s) => GoogleFonts.robotoMono(textStyle: s),
  'consolas': (s) => GoogleFonts.sourceCodePro(textStyle: s),
  'lucida console': (s) => GoogleFonts.robotoMono(textStyle: s),
  'monaco': (s) => GoogleFonts.sourceCodePro(textStyle: s),
  'andale mono': (s) => GoogleFonts.robotoMono(textStyle: s),
  'roboto mono': (s) => GoogleFonts.robotoMono(textStyle: s),
  'source code pro': (s) => GoogleFonts.sourceCodePro(textStyle: s),
  'fira code': (s) => GoogleFonts.firaCode(textStyle: s),
  'jetbrains mono': (s) => GoogleFonts.jetBrainsMono(textStyle: s),

  // Display / Decorative
  'impact': (s) => GoogleFonts.oswald(textStyle: s),
  'comic sans ms': (s) => GoogleFonts.comicNeue(textStyle: s),
  'comic sans': (s) => GoogleFonts.comicNeue(textStyle: s),
  'comic neue': (s) => GoogleFonts.comicNeue(textStyle: s),
  'lobster': (s) => GoogleFonts.lobster(textStyle: s),
  'pacifico': (s) => GoogleFonts.pacifico(textStyle: s),
  'dancing script': (s) => GoogleFonts.dancingScript(textStyle: s),
};

/// Returns [color] if it has reasonable contrast against the current theme's
/// surface, otherwise returns the theme's body text color.
Color _contrastSafeColor(BuildContext context, Color color) {
  final theme = Theme.of(context);
  final surface = theme.colorScheme.surface;
  final ratio = _contrastRatio(color, surface);
  if (ratio < 2.5) {
    return theme.textTheme.bodyMedium?.color ?? theme.colorScheme.onSurface;
  }
  return color;
}

double _contrastRatio(Color a, Color b) {
  final la = _relativeLuminance(a);
  final lb = _relativeLuminance(b);
  final brighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (brighter + 0.05) / (darker + 0.05);
}

double _relativeLuminance(Color c) {
  double ch(int v) {
    final s = v / 255.0;
    return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  // ignore: deprecated_member_use
  final r = ch(c.red);
  // ignore: deprecated_member_use
  final g = ch(c.green);
  // ignore: deprecated_member_use
  final b = ch(c.blue);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// Wraps a child widget with mouse hover (for the URL bar) and tap handling.
class _LinkWrapper extends StatelessWidget {
  final String url;
  final VoidCallback onTap;
  final void Function(String? href) onHover;
  final Widget child;

  const _LinkWrapper({
    required this.url,
    required this.onTap,
    required this.onHover,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // SelectionContainer.disabled prevents SelectionArea from claiming
    // the cursor (text/I-beam) over this region, so MouseRegion's click
    // cursor takes effect.
    return SelectionContainer.disabled(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => onHover(url),
        onExit: (_) => onHover(null),
        child: GestureDetector(onTap: onTap, child: child),
      ),
    );
  }
}

/// Returns true if [el] contains only `<img>` elements and whitespace text.
bool _containsOnlyImages(dom.Element el) {
  for (final child in el.nodes) {
    if (child is dom.Text) {
      if (child.text.trim().isNotEmpty) return false;
    } else if (child is dom.Element) {
      if (child.localName?.toLowerCase() != 'img') return false;
    }
  }
  return el.nodes.any(
    (n) => n is dom.Element && n.localName?.toLowerCase() == 'img',
  );
}

/// Heuristic: does [url] likely point to an SVG image?
bool _isSvgUrl(String url) {
  try {
    final uri = Uri.parse(url);
    final path = uri.path.toLowerCase();
    if (path.endsWith('.svg')) return true;
    // img.shields.io always returns SVGs.
    if (uri.host.contains('shields.io')) return true;
    return false;
  } catch (_) {
    return false;
  }
}

/// The address of a shields.io badge as a PNG, or null when [url] is not one.
///
/// A shields.io SVG writes its text ten times too big and scales it down. The
/// SVG reader used here ignores that scaling, so the letters come out huge
/// and cut off. shields.io serves every badge as a PNG too, at the same path
/// on raster.shields.io.
String? _shieldsBadgeAsPng(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  if (uri.host != 'img.shields.io' && uri.host != 'shields.io') return null;
  return uri.replace(host: 'raster.shields.io').toString();
}

/// [url] made absolute against [baseUrl], the way the post's pictures and
/// links are.
String resolvePostUrl(String url, String? baseUrl) =>
    _resolveUrl(url, baseUrl);

/// True when [url] points at an SVG. The post draws these, but they aren't
/// offered in the picture viewer or the gallery.
bool isSvgPictureUrl(String url) => _isSvgUrl(url);

String _resolveUrl(String url, String? baseUrl) {
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  if (baseUrl == null) return url;
  try {
    final base = Uri.parse(baseUrl);
    return base.resolve(url).toString();
  } catch (_) {
    return url;
  }
}

class _InlineImage extends StatelessWidget {
  final String url;
  final String? alt;

  /// Called when the picture is clicked. Null inside a link, where the link
  /// gets the click.
  final VoidCallback? onTap;

  const _InlineImage({required this.url, this.alt, this.onTap});

  static const _constrainedBox = BoxConstraints(maxWidth: 640, maxHeight: 480);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final badgeAsPng = _shieldsBadgeAsPng(this.url);
    final url = badgeAsPng ?? this.url;
    if (badgeAsPng == null && _isSvgUrl(url)) {
      // Mostly badges, e.g. "Download" or "Discord" buttons. Falls back to a
      // label when the picture can't be loaded or read.
      return ConstrainedBox(
        constraints: _constrainedBox,
        child: SvgPicture.network(
          url,
          placeholderBuilder: (_) => const SizedBox(width: 16, height: 16),
          errorBuilder: (_, _, _) => _svgFallback(theme),
        ),
      );
    }

    Widget result = ConstrainedBox(
      constraints: _constrainedBox,
      child: Image.network(
        url,
        fit: BoxFit.scaleDown,
        errorBuilder: (_, _, _) => _errorFallback(theme),
        loadingBuilder: (ctx, child, progress) {
          if (progress == null) return child;
          return const SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: ThemedCircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
      ),
    );

    if (onTap != null) {
      // SelectionContainer.disabled prevents SelectableText.rich from
      // swallowing taps on this WidgetSpan (same fix as _LinkWrapper).
      result = SelectionContainer.disabled(
        child: MouseRegion(
          cursor: SystemMouseCursors.zoomIn,
          child: GestureDetector(onTap: onTap, child: result),
        ),
      );
    }

    return result;
  }

  Widget _svgFallback(ThemeData theme) {
    // Show a compact badge with alt text or a generic label.
    final altText = alt;
    final label = (altText != null && altText.isNotEmpty)
        ? altText
        : 'SVG Image';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: theme.dividerColor, width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_outlined, size: 14, color: theme.hintColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(color: theme.hintColor),
          ),
        ],
      ),
    );
  }

  Widget _errorFallback(ThemeData theme) {
    final altText = alt;
    if (altText != null && altText.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.0),
        child: Text(
          altText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.hintColor,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(4.0),
      child: Icon(
        Icons.broken_image_outlined,
        size: 24,
        color: theme.disabledColor,
      ),
    );
  }
}
