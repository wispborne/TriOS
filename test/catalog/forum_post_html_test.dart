import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';
import 'package:trios/catalog/forum_post_dialog/html_to_widgets.dart';
import 'package:trios/catalog/forum_post_dialog/inline_span_builder.dart';
import 'package:trios/catalog/forum_post_dialog/post_table_style.dart';
import 'package:trios/catalog/forum_post_dialog/spoiler_block.dart';

/// Tests for drawing forum posts in the new forum's format (SMF 2.1), which
/// the forum moved to in October 2026. The markup in these tests is copied
/// from real posts.

dom.Element _parseElement(String html) =>
    html_parser.parseFragment(html).children.single;

List<dom.Node> _parseNodes(String html) =>
    html_parser.parseFragment(html).nodes.toList();

/// How [nodes] read, with each line break written as `|`.
String _describe(List<dom.Node> nodes) => nodes
    .map((n) => n is dom.Element && n.localName == 'br' ? '|' : n.text ?? '')
    .join();

/// Draws [html] the way the catalog's Description tab does, and returns the
/// links clicked.
Future<List<String>> _pumpPost(WidgetTester tester, String html) async {
  final tapped = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Builder(
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: htmlToWidgets(
                html,
                context,
                onLinkTap: tapped.add,
                onLinkHover: (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return tapped;
}

/// The plain text of every block of text drawn.
List<String> _drawnText(WidgetTester tester) => tester
    .widgetList<SelectableText>(find.byType(SelectableText))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .toList();

/// The drawn block of text that reads exactly [words].
SelectableText _selectable(WidgetTester tester, String words) =>
    tester.widget<SelectableText>(
      find.ancestor(
        of: find.text(words),
        matching: find.byType(SelectableText),
      ),
    );

/// The size of body text in the drawn post's theme.
double _bodySize(WidgetTester tester) => Theme.of(
  tester.element(find.byType(Scaffold)),
).textTheme.bodyMedium!.fontSize!;

/// The style of the first piece of drawn text that is exactly [words].
TextStyle? _styleOf(WidgetTester tester, String words) {
  TextStyle? found;
  for (final text in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    text.textSpan?.visitChildren((span) {
      if (span is TextSpan && span.text == words) {
        found ??= span.style;
        return false;
      }
      return true;
    });
  }
  return found;
}

void main() {
  group('tidyPostBreaks', () {
    test('removes line breaks at the start and end', () {
      final nodes = _parseNodes('<br><br> Hello<br>world <br>\n<br>');
      expect(_describe(tidyPostBreaks(nodes)), ' Hello|world ');
    });

    test('keeps two line breaks in a row', () {
      final nodes = _parseNodes('One<br><br>Two');
      expect(_describe(tidyPostBreaks(nodes)), 'One||Two');
    });

    test('cuts three or more line breaks in a row down to two', () {
      final nodes = _parseNodes('One<br><br><br><br><br>Two<br><br><br>Three');
      expect(_describe(tidyPostBreaks(nodes)), 'One||Two||Three');
    });

    test('counts breaks with only spaces between them as in a row', () {
      final nodes = _parseNodes('One<br> <br>\n<br> <br>Two');
      expect(
        tidyPostBreaks(nodes).whereType<dom.Element>().length,
        2,
      );
    });

    test('a tag between breaks starts a new count', () {
      final nodes = _parseNodes('One<br><br><b>x</b><br><br><br>Two');
      expect(_describe(tidyPostBreaks(nodes)), 'One||x||Two');
    });

    test('a post of only line breaks leaves nothing', () {
      expect(tidyPostBreaks(_parseNodes('<br> <br>\n')), isEmpty);
    });

    test('an empty list stays empty', () {
      expect(tidyPostBreaks(const []), isEmpty);
    });
  });

  group('postDivAlign', () {
    test('reads the new forum\'s alignment classes', () {
      expect(
        postDivAlign(_parseElement('<div class="centertext">x</div>')),
        TextAlign.center,
      );
      expect(
        postDivAlign(_parseElement('<div class="righttext">x</div>')),
        TextAlign.right,
      );
      expect(
        postDivAlign(
          _parseElement('<div align="left" class="lefttext">x</div>'),
        ),
        TextAlign.left,
      );
    });

    test('reads the old forum\'s align attribute and style', () {
      expect(
        postDivAlign(_parseElement('<div align="center">x</div>')),
        TextAlign.center,
      );
      expect(
        postDivAlign(_parseElement('<div style="text-align: right;">x</div>')),
        TextAlign.right,
      );
      expect(
        postDivAlign(_parseElement('<div style="TEXT-ALIGN:Center">x</div>')),
        TextAlign.center,
      );
    });

    test('a div that does not say has no alignment', () {
      expect(postDivAlign(_parseElement('<div>x</div>')), isNull);
      expect(
        postDivAlign(_parseElement('<div class="spoiler_content">x</div>')),
        isNull,
      );
      expect(
        postDivAlign(_parseElement('<div style="font-size: 2em">x</div>')),
        isNull,
      );
    });

    test('a class name that only contains an alignment word is not read', () {
      expect(
        postDivAlign(_parseElement('<div class="notcentertext">x</div>')),
        isNull,
      );
    });
  });

  group('postCodeText', () {
    test('keeps line breaks and drops blank lines at the start and end', () {
      final code = _parseElement(
        '<code class="bbc_code"><br>---=== &nbsp;Version 11 ===---<br><br>'
        '1. random universe<br>1.1. 96 systems<br><br></code>',
      );
      expect(
        postCodeText(code),
        '---=== \u00a0Version 11 ===---\n\n1. random universe\n1.1. 96 systems',
      );
    });

    test('keeps the text of tags inside the code', () {
      final code = _parseElement(
        '<pre><code><span class="hljs-keyword">val</span> x = 1</code></pre>',
      );
      expect(postCodeText(code), 'val x = 1');
    });

    test('keeps the spaces at the start of the first line', () {
      final code = _parseElement('<code class="bbc_code">  indented</code>');
      expect(postCodeText(code), '  indented');
    });
  });

  group('youTubeWatchUrl', () {
    test('turns an embed into the video page', () {
      expect(
        youTubeWatchUrl(
          'https://www.youtube.com/embed/B1bSBTUprS0'
          '?origin=https://fractalsoftworks.com&wmode=opaque',
        ),
        'https://www.youtube.com/watch?v=B1bSBTUprS0',
      );
    });

    test('reads embeds written without https: and from youtube-nocookie', () {
      expect(
        youTubeWatchUrl('//www.youtube.com/embed/Yq16EzJ-jQo'),
        'https://www.youtube.com/watch?v=Yq16EzJ-jQo',
      );
      expect(
        youTubeWatchUrl('https://youtube-nocookie.com/embed/Yq16EzJ-jQo'),
        'https://www.youtube.com/watch?v=Yq16EzJ-jQo',
      );
    });

    test('anything else is not a YouTube embed', () {
      expect(youTubeWatchUrl(null), isNull);
      expect(youTubeWatchUrl(''), isNull);
      expect(youTubeWatchUrl('https://player.vimeo.com/video/12345'), isNull);
      expect(
        youTubeWatchUrl('https://www.youtube.com/watch?v=Yq16EzJ-jQo'),
        isNull,
      );
      expect(youTubeWatchUrl('https://www.youtube.com/embed/short'), isNull);
    });
  });

  group('parsePostCssColor', () {
    test('knows every CSS colour name the forum uses', () {
      expect(parsePostCssColor('red'), const Color(0xffff0000));
      expect(parsePostCssColor('limegreen'), const Color(0xff32cd32));
      expect(parsePostCssColor('lightgrey'), const Color(0xffd3d3d3));
      expect(parsePostCssColor('tan'), const Color(0xffd2b48c));
      expect(parsePostCssColor('beige'), const Color(0xfff5f5dc));
      expect(parsePostCssColor('darkgreen'), const Color(0xff006400));
      expect(parsePostCssColor('dodgerblue'), const Color(0xff1e90ff));
      expect(parsePostCssColor('salmon'), const Color(0xfffa8072));
    });

    test('reads names in any case and with spaces round them', () {
      expect(parsePostCssColor(' DodgerBlue '), const Color(0xff1e90ff));
    });

    test('reads hex and rgb colours', () {
      expect(parsePostCssColor('#abc'), const Color(0xffaabbcc));
      expect(parsePostCssColor('#1e90ff'), const Color(0xff1e90ff));
      expect(parsePostCssColor('rgb(0, 29, 53)'), const Color(0xff001d35));
    });

    test('a colour nobody can see, or one it cannot read, is null', () {
      expect(parsePostCssColor('transparent'), isNull);
      expect(parsePostCssColor('not-a-colour'), isNull);
    });
  });

  group('htmlToWidgets with the new forum format', () {
    testWidgets('a spoiler starts shut, titled by its summary', (tester) async {
      await _pumpPost(
        tester,
        'GIFS:<br><details class="bbc_spoiler"><summary>SCREENSHOTS</summary>'
        '<div class="spoiler_content">Hidden words</div></details>',
      );

      expect(find.byType(SpoilerBlock), findsOneWidget);
      expect(find.text('SCREENSHOTS'), findsOneWidget);
      expect(find.textContaining('Hidden words'), findsNothing);

      await tester.tap(find.text('SCREENSHOTS'));
      await tester.pump();
      expect(find.textContaining('Hidden words'), findsOneWidget);
    });

    testWidgets('a spoiler with no title is called "Spoiler"', (tester) async {
      await _pumpPost(
        tester,
        '<details class="bbc_spoiler"><summary> </summary>'
        '<div class="spoiler_content">Hidden</div></details>',
      );
      expect(find.text('Spoiler'), findsOneWidget);
    });

    testWidgets('an open spoiler starts open', (tester) async {
      await _pumpPost(
        tester,
        '<details class="bbc_spoiler" open><summary>Spoiler</summary>'
        '<div class="spoiler_content">Shown words</div></details>',
      );
      expect(find.textContaining('Shown words'), findsOneWidget);
    });

    testWidgets('a spoiler does not start with blank lines', (tester) async {
      await _pumpPost(
        tester,
        '<details class="bbc_spoiler" open><summary>Spoiler</summary>'
        '<div class="spoiler_content"><br><br>First line<br><br><br><br>'
        'Second line<br><br></div></details>',
      );
      expect(_drawnText(tester), ['First line\n\nSecond line']);
    });

    testWidgets('spoilers inside spoilers open one at a time', (tester) async {
      await _pumpPost(
        tester,
        '<details class="bbc_spoiler"><summary>Outer</summary>'
        '<div class="spoiler_content">Outer words<br>'
        '<details class="bbc_spoiler"><summary>Inner</summary>'
        '<div class="spoiler_content">Inner words</div></details>'
        '</div></details>',
      );
      await tester.tap(find.text('Outer'));
      await tester.pump();
      expect(find.textContaining('Outer words'), findsOneWidget);
      expect(find.text('Inner'), findsOneWidget);
      expect(find.textContaining('Inner words'), findsNothing);
    });

    testWidgets('the old forum\'s spoiler still works', (tester) async {
      await _pumpPost(
        tester,
        '<div class="sp-wrap sp-wrap-default"><div class="sp-head">Old one'
        '</div><div class="sp-body folded">Old words<div class="sp-foot">'
        '[close]</div></div></div>',
      );
      expect(find.text('Old one'), findsOneWidget);
      await tester.tap(find.text('Old one'));
      await tester.pump();
      expect(find.textContaining('Old words'), findsOneWidget);
      expect(find.textContaining('[close]'), findsNothing);
    });

    testWidgets('a code block drops the forum\'s header and keeps its lines', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        'Before<br><br><div class="codeheader"><span class="code floatleft">'
        'Code</span> <a class="codeoperation smf_select_text">Select</a> '
        '<a class="codeoperation smf_expand_code hidden" '
        'data-shrink-txt="Shrink" data-expand-txt="Expand">Expand</a></div>'
        '<code class="bbc_code"><br>Changelog:<br>Added a ship<br></code>'
        'After',
      );

      // The second line break before the block is a blank line, as on the
      // forum. The first only ends the line.
      expect(_drawnText(tester), [
        'Before\n',
        'Changelog:\nAdded a ship',
        'After',
      ]);
      expect(find.textContaining('Select'), findsNothing);
      expect(find.textContaining('Expand'), findsNothing);
      expect(
        _selectable(tester, 'Changelog:\nAdded a ship').style?.fontFamily,
        'monospace',
      );
    });

    testWidgets('a quote that names nobody does not say "Quote"', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<blockquote class="bbc_standard_quote"><cite>Quote</cite>'
        'Quoted words</blockquote>',
      );
      expect(_drawnText(tester), ['Quoted words']);
    });

    testWidgets('a quote keeps the name of who is quoted', (tester) async {
      await _pumpPost(
        tester,
        '<blockquote class="bbc_standard_quote"><cite>Quote from: Bal-Sagoth'
        '</cite>Behold these repositories</blockquote>',
      );
      expect(_drawnText(tester), [
        'Quote from: Bal-Sagoth',
        'Behold these repositories',
      ]);
    });

    testWidgets('a list numbered with a style is drawn numbered', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<ul class="bbc_list" style="list-style-type: decimal;"><br>'
        '<li>Navigate to the folder</li><li>Rename the file</li></ul>',
      );
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('•'), findsNothing);
    });

    testWidgets('a plain list is drawn with bullets', (tester) async {
      await _pumpPost(
        tester,
        '<ul class="bbc_list"><li type="disc">Easy</li>'
        '<li type="disc">Regular</li></ul>',
      );
      expect(find.text('•'), findsNWidgets(2));
      expect(find.text('1.'), findsNothing);
    });

    testWidgets('centred and right-aligned blocks line up', (tester) async {
      await _pumpPost(
        tester,
        '<div class="centertext">Middle</div>'
        '<div class="righttext">Right side</div>'
        '<div class="lefttext">Left side</div>',
      );

      Alignment? alignOf(String words) => tester
          .widgetList<Align>(
            find.ancestor(of: find.text(words), matching: find.byType(Align)),
          )
          .map((a) => a.alignment)
          .whereType<Alignment>()
          .firstOrNull;

      expect(alignOf('Middle'), Alignment.center);
      expect(
        _selectable(tester, 'Middle').textAlign,
        TextAlign.center,
      );
      expect(alignOf('Right side'), Alignment.centerRight);
      expect(
        _selectable(tester, 'Right side').textAlign,
        TextAlign.right,
      );
      expect(
        _selectable(tester, 'Left side').textAlign,
        TextAlign.left,
      );
    });

    testWidgets('typewriter text is drawn in a monospace font', (tester) async {
      await _pumpPost(
        tester,
        'Run <span class="monospace">gradlew build</span> first.',
      );
      expect(_styleOf(tester, 'gradlew build')?.fontFamily, 'monospace');
      expect(_styleOf(tester, 'Run ')?.fontFamily, isNot('monospace'));
    });

    testWidgets('a colour name the old list missed is drawn in its colour', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<span style="color: dodgerblue;" class="bbc_color">Blue words</span>',
      );
      expect(_styleOf(tester, 'Blue words')?.color, const Color(0xff1e90ff));
    });

    testWidgets('a YouTube video is its preview picture, and opens its page', (
      tester,
    ) async {
      final tapped = await _pumpPost(
        tester,
        '<div class="videocontainer"><div><iframe frameborder="0" '
        'src="https://www.youtube.com/embed/B1bSBTUprS0?origin=https://'
        'fractalsoftworks.com&amp;wmode=opaque" data-youtube-id="B1bSBTUprS0" '
        'allowfullscreen="" loading="lazy"></iframe></div></div>',
      );

      expect(find.textContaining('Embedded video'), findsNothing);
      final preview = tester.widget<Image>(find.byType(Image));
      expect(
        (preview.image as NetworkImage).url,
        'https://i.ytimg.com/vi/B1bSBTUprS0/hqdefault.jpg',
      );
      final box = tester.getSize(find.byType(AspectRatio));
      expect(box.width, lessThanOrEqualTo(640));
      expect(box.width / box.height, closeTo(16 / 9, 0.01));

      await tester.tap(find.byIcon(Icons.play_arrow));
      expect(tapped, ['https://www.youtube.com/watch?v=B1bSBTUprS0']);
    });

    testWidgets('a video somewhere else opens its own address', (
      tester,
    ) async {
      final tapped = await _pumpPost(
        tester,
        '<iframe src="https://player.vimeo.com/video/12345"></iframe>',
      );
      await tester.tap(find.textContaining('Embedded video'));
      expect(tapped, ['https://player.vimeo.com/video/12345']);
    });

    testWidgets('a line break just before a block adds no blank line', (
      tester,
    ) async {
      await _pumpPost(tester, 'Words<br><div>Block</div>More');
      expect(_drawnText(tester), ['Words', 'Block', 'More']);
    });

    testWidgets('the post does not start or end with blank lines', (
      tester,
    ) async {
      await _pumpPost(tester, '<br><br>\n\t<br>Words<br><br>');
      expect(_drawnText(tester), ['Words']);
    });
  });

  group('postFontSizeScale', () {
    test('puts the forum\'s point sizes into four steps', () {
      expect(postFontSizeScale('6pt'), 0.85);
      expect(postFontSizeScale('8pt'), 0.85);
      expect(postFontSizeScale('10pt'), isNull);
      expect(postFontSizeScale('12pt'), 1.15);
      expect(postFontSizeScale('14pt'), 1.35);
      expect(postFontSizeScale('16pt'), 1.35);
      expect(postFontSizeScale('18pt'), 2.0);
      expect(postFontSizeScale('36pt'), 2.0);
      expect(postFontSizeScale('48pt'), 2.0);
    });

    test('steps change at 9.5, 11, 13 and 17 points', () {
      expect(postFontSizeScale('9.4pt'), 0.85);
      expect(postFontSizeScale('9.5pt'), isNull);
      expect(postFontSizeScale('10.9pt'), isNull);
      expect(postFontSizeScale('11pt'), 1.15);
      expect(postFontSizeScale('12.9pt'), 1.15);
      expect(postFontSizeScale('13pt'), 1.35);
      expect(postFontSizeScale('16.9pt'), 1.35);
      expect(postFontSizeScale('17pt'), 2.0);
    });

    test('reads pixels, ems and named sizes', () {
      // 16px is 12pt.
      expect(postFontSizeScale('16px'), 1.15);
      // The forum's body is 10pt, so 1.45em is 14.5pt.
      expect(postFontSizeScale('1.45em'), 1.35);
      expect(postFontSizeScale('0.7em'), 0.85);
      expect(postFontSizeScale('1em'), isNull);
      expect(postFontSizeScale('2.65em'), 2.0);
      expect(postFontSizeScale('medium'), 1.15);
      expect(postFontSizeScale('x-large'), 2.0);
      expect(postFontSizeScale(' 14PT '), 1.35);
    });

    test('a size it cannot read is ordinary text', () {
      expect(postFontSizeScale(''), isNull);
      expect(postFontSizeScale('huge'), isNull);
      expect(postFontSizeScale('12'), isNull);
      expect(postFontSizeScale('calc(1em + 2px)'), isNull);
    });
  });

  group('font sizes in a post', () {
    testWidgets('very big text is drawn at twice the body size, no bigger', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<span style="font-size: 18pt;" class="bbc_size">Title</span> '
        '<span style="font-size: 48pt;" class="bbc_size">Huge</span>',
      );
      final body = _bodySize(tester);
      expect(_styleOf(tester, 'Title')?.fontSize, body * 2);
      expect(_styleOf(tester, 'Huge')?.fontSize, body * 2);
    });

    testWidgets('a size inside another size does not grow twice', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<span style="font-size: 14pt;" class="bbc_size">Outer '
        '<span style="font-size: 14pt;" class="bbc_size">Inner</span></span>',
      );
      final body = _bodySize(tester);
      expect(_styleOf(tester, 'Inner')?.fontSize, body * 1.35);
    });

    testWidgets('ordinary-sized text inside big text stays big', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<span style="font-size: 18pt;" class="bbc_size">'
        '<span style="font-size: 10pt;" class="bbc_size">Still big</span>'
        '</span>',
      );
      final body = _bodySize(tester);
      expect(_styleOf(tester, 'Still big')?.fontSize, body * 2);
    });
  });

  group('spoilerTagsAsHtml', () {
    test('a pair of spoiler tags becomes a shut spoiler', () {
      expect(
        spoilerTagsAsHtml('a[spoiler]hidden[/spoiler]b'),
        'a<div class="sp-wrap"><div class="sp-head"></div>'
        '<div class="sp-body folded">hidden</div></div>b',
      );
    });

    test('a titled spoiler keeps its title, without quotes', () {
      expect(
        spoilerTagsAsHtml('[spoiler="Ship list"]x[/spoiler]'),
        contains('<div class="sp-head">Ship list</div>'),
      );
      expect(
        spoilerTagsAsHtml("[SPOILER='Old <b>']x[/SPOILER]"),
        contains('<div class="sp-head">Old &lt;b&gt;</div>'),
      );
    });

    test('tags that do not pair up stay as text', () {
      expect(
        spoilerTagsAsHtml('[spoiler]never closed'),
        '[spoiler]never closed',
      );
      expect(
        spoilerTagsAsHtml('nothing open[/spoiler]'),
        'nothing open[/spoiler]',
      );
    });

    test('four opened and three closed pairs up the inner three', () {
      final result = spoilerTagsAsHtml(
        '[spoiler=A]a[spoiler=B]b[/spoiler][spoiler=C]c[/spoiler]'
        '[spoiler=D]d[/spoiler]',
      );
      expect(result, startsWith('[spoiler=A]a'));
      expect('sp-wrap'.allMatches(result).length, 3);
      expect(result, isNot(contains('[/spoiler]')));
    });

    test('a pair that would cut through other tags stays as text', () {
      const html = '<b>[spoiler]bold</b> words[/spoiler]';
      expect(spoilerTagsAsHtml(html), html);
    });

    test('tags that close themselves do not stop a pair', () {
      expect(
        spoilerTagsAsHtml('[spoiler]a<br>b<img src="x"><hr/>[/spoiler]'),
        contains('sp-body folded">a<br>b<img src="x"><hr/></div>'),
      );
    });

    test('a post with no spoiler tags is not changed', () {
      const html = '<p>[b]not a spoiler[/b]</p>';
      expect(spoilerTagsAsHtml(html), html);
    });

    testWidgets('spoiler tags left as text are drawn as a shut spoiler', (
      tester,
    ) async {
      await _pumpPost(tester, 'Before[spoiler=Notes]Secret[/spoiler]After');
      expect(find.text('Notes'), findsOneWidget);
      expect(find.textContaining('Secret'), findsNothing);
      expect(find.textContaining('[spoiler'), findsNothing);
      await tester.tap(find.text('Notes'));
      await tester.pump();
      expect(find.textContaining('Secret'), findsOneWidget);
    });
  });

  group('postTablePartStyle', () {
    test('a plain table has no style', () {
      final table = _parseElement(
        '<table class="bbc_table"><tbody><tr><td style="width: 50%">x</td>'
        '</tr></tbody></table>',
      );
      final style = postTablePartStyle(table);
      expect(style.background, isNull);
      expect(style.line, isNull);
      expect(style.padding, isNull);
      expect(style.round, isNull);
      expect(style.width, isNull);
      expect(postTablePartStyle(table.querySelector('td')!).width, isNull);
    });

    test('reads a complex table\'s settings', () {
      final table = _parseElement(
        '<table class="bbc_table ct_table" style="--ct-bg:#f2e5c6;'
        '--ct-border:#c8c8c8;--ct-pad:3px 10px;--ct-round:12px;width:100%">'
        '<tbody><tr style="--ct-tr-bg:#dcdcdc"><td style="--ct-td-color:'
        '#6e5200;--ct-td-bg:#ffffff;--ct-td-pad:14px;width:190px">x</td>'
        '</tr></tbody></table>',
      );
      final style = postTablePartStyle(table);
      expect(style.background, const Color(0xfff2e5c6));
      expect(style.line, const Color(0xffc8c8c8));
      expect(
        style.padding,
        const EdgeInsets.symmetric(vertical: 3, horizontal: 10),
      );
      expect(style.round, 12);
      expect(style.width, const PostTableWidth.percent(100));

      expect(
        postTablePartStyle(table.querySelector('tr')!).background,
        const Color(0xffdcdcdc),
      );

      final cell = postTablePartStyle(table.querySelector('td')!);
      expect(cell.textColor, const Color(0xff6e5200));
      expect(cell.background, const Color(0xffffffff));
      expect(cell.padding, const EdgeInsets.all(14));
      expect(cell.width, const PostTableWidth.pixels(190));
    });

    test('reads padding written with three and four sizes', () {
      EdgeInsets? padding(String pad) => postTablePartStyle(
        _parseElement(
          '<table class="ct_table" style="--ct-pad:$pad"><tr><td>x</td></tr>'
          '</table>',
        ),
      ).padding;
      expect(padding('1px 2px 3px'), const EdgeInsets.fromLTRB(2, 1, 2, 3));
      expect(padding('1px 2px 3px 4px'), const EdgeInsets.fromLTRB(4, 1, 2, 3));
      expect(padding('0'), EdgeInsets.zero);
    });

    test('leaves out sizes that are too big or cannot be read', () {
      final table = _parseElement(
        '<table class="ct_table" style="--ct-pad:41px;--ct-round:50px;'
        'width:1200px"><tr><td style="width:150%;--ct-td-pad:1em">x</td></tr>'
        '</table>',
      );
      final style = postTablePartStyle(table);
      expect(style.padding, isNull);
      expect(style.round, isNull);
      expect(style.width, isNull);
      final cell = postTablePartStyle(table.querySelector('td')!);
      expect(cell.width, isNull);
      expect(cell.padding, isNull);
    });

    test('a background the same as what is behind it is left out', () {
      final table = _parseElement(
        '<table class="ct_table" style="--ct-bg:#ececec"><tr '
        'style="--ct-tr-bg:#ECECEC"><td style="--ct-td-bg:#ececec">x</td>'
        '<td style="--ct-td-bg:#ffffff">y</td></tr></table>',
      );
      expect(postTablePartStyle(table).background, const Color(0xffececec));
      expect(postTablePartStyle(table.querySelector('tr')!).background, isNull);
      final cells = table.querySelectorAll('td');
      expect(postTablePartStyle(cells[0]).background, isNull);
      expect(postTablePartStyle(cells[1]).background, const Color(0xffffffff));
    });

    test('a cell line the colour of what is behind it is left out', () {
      final table = _parseElement(
        '<table class="ct_table" style="--ct-bg:#ececec"><tr>'
        '<td style="--ct-td-border:#ececec">hidden</td>'
        '<td style="--ct-td-border:#ff0000">shown</td>'
        '<td style="--ct-td-bg:#ffffff;--ct-td-border:#ffffff">own</td>'
        '</tr></table>',
      );
      final cells = table.querySelectorAll('td');
      expect(postTablePartStyle(cells[0]).line, isNull);
      expect(postTablePartStyle(cells[1]).line, const Color(0xffff0000));
      expect(postTablePartStyle(cells[2]).line, isNull);
    });

    test('the colour behind a table inside another table\'s cell', () {
      final outer = _parseElement(
        '<table class="ct_table" style="--ct-bg:#111111"><tr><td '
        'style="--ct-td-bg:#222222"><table class="ct_table"><tr><td>x</td>'
        '</tr></table></td></tr></table>',
      );
      final inner = outer.querySelectorAll('table').last;
      expect(colourBehindPostTablePart(inner), const Color(0xff222222));
      expect(
        colourBehindPostTablePart(inner.querySelector('td')!),
        const Color(0xff222222),
      );
      expect(colourBehindPostTablePart(outer), isNull);
    });
  });

  group('tables in a post', () {
    testWidgets('a plain table has no lines', (tester) async {
      await _pumpPost(
        tester,
        '<table class="bbc_table"><tbody><tr><td>One</td><td>Two</td></tr>'
        '</tbody></table>',
      );
      expect(tester.widget<Table>(find.byType(Table)).border, isNull);
      expect(find.textContaining('One'), findsOneWidget);
      expect(find.textContaining('Two'), findsOneWidget);
    });

    testWidgets('a complex table has its colours, lines and corners', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<table class="bbc_table ct_table" style="--ct-bg:#ececec;'
        '--ct-border:#c8c8c8;--ct-round:12px;"><tbody><tr><td>Words</td></tr>'
        '</tbody></table>',
      );
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.border?.top.color, const Color(0xffc8c8c8));
      final box = tester.widget<Container>(
        find.ancestor(of: find.byType(Table), matching: find.byType(Container)),
      );
      final decoration = box.decoration! as BoxDecoration;
      // The default test theme is light, where the author's colour shows
      // close to as written.
      expect(
        decoration.color,
        const Color(0xffececec).withValues(alpha: 0.7),
      );
      expect(decoration.borderRadius, BorderRadius.circular(12));
    });

    testWidgets('a cell is drawn in its text colour', (tester) async {
      await _pumpPost(
        tester,
        '<table class="bbc_table ct_table" style="--ct-bg:#d6e8d4;"><tbody>'
        '<tr><td style="--ct-td-color:#1d5e1d;"><b>Safe to add</b></td></tr>'
        '</tbody></table>',
      );
      final text = _selectable(tester, 'Safe to add');
      expect(
        text.textSpan?.style?.color ?? text.style?.color,
        const Color(0xff1d5e1d),
      );
    });

    testWidgets('a row of labels is as wide as the labels, not the page', (
      tester,
    ) async {
      // The "Needs a new game" labels from the Industrial.Evolution post.
      await _pumpPost(
        tester,
        '<div class="centertext"><table class="bbc_table"><tbody><tr><td>'
        '<table class="bbc_table ct_table" style="--ct-bg:#f2e5c6;'
        '--ct-pad:3px 10px;--ct-round:12px;"><tbody><tr><td '
        'style="--ct-td-color:#6e5200;"><b>New game</b></td></tr></tbody>'
        '</table></td><td><table class="bbc_table ct_table" '
        'style="--ct-bg:#d6e8d4;--ct-pad:3px 10px;--ct-round:12px;"><tbody>'
        '<tr><td style="--ct-td-color:#1d5e1d;"><b>Save safe</b></td></tr>'
        '</tbody></table></td></tr></tbody></table></div>',
      );
      expect(tester.takeException(), isNull);
      final page = tester.getSize(find.byType(Scaffold)).width;
      final row = tester.getSize(find.byType(Table).first).width;
      expect(row, lessThan(page / 2));
      // Centred, like the forum.
      final centre = tester.getCenter(find.byType(Table).first).dx;
      expect(centre, closeTo(page / 2, 1));
    });

    testWidgets('a table given a width in percent takes that share', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        '<table class="bbc_table ct_table" style="width:50%"><tbody><tr>'
        '<td>Half</td></tr></tbody></table>',
      );
      final page = tester.getSize(find.byType(Scaffold)).width;
      expect(
        tester.getSize(find.byType(Table)).width,
        closeTo(page / 2, 0.5),
      );
    });

    testWidgets('long cells in a plain table wrap instead of running off', (
      tester,
    ) async {
      final long = List.filled(80, 'word').join(' ');
      await _pumpPost(
        tester,
        '<table class="bbc_table"><tbody><tr><td>$long</td><td>$long</td>'
        '</tr></tbody></table>',
      );
      expect(tester.takeException(), isNull);
      final page = tester.getSize(find.byType(Scaffold)).width;
      expect(
        tester.getSize(find.byType(Table)).width,
        lessThanOrEqualTo(page),
      );
    });
  });
}
