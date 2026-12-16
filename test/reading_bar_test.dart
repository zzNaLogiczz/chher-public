import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/icons.dart';
import 'package:chh_app/ui/press.dart';
import 'package:chh_app/ui/chrome_button.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/ui/quote.dart';
import 'package:chh_app/ui/reading_bar.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget app(Widget child, {double textScale = 1}) => MaterialApp(
  theme: buildAppTheme(Brightness.light),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: Align(alignment: Alignment.bottomCenter, child: child),
      ),
    ),
  ),
);

void main() {
  postCardTests();
  testWidgets(
    'favorite circle precedes compose and leaves right action fixed',
    (tester) async {
      Widget bar({bool? favorited, bool busy = false, VoidCallback? toggle}) =>
          app(
            ReadingBar(
              placeholder: '写回复…',
              onCompose: () {},
              count: 9,
              inComments: false,
              onShowComments: () {},
              onBackToTop: () {},
              favorited: favorited,
              favoriteBusy: busy,
              onToggleFavorite: toggle,
            ),
          );
      await tester.pumpWidget(bar());
      final originalRight = tester.getRect(find.byKey(ReadingBar.actionKey));
      expect(find.byKey(ReadingBar.favoriteKey), findsNothing);
      var tapped = 0;
      await tester.pumpWidget(bar(favorited: false, toggle: () => tapped++));
      await tester.pumpAndSettle();
      final favorite = tester.getRect(find.byKey(ReadingBar.favoriteKey));
      final compose = tester.getRect(find.byType(ComposeCapsule));
      expect(favorite.size, const Size(44, 44));
      expect(favorite.right, equals(compose.left));
      expect(compose.right, equals(originalRight.left));
      expect(tester.getRect(find.byKey(ReadingBar.actionKey)), originalRight);
      expect(find.byTooltip('收藏'), findsOneWidget);
      await tester.tap(find.byKey(ReadingBar.favoriteKey));
      expect(tapped, 1);
      await tester.pumpWidget(
        bar(favorited: true, busy: true, toggle: () => tapped++),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      expect(
        tester.widget<PressScale>(find.byKey(ReadingBar.favoriteKey)).onTap,
        isNull,
      );
      final filled = find.byIcon(AppIcons.bookmarkFilled);
      expect(filled, findsOneWidget);
      expect(tester.widget<Icon>(filled).color, AppTokens.light.accent);
      await tester.tap(find.byKey(ReadingBar.favoriteKey));
      expect(tapped, 1);
    },
  );

  testWidgets('favorite icons change immediately with reduced motion', (
    tester,
  ) async {
    var favorited = false;
    late StateSetter rebuild;
    await tester.pumpWidget(
      app(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return ReadingBar(
                placeholder: '写回复…',
                onCompose: () {},
                inComments: false,
                onShowComments: () {},
                onBackToTop: () {},
                favorited: favorited,
              );
            },
          ),
        ),
      ),
    );
    double opacity(IconData icon) => tester
        .widget<Opacity>(
          find
              .ancestor(of: find.byIcon(icon), matching: find.byType(Opacity))
              .first,
        )
        .opacity;
    expect(opacity(AppIcons.bookmark), 1);
    expect(opacity(AppIcons.bookmarkFilled), 0);
    rebuild(() => favorited = true);
    await tester.pump();
    expect(opacity(AppIcons.bookmark), 0);
    expect(opacity(AppIcons.bookmarkFilled), 1);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'button shows the count in the body and back-to-top in comments',
    (tester) async {
      var shown = 0, top = 0, composed = 0;
      Widget bar(bool inComments) => app(
        ReadingBar(
          placeholder: '写回复…',
          onCompose: () => composed++,
          count: 65,
          inComments: inComments,
          onShowComments: () => shown++,
          onBackToTop: () => top++,
        ),
      );
      await tester.pumpWidget(bar(false));
      await tester.pumpAndSettle();
      expect(find.text('65'), findsOneWidget);
      await tester.tap(find.byKey(ReadingBar.actionKey));
      expect(shown, 1);
      await tester.tap(find.text('写回复…'));
      expect(composed, 1);

      await tester.pumpWidget(bar(true));
      await tester.pumpAndSettle();
      expect(find.text('65'), findsNothing);
      expect(find.byTooltip('回到顶部'), findsOneWidget);
      await tester.tap(find.byKey(ReadingBar.actionKey));
      expect(top, 1);
    },
  );

  testWidgets('reading bar fits 320dp at 2x text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(
        ReadingBar(
          placeholder: '写评论…',
          onCompose: () {},
          favorited: false,
          onToggleFavorite: () {},
          count: 1234,
          inComments: false,
          onShowComments: () {},
          onBackToTop: () {},
        ),
        textScale: 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.widget<Text>(find.text('写评论…')).maxLines, 1);
    expect(
      tester.getSize(find.byType(ComposeCapsule)).width,
      greaterThanOrEqualTo(44),
    );
    expect(find.text('1234'), findsOneWidget);
  });

  testWidgets(
    'thread bar has a 24dp paper fade and one floating capsule with inline counts',
    (tester) async {
      await tester.pumpWidget(
        app(
          ReadingBar(
            placeholder: '写回复…',
            threadStyle: true,
            favorited: false,
            favoriteCount: 164,
            onCompose: () {},
            count: 9,
            inComments: false,
            onShowComments: () {},
            onBackToTop: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byType(ReadingBar);
      final t = AppTokens.of(tester.element(bar));
      final fade = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient is LinearGradient,
        ),
      );
      final fadeBox = tester.widget<DecoratedBox>(fade);
      final gradient =
          (fadeBox.decoration as BoxDecoration).gradient! as LinearGradient;
      expect(
        gradient.stops![1] * tester.getSize(fade).height,
        closeTo(24, .01),
      );
      expect(gradient.colors, [t.bg.withValues(alpha: 0), t.bg]);
      expect(find.byType(CountBadge), findsNothing);
      final reply = find.byKey(ReadingBar.actionKey);
      final favorite = find.byKey(ReadingBar.favoriteKey);
      for (final (button, number) in [(reply, '9'), (favorite, '164')]) {
        final label = find.descendant(of: button, matching: find.text(number));
        final style = tester.widget<Text>(label).style!;
        expect(style.color, t.text2);
        expect(style.fontSize, 13);
        expect(style.fontFeatures, const [FontFeature.tabularFigures()]);
        expect(tester.getRect(button).right - tester.getRect(label).right, 12);
      }
      for (final button in [reply, favorite, find.byType(ComposeCapsule)]) {
        expect(tester.getSize(button).height, 44);
        expect(
          find.descendant(
            of: button,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).boxShadow != null,
            ),
          ),
          findsNothing,
        );
      }
      final capsule = find.byKey(const ValueKey('reading-float'));
      expect(capsule, findsOneWidget);
      expect(tester.getSize(capsule).height, 52);
      final surface =
          tester.widget<DecoratedBox>(capsule).decoration as BoxDecoration;
      expect(surface.color, t.floating);
      expect(surface.boxShadow, isNotEmpty);
      expect(tester.widget<Icon>(find.byIcon(AppIcons.compose)).size, 21);
      expect(tester.widget<Icon>(find.byIcon(AppIcons.bookmark)).size, 21);
      expect(tester.widget<Text>(find.text('写回复…')).style!.fontSize, 15);
    },
  );

  testWidgets('quote block uses a rounded neutral fill without a rule', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(const QuoteView(author: '测试回复者甲', text: '能挂个蓝奏不，不想下网盘APP端')),
    );
    final boxes = tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(QuoteView),
        matching: find.byType(DecoratedBox),
      ),
    );
    final quote = boxes
        .map((b) => b.decoration)
        .whereType<BoxDecoration>()
        .first;
    expect(quote.color, AppTokens.light.pressed);
    expect(quote.borderRadius, BorderRadius.circular(14));
    expect(quote.border, isNull);
    expect(find.text('测试回复者甲'), findsOneWidget);
    expect(find.text('展开'), findsNothing);
  });

  testWidgets('long quotes expose four lines and expand on tap', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        const QuoteView(
          author: '测试回复者甲',
          text: '很长很长第一行\n很长很长第二行\n很长很长第三行\n很长很长第四行\n很长很长第五行\n很长很长第六行',
        ),
      ),
    );
    Text body() => tester.widget<Text>(find.textContaining('很长很长'));
    final collapsed = tester.getSize(find.byType(QuoteView)).height;
    await tester.tap(find.byType(QuoteView));
    await tester.pumpAndSettle();
    expect(body().maxLines, isNull);
    expect(
      tester.getSize(find.byType(QuoteView)).height,
      greaterThan(collapsed),
    );
  });
}

