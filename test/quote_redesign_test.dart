import 'package:chh_app/design/quote_tokens.dart';
import 'package:chh_app/design/icons.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/ui/press.dart';
import 'package:chh_app/ui/quote.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _text = '第一行\n第二行\n第三行\n第四行\n第五行\n第六行';

Widget _app(
  Widget child, {
  AppearanceStyle style = AppearanceStyle.cinnabar,
  Brightness brightness = Brightness.light,
  bool reduced = false,
  double scale = 1,
}) => MaterialApp(
  theme: buildAppTheme(brightness, style),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: reduced,
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: SingleChildScrollView(child: SizedBox(width: 320, child: child)),
      ),
    ),
  ),
);

void main() {
  testWidgets('quote expands in place from the whole card', (tester) async {
    await tester.pumpWidget(_app(const QuoteView(author: '合成作者', text: _text)));
    final paragraph = tester.renderObject<RenderParagraph>(
      find
          .descendant(
            of: find.byType(QuoteView),
            matching: find.byType(RichText),
          )
          .first,
    );
    final paragraphOrigin = paragraph.localToGlobal(Offset.zero);
    expect(
      paragraph.size.height,
      lessThan(3 * QuoteTokens.body.fontSize! * QuoteTokens.body.height! + 1),
    );
    final before = tester.getSize(find.byType(QuoteView));
    await tester.tap(find.byType(QuoteView));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      tester.getSize(find.byType(QuoteView)).height,
      greaterThan(before.height),
    );
    expect(paragraph.localToGlobal(Offset.zero), paragraphOrigin);
    await tester.tap(find.byType(QuoteView));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(QuoteView)), before);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('located quote opens instead of expanding', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      _app(
        QuoteView(
          author: '合成作者',
          text: _text,
          timeRaw: '2001-01-02 09:30',
          onOpenReference: () => opened++,
        ),
      ),
    );
    await tester.tap(find.byType(QuoteView));
    await tester.pumpAndSettle();
    expect(opened, 1);
    final press = tester.widget<PressScale>(find.byType(PressScale));
    expect(press.semanticLabel, '查看引用楼层');
    final arrow = tester.widget<Icon>(
      find.descendant(of: find.byType(QuoteView), matching: find.byType(Icon)),
    );
    expect(arrow.icon, AppIcons.forward);
    expect(find.textContaining('2001年'), findsOneWidget);
  });

  testWidgets('signature time follows name and arrow stays right', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        QuoteView(
          author: '合成作者',
          text: '合成正文',
          timeRaw: '2001-01-02 09:30',
          onOpenReference: () {},
        ),
      ),
    );
    final authorRect = tester.getRect(find.text('合成作者'));
    final timeRect = tester.getRect(find.textContaining('2001年'));
    final arrowRect = tester.getRect(find.byType(Icon));
    final rowRect = tester.getRect(find.byType(Row).first);
    expect(timeRect.left - authorRect.right, QuoteTokens.signatureGap);
    expect(arrowRect.right, rowRect.right);
    expect(authorRect.left, rowRect.left + QuoteTokens.avatarSize + 6);
  });

  testWidgets('long author truncates while time stays complete', (
    tester,
  ) async {
    final author = '很长的合成作者名字' * 10;
    await tester.pumpWidget(
      _app(
        QuoteView(
          author: author,
          text: '合成正文',
          timeRaw: '2001-01-02 09:30',
          onOpenReference: () {},
        ),
      ),
    );
    final authorRect = tester.getRect(find.text(author));
    final timeRect = tester.getRect(find.textContaining('2001年'));
    final paragraph = tester.renderObject<RenderParagraph>(find.text(author));
    final unconstrained = TextPainter(
      text: paragraph.text,
      textDirection: TextDirection.ltr,
    )..layout();
    expect(unconstrained.width, greaterThan(authorRect.width));
    unconstrained.dispose();
    expect(timeRect.left - authorRect.right, QuoteTokens.signatureGap);
    expect(timeRect.width, greaterThan(20));
  });

  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      testWidgets('$style $brightness card uses final tokens', (tester) async {
        await tester.pumpWidget(
          _app(
            const QuoteView(author: '很长的合成作者名字', text: _text),
            style: style,
            brightness: brightness,
            reduced: true,
            scale: 2,
          ),
        );
        final tokens = tokensFor(brightness, style);
        final decoration = find
            .descendant(
              of: find.byType(QuoteView),
              matching: find.byType(DecoratedBox),
            )
            .evaluate()
            .map((element) => (element.widget as DecoratedBox).decoration)
            .whereType<BoxDecoration>()
            .where((decoration) => decoration.color == tokens.pressed)
            .first;
        expect(decoration.color, tokens.pressed);
        expect(
          decoration.borderRadius,
          BorderRadius.circular(QuoteTokens.radius),
        );
        final press = tester.widget<PressScale>(find.byType(PressScale));
        expect(press.pressedColor, tokens.fill2);
        expect(press.scale, .985);
        final before = tester.getSize(find.byType(QuoteView)).height;
        await tester.tap(find.byType(QuoteView));
        await tester.pump();
        expect(
          tester.getSize(find.byType(QuoteView)).height,
          greaterThan(before),
        );
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('rich quote content remains usable after opening', (
    tester,
  ) async {
    var activated = 0;
    await tester.pumpWidget(
      _app(
        QuoteView(
          author: '合成作者',
          text: _text,
          expandedContent: Column(
            children: [
              const Text(_text),
              TextButton(
                onPressed: () => activated++,
                child: const Text('合成链接'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('合成链接'), findsNothing);
    await tester.tap(find.byType(QuoteView));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合成链接'));
    expect(activated, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short quote is inert and has no arrow', (tester) async {
    await tester.pumpWidget(_app(const QuoteView(author: '', text: '合成短引用')));
    final quote = tester.widget<QuoteView>(find.byType(QuoteView));
    expect(find.byType(PressScale), findsNothing);
    expect(find.bySemanticsLabel('展开引用'), findsNothing);
    expect(quote.onOpenReference, isNull);
    await tester.tap(find.byType(QuoteView));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('quote body gap follows the signature row', (tester) async {
    await tester.pumpWidget(
      _app(
        QuoteView(author: '合成作者', text: '合成正文', timeRaw: '2001-01-02 09:30'),
      ),
    );
    final gap = find.byWidgetPredicate(
      (widget) => widget is SizedBox && widget.height == QuoteTokens.gap,
    );
    expect(gap, findsOneWidget);
    expect(tester.getSize(gap).height, QuoteTokens.gap);
  });
}
