import 'package:chh_app/design/theme.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/ui/quote.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:chh_app/widgets/rich_content_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Post _post() => Post(
  pid: 20,
  floor: 2,
  author: '合成作者',
  timeRaw: '2026-01-02 03:04',
  content: const [
    QuoteBlock([TextBlock('合成引用正文')], source: '引用作者'),
    TextBlock('合成引用后的正文'),
  ],
);

Widget _app(Widget child) => MaterialApp(
  theme: buildAppTheme(Brightness.light),
  home: Scaffold(
    body: SingleChildScrollView(child: SizedBox(width: 320, child: child)),
  ),
);

void main() {
  testWidgets('whole reply keeps 12dp after a quote', (tester) async {
    await tester.pumpWidget(_app(PostCard(post: _post(), isOpening: false)));
    final quoteBottom = tester.getBottomRight(find.byType(QuoteView)).dy;
    final textTop = tester
        .getTopLeft(find.textContaining('合成引用后的正文', findRichText: true))
        .dy;
    expect(textTop - quoteBottom, 12);
  });

  testWidgets('split opening blocks keep 12dp after a quote', (tester) async {
    final post = _post();
    await tester.pumpWidget(
      _app(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PostCard.block(
              post: post,
              isOpening: true,
              contentBlock: post.content.first,
              contentIndex: 0,
            ),
            PostCard.block(
              post: post,
              isOpening: true,
              contentBlock: post.content.last,
              contentIndex: 1,
              paragraphGapBefore: true,
            ),
          ],
        ),
      ),
    );
    final quoteBottom = tester.getBottomRight(find.byType(QuoteView)).dy;
    final textTop = tester
        .getTopLeft(
          find.descendant(
            of: find.byType(RichContentText),
            matching: find.textContaining('合成引用后的正文'),
          ),
        )
        .dy;
    expect(textTop - quoteBottom, 12);
  });

  testWidgets('non-text blocks after a quote keep its 12dp bottom', (
    tester,
  ) async {
    final post = Post(
      pid: 21,
      floor: 3,
      author: '合成作者',
      timeRaw: '2026-01-02 03:04',
      content: const [
        QuoteBlock([TextBlock('合成第一段引用')], source: '引用作者甲'),
        QuoteBlock([TextBlock('合成第二段引用')], source: '引用作者乙'),
        DividerBlock(),
        TextBlock('合成分隔线后的正文'),
      ],
    );
    await tester.pumpWidget(_app(PostCard(post: post, isOpening: false)));
    final quotes = find.byType(QuoteView);
    expect(quotes, findsNWidgets(2));
    final firstBottom = tester.getBottomRight(quotes.at(0)).dy;
    final secondTop = tester.getTopLeft(quotes.at(1)).dy;
    final secondBottom = tester.getBottomRight(quotes.at(1)).dy;
    final dividerTop = tester.getTopLeft(find.byType(ContentDivider)).dy;
    expect(secondTop - firstBottom, 12);
    expect(dividerTop - secondBottom, greaterThanOrEqualTo(12));
  });
}
