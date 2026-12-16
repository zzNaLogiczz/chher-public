import 'package:chh_app/core/link_target.dart';
import 'package:chh_app/search/thread_search_highlight.dart';
import 'package:chh_app/widgets/link_opener.dart';
import 'package:chh_app/widgets/comment_row_interaction.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/ui/hit_slop.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:chh_app/widgets/post_feedback.dart';
import 'package:chh_app/widgets/rich_content_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Post sample({String time = '昨天 12:00', bool feedback = false}) => Post(
  pid: 42,
  floor: 2,
  author: '合成作者',
  timeRaw: time,
  content: const [TextBlock('合成正文')],
  notes: feedback
      ? const [PostNote(PostNoteKind.supplement, '合成补充')]
      : const [],
  rating: feedback
      ? const PostRating(
          summary: ['参与人数 2', '积分 +3'],
          entries: [RatingEntry(user: '评分者', score: '+3', reason: '合成理由')],
        )
      : null,
  comments: feedback
      ? const [PostComment(author: '点评者', text: '合成点评')]
      : const [],
);

Future<void> mount(
  WidgetTester tester,
  Post post, {
  required bool lazy,
  required bool nested,
  VoidCallback? onReply,
  double width = 390,
  double scale = 1,
  bool scroll = false,
}) async {
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: SingleChildScrollView(
            child: RepaintBoundary(
              key: const ValueKey('font-capture'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (lazy) ...[
                    PostCard.header(
                      key: const ValueKey('header'),
                      post: post,
                      isOpening: false,
                      isAuthor: true,
                      commentStyle: true,
                      nested: nested,
                      onReply: onReply,
                    ),
                    PostCard.block(
                      post: post,
                      isOpening: false,
                      commentStyle: true,
                      nested: nested,
                      contentBlock: post.content.single,
                      onReply: onReply,
                    ),
                    PostCard.footer(
                      key: const ValueKey('footer'),
                      post: post,
                      isOpening: false,
                      commentStyle: true,
                      nested: nested,
                      onReply: onReply,
                    ),
                  ] else
                    PostCard(
                      post: post,
                      isOpening: false,
                      isAuthor: true,
                      commentStyle: true,
                      nested: nested,
                      onReply: onReply,
                    ),
                  if (scroll) const SizedBox(height: 1600),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('highlighted comment still replies to its source once', (
    tester,
  ) async {
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SearchHighlightScope(
            highlight: const SearchHighlight(terms: ['正文']),
            child: PostCard(
              post: sample(),
              isOpening: false,
              commentStyle: true,
              onReply: () => replies++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('合成正文', findRichText: true));
    await tester.pump();
    expect(replies, 1);
  });

  for (final lazy in [true, false]) {
    for (final nested in [true, false]) {
      final mode = 'lazy=$lazy nested=$nested';
      for (final width in [320.0, 390.0]) {
        for (final scale in [1.0, 2.0]) {
          for (final time in [
            '今天',
            '合成时间：2026 年 10 月 30 日 星期五 下午 12 时 34 分 56 秒（本地时间）',
            '',
          ]) {
            testWidgets('$mode $width × $scale $time', (tester) async {
              addTearDown(tester.view.reset);
              var replies = 0;
              await mount(
                tester,
                sample(time: time),
                lazy: lazy,
                nested: nested,
                width: width,
                scale: scale,
                onReply: () => replies++,
                scroll: true,
              );
              expect(find.text('回复'), findsNothing);
              final body = find.byType(RichContentText);
              final name = find.text('合成作者');
              if (time.isNotEmpty) {
                final timestamp = find.text(time);
                final label = tester.widget<Text>(timestamp);
                expect(label.style!.fontSize, 13);
                expect(label.style!.color, AppTokens.light.text3);
                expect(label.semanticsLabel, time);
                expect(label.maxLines, 1);
                if (scale == 1) {
                  expect(
                    tester.getCenter(timestamp).dy,
                    closeTo(tester.getCenter(name).dy, .01),
                  );
                }
                expect(
                  tester.getBottomLeft(timestamp).dy,
                  lessThan(tester.getTopLeft(body).dy),
                );
                await tester.tap(timestamp);
                await tester.pumpAndSettle();
                expect(replies, 0);
              }
              final reply = find.byKey(const ValueKey('comment-reply-42'));
              final target = tester.widget<HitSlopTarget>(
                find.descendant(
                  of: reply,
                  matching: find.byType(HitSlopTarget),
                ),
              );
              expect(
                tester.getSize(reply).height + target.slop.vertical,
                greaterThanOrEqualTo(44),
              );
              expect(tester.getSize(reply).width, greaterThanOrEqualTo(44));
              await tester.tap(body);
              await tester.pumpAndSettle();
              expect(replies, 1);
              await tester.drag(reply, const Offset(0, -100));
              await tester.pumpAndSettle();
              expect(replies, 1);
              expect(
                tester
                    .state<ScrollableState>(find.byType(Scrollable).first)
                    .position
                    .pixels,
                greaterThan(0),
              );
              expect(tester.takeException(), isNull);
            });
          }
        }
      }
      testWidgets(
        '$mode feedback retains all information and expands without reply',
        (tester) async {
          addTearDown(tester.view.reset);
          var replies = 0;
          await mount(
            tester,
            sample(feedback: true),
            lazy: lazy,
            nested: nested,
            onReply: () => replies++,
          );
          expect(find.text('昨天 12:00'), findsOneWidget);
          expect(find.text('合成补充'), findsOneWidget);
          expect(find.text('合成理由'), findsOneWidget);
          expect(find.textContaining('点评者：合成点评'), findsOneWidget);
          final feedback = tester.getRect(find.byType(CommentFeedback));
          expect(
            feedback.top - tester.getBottomLeft(find.text('合成补充')).dy,
            closeTo(8, .01),
          );
          await tester.tap(find.text('点评 1'));
          await tester.pumpAndSettle();
          expect(find.text('合成点评'), findsOneWidget);
          expect(find.text('合成理由'), findsOneWidget);
          expect(find.textContaining('点评者：合成点评'), findsNothing);
          expect(replies, 0);
        },
      );
    }
  }
  testWidgets(
    'tap replies, long press and more open actions, inline link retains its target',
    (tester) async {
      var replies = 0, more = 0;
      final link = Uri.parse('https://example.invalid/fixture');
      final old = externalLauncher;
      addTearDown(() => externalLauncher = old);
      Uri? opened;
      externalLauncher = (uri) async {
        opened = uri;
        return true;
      };
      final post = Post(
        pid: 17,
        floor: 2,
        author: '测试者',
        timeRaw: '今天',
        content: [
          const TextBlock('点此回复'),
          TextBlock('合成链接', nodes: [InlineLink('合成链接', ExternalLink(link))]),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: CommentRowInteraction(
              onLongPress: () => more++,
              child: PostCard(
                post: post,
                isOpening: false,
                onReply: () => replies++,
                onMore: () => more++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(RichContentText).last);
      await tester.pumpAndSettle();
      expect(opened, link);
      await tester.longPress(find.text('点此回复'));
      await tester.pumpAndSettle();
      expect(more, 1);
      await tester.tap(find.byKey(const ValueKey('post-more-17')));
      await tester.pumpAndSettle();
      expect(more, 2);
      expect(replies, 0);
      await tester.tap(find.text('点此回复'));
      await tester.pumpAndSettle();
      expect(replies, 1);
    },
  );
}