Widget postApp(Widget child) => MaterialApp(
  theme: buildAppTheme(Brightness.light),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void postCardTests() {
  testWidgets('comment body is the reply target', (tester) async {
    var replies = 0;
    const comment = Post(
      pid: 7,
      floor: 7,
      author: '测试回复者乙',
      timeRaw: '2026-10-23 15:48',
      content: [TextBlock('要**打不开')],
    );
    await tester.pumpWidget(
      postApp(
        PostCard(
          post: comment,
          isOpening: false,
          commentStyle: true,
          onReply: () => replies++,
        ),
      ),
    );
    expect(find.text('回复'), findsNothing);
    await tester.tap(find.text('要**打不开'));
    expect(replies, 1);
  });

  testWidgets('opening post hides #1 and floor replies use the body', (
    tester,
  ) async {
    const opening = Post(
      pid: 1,
      floor: 1,
      author: '测试发布者',
      timeRaw: '2026-10-25 22:22',
      content: [TextBlock('首楼正文')],
    );
    await tester.pumpWidget(
      postApp(PostCard(post: opening, isOpening: true, onReply: () {})),
    );
    expect(find.text('#1'), findsNothing);
    expect(find.text('楼主'), findsOneWidget);

    var replies = 0;
    const reply = Post(
      pid: 3,
      floor: 3,
      author: 'Gone',
      timeRaw: '2026-10-23 16:05',
      content: [TextBlock('哈哈，就是牛逼，谢谢！')],
    );
    await tester.pumpWidget(
      postApp(
        PostCard(post: reply, isOpening: false, onReply: () => replies++),
      ),
    );
    expect(find.text('#3'), findsOneWidget);
    expect(find.text('回复'), findsNothing);
    await tester.tap(find.text('哈哈，就是牛逼，谢谢！'));
    expect(replies, 1);
  });
}
