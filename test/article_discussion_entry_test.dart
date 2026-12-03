import 'dart:async';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/models/article_discussion.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/article_discussion_page.dart';
import 'package:chh_app/widgets/article_discussion_widgets.dart';
import 'package:chh_app/widgets/chhers_loading_transition.dart';
import 'package:chh_app/widgets/expressive_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'sheet gates loaded rows and overlaps the first viewport with the loader',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final result = Completer<ArticleDiscussion>();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => ArticleDiscussionPage.show(
                  context,
                  aid: 1,
                  title: '离线文章',
                  loadPage: (_, _) => result.future,
                  isLoggedIn: () => false,
                ),
                child: const Text('查看评论'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('查看评论'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final route = ModalRoute.of(
        tester.element(find.byType(ArticleDiscussionPage)),
      )!;
      final tiles = find.byType(ArticleCommentTile);
      final list = find.byType(CustomScrollView);
      final scrollElement = tester.element(list);
      expect(route.animation!.status, AnimationStatus.forward);
      result.complete(
        ArticleDiscussion(
          aid: 1,
          title: '离线文章',
          items: [
            for (var i = 1; i <= 80; i++)
              ArticleComment(
                cid: i,
                author: '读者 $i',
                content: [TextBlock('本地评论 $i')],
              ),
          ],
          page: const PageInfo(current: 1, hasNext: false),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tiles, findsNothing);
      expect(route.animation!.status, AnimationStatus.forward);

      // Pump individual frames so checks apply to the first row layout.
      for (var i = 0; i < 160 && tiles.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(route.animation!.status, AnimationStatus.completed);
      expect(tester.element(list), same(scrollElement));
      expect(tiles, findsWidgets);
      expect(
        tester.widget<CustomScrollView>(list).scrollCacheExtent,
        const ScrollCacheExtent.pixels(0),
      );
      final dockTop = tester
          .getTopLeft(find.byKey(const ValueKey('discussion-write-action')))
          .dy;
      for (final element in tiles.evaluate()) {
        final box = element.renderObject! as RenderBox;
        expect(box.localToGlobal(Offset.zero).dy, lessThan(dockTop));
      }

      final handoff = find.byType(ChhersLoadingTransition);
      expect(
        find.descendant(
          of: handoff,
          matching: find.byKey(const ValueKey('loading-mark')),
        ),
        findsOneWidget,
      );
      final reveal = tester.widget<ExpressivePageReveal>(
        find.descendant(
          of: handoff,
          matching: find.byType(ExpressivePageReveal),
        ),
      );
      expect(reveal.active && reveal.startOnFirstFrame, isTrue);
      final firstRow = tester.element(find.byKey(const ValueKey('comment-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('loading-mark')), findsNothing);
      expect(
        tester.element(find.byKey(const ValueKey('comment-1'))),
        same(firstRow),
      );
      expect(tester.widget<CustomScrollView>(list).scrollCacheExtent, isNull);
      expect(find.byKey(const ValueKey('comment-80')), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('comment-30')),
        350,
        scrollable: find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first,
      );
      expect(find.byKey(const ValueKey('comment-30')), findsOneWidget);
    },
  );
}
