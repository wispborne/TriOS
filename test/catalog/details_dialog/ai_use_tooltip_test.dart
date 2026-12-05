import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trios/catalog/details_dialog/ai_use_tooltip.dart';
import 'package:trios/catalog/models/catalog_extras.dart';

void main() {
  group('aiUseSentence', () {
    String sentence(
      String area, {
      String? how,
      String? extent,
      bool? isOptional,
    }) => aiUseSentence(
      CatalogAiUseEntry(
        area: area,
        how: how,
        extent: extent,
        isOptional: isOptional,
      ),
    );

    test('says how the part was made', () {
      expect(sentence('code', how: 'generated'), 'Code: AI.');
      expect(sentence('writing', how: 'edited'), 'Writing: AI with human edits.');
      expect(sentence('sprites', how: 'assisted'), 'Sprites: AI-assisted.');
    });

    test('puts the amount before how it was made', () {
      expect(
        sentence('illustrations', how: 'generated', extent: 'some'),
        'Illustrations: partly AI.',
      );
      expect(
        sentence('portraits', how: 'edited', extent: 'all'),
        'Portraits: entirely AI with human edits.',
      );
    });

    test('an amount with no "how" still says AI', () {
      expect(sentence('code', extent: 'most'), 'Code: mostly AI.');
    });

    test('leaves out what the author did not say', () {
      expect(sentence('music'), 'Music.');
    });

    test('marks an optional part', () {
      expect(
        sentence('portraits', how: 'generated', isOptional: true),
        'Portraits: AI. Optional.',
      );
      expect(sentence('voice', isOptional: true), 'Voice. Optional.');
    });

    test('names an unknown part from its key', () {
      expect(sentence('loading_screens'), 'Loading Screens.');
    });
  });

  group('withoutOuterQuotes', () {
    test('takes off quotation marks around the whole quote', () {
      expect(withoutOuterQuotes('"Made with AI."'), 'Made with AI.');
      expect(withoutOuterQuotes('“Made with AI.”'), 'Made with AI.');
      expect(withoutOuterQuotes('  "Two\nlines"  '), 'Two\nlines');
    });

    test('keeps quotation marks inside the quote', () {
      expect(
        withoutOuterQuotes('The "portraits" are AI.'),
        'The "portraits" are AI.',
      );
    });
  });

  group('AiUseTooltip', () {
    Future<void> pump(WidgetTester tester, CatalogAiUse aiUse) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: AiUseTooltip(aiUse: aiUse),
              ),
            ),
          ),
        );

    testWidgets('shows each section with its heading', (tester) async {
      await pump(
        tester,
        CatalogAiUse(
          usesAi: true,
          uses: [
            CatalogAiUseEntry(area: 'code', how: 'generated'),
            CatalogAiUseEntry(
              area: 'illustrations',
              how: 'generated',
              extent: 'some',
            ),
          ],
          tools: ['Claude', 'Midjourney'],
          quote: '"Code written with Claude."',
        ),
      );

      expect(find.text('AI USE'), findsOneWidget);
      expect(find.text('Code: AI.'), findsOneWidget);
      expect(find.text('Illustrations: partly AI.'), findsOneWidget);
      expect(find.text('TOOLS USED'), findsOneWidget);
      expect(find.text('Claude'), findsOneWidget);
      expect(find.text('Midjourney'), findsOneWidget);
      expect(find.text('AI DISCLOSURE'), findsOneWidget);
      expect(find.text('Code written with Claude.'), findsOneWidget);
    });

    testWidgets('leaves out sections with nothing in them', (tester) async {
      await pump(
        tester,
        CatalogAiUse(usesAi: false, quote: 'No AI was used.'),
      );

      expect(find.text('AI USE'), findsNothing);
      expect(find.text('TOOLS USED'), findsNothing);
      expect(find.text('AI DISCLOSURE'), findsOneWidget);
      expect(find.text('No AI was used.'), findsOneWidget);
    });

    testWidgets('a long disclosure wraps instead of widening the tooltip', (
      tester,
    ) async {
      await pump(
        tester,
        CatalogAiUse(usesAi: true, quote: 'word ' * 60),
      );

      expect(
        tester.getSize(find.byType(AiUseTooltip)).width,
        lessThanOrEqualTo(AiUseTooltip.maxWidth),
      );
    });

    test('has nothing to show without uses, tools or a disclosure', () {
      expect(AiUseTooltip.hasContent(CatalogAiUse()), isFalse);
      expect(
        AiUseTooltip.hasContent(CatalogAiUse(usesAi: false, quote: '  ')),
        isFalse,
      );
      expect(
        AiUseTooltip.hasContent(CatalogAiUse(usesAi: false, tools: ['GPT'])),
        isTrue,
      );
      expect(
        AiUseTooltip.hasContent(
          CatalogAiUse(usesAi: true, uses: [CatalogAiUseEntry(area: 'code')]),
        ),
        isTrue,
      );
    });
  });
}
