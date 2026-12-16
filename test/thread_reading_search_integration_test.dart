import 'dart:async';

import 'package:chh_app/core/reading_prefs.dart';
import 'package:chh_app/data/thread_read_index.dart';
import 'package:chh_app/design/reading.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/ui/nav_bar.dart';
import 'package:chh_app/search/thread_search.dart';
import 'package:chh_app/search/thread_search_sheet.dart';
import 'package:chh_app/widgets/comment_mode_bar.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Post post(
  int pid,
  int floor,
  String text, {
  String? authorUid,
  int? target,
  List<PostComment> comments = const [],
}) {
  final content = <ContentBlock>[
    if (target != null)
      QuoteBlock(
        const [TextBlock('quoted')],
        reference: PostReference(
          tid: 771003,
          pid: target,
          url: 'https://example.test/findpost?pid=$target',
        ),
      ),
    TextBlock(text),
  ];
  return Post(
    pid: pid,
    floor: floor,
    author: 'user$pid',
    authorUid: authorUid ?? '$pid',
    timeRaw: '2026-12-10 10:00',
    content: content,
    comments: comments,
  );
}

ThreadDetail page(
  int number, {
  int tid = 9100,
  required List<Post> posts,
  bool more = false,
  String? authorUid,
}) => ThreadDetail(
  tid: tid,
  fid: 10,
  title: 'reading search fixture',
  replyCount: posts.length - 1,
  posts: posts,
  page: PageInfo(current: number, hasNext: more),
);

Future<ThreadDetailPage> mount(
  WidgetTester tester,
  ThreadDetailPage reader, {
  CommentViewMode mode = CommentViewMode.threaded,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final prefs = ReadingPrefsController(directory: () async => null);
  addTearDown(prefs.dispose);
  await prefs.set(ReadingPrefs(commentMode: mode));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light, AppearanceStyle.cinnabar),
      home: ReadingScope(controller: prefs, child: reader),
    ),
  );
  return reader;
}

dynamic dynamicState(WidgetTester tester) =>
    tester.state(find.byType(ThreadDetailPage));

Finder card(int pid) => find.byWidgetPredicate(
  (widget) => widget is PostCard && widget.post.pid == pid,
);

void main() {
  testWidgets('quiet resume lands on the stored pid without target focus', (
    tester,
  ) async {
    final requests = <int>[];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771001,
        title: 'resume',
        initialThreaded: false,
        debugResumePosition: ThreadReadPosition(
          stream: ThreadReadPositionStream.thread,
          pid: 20,
          floor: 20,
          page: 2,
          ratio: 0,
          at: 20,
        ),
        loadPage: (number, _, _) async {
          requests.add(number);
          return page(
            number,
            tid: 771001,
            more: false,
            posts: [
              post(1, 1, 'opening'),
              if (number == 2) post(30, 30, 'stored floor'),
              // Keep this short thread near the viewport end after folding the metadata row.
              if (number == 2) post(31, 31, 'next floor\nsecond line'),
            ],
          );
        },
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(dynamicState(tester).debugPreviousReplies, isNull);
    expect(requests, [1, 2]);
    expect(
      dynamicState(tester).debugConversationIndex.postsByPid.containsKey(1),
      isTrue,
    );
    expect(find.text('stored floor'), findsOneWidget);
    final marker = find.text('上次读到这里');
    expect(marker, findsOneWidget);
    // Too little follows the anchor to lift it under the bar: the list rests
    // at its real end with the marker in view, never on blank filler.
    expect(
      tester.getTopLeft(_markerRow(marker)).dy,
      greaterThan(NavOverlay.barHeight),
    );
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(position.pixels, moreOrLessEquals(position.maxScrollExtent));
    final end = tester.getRect(find.text('已经到底啦'));
    expect(end.bottom, greaterThan(844 - 200));
    expect(dynamicState(tester).debugSearchOpen, isFalse);
    expect(find.text('stored floor'), findsOneWidget);
    expect(find.text('30 楼'), findsNothing);
  });

  testWidgets('focus target prevents quiet resume', (tester) async {
    final requests = <int>[];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771002,
        title: 'target',
        initialThreaded: false,
        focusPid: 31,
        loadPage: (number, _, _) async {
          requests.add(number);
          return page(
            number,
            tid: 771002,
            more: false,
            posts: [post(1, 1, 'opening'), post(31, 31, 'focused')],
          );
        },
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(requests, [1]);
    expect(card(31), findsOneWidget);
    expect(dynamicState(tester).debugSearchOpen, isFalse);
    expect(find.text('focused'), findsOneWidget);
  });

  testWidgets('page three resume reads prefix and keeps comment grouping', (
    tester,
  ) async {
    final requests = <int>[];
    final times = <int>[];
    List<Post> posts(int number) => [
      post(1, 1, 'opening', authorUid: 'owner'),
      // Page 3 carries floors after the anchor so it can reach the top.
      for (
        var floor = number * 10 - 8;
        floor <= number * 10 + (number == 3 ? 12 : 0);
        floor++
      )
        post(floor, floor, 'floor $floor'),
    ];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771030,
        title: 'prefix',
        debugResumePosition: ThreadReadPosition(
          stream: ThreadReadPositionStream.thread,
          pid: 30,
          floor: 30,
          page: 3,
          ratio: 0,
          at: 30,
        ),
        loadPage: (number, _, _) {
          requests.add(number);
          times.add(tester.binding.clock.now().millisecondsSinceEpoch);
          return Future.value(page(number, tid: 771030, posts: posts(number)));
        },
      ),
    );
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(requests, [1, 2, 3]);
    expect(times[1] - times.first, greaterThanOrEqualTo(300));
    expect(times.last - times[1], greaterThanOrEqualTo(300));
    expect(
      dynamicState(tester).debugConversationIndex.postsByPid.containsKey(1),
      isTrue,
    );
    expect(find.text('floor 30'), findsOneWidget);
    expect(dynamicState(tester).debugOpeningAuthor, 'owner');
    final marker = find.text('上次读到这里');
    expect(marker, findsOneWidget);
    // The marker row (not its centred text) sits flush under the bar.
    expect(
      tester.getTopLeft(_markerRow(marker)).dy,
      moreOrLessEquals(NavOverlay.barHeight, epsilon: 2),
    );
  });

  testWidgets('pages beyond ten land directly', (tester) async {
    final requests = <int>[];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771031,
        title: 'far',
        initialThreaded: false,
        debugResumePosition: ThreadReadPosition(
          stream: ThreadReadPositionStream.thread,
          pid: 340,
          floor: 340,
          page: 12,
          ratio: 0,
          at: 40,
        ),
        loadPage: (number, _, _) {
          requests.add(number);
          return Future.value(
            page(
              number,
              tid: 771031,
              posts: [
                post(340, 340, 'far floor'),
                post(341, 341, 'next floor'),
              ],
            ),
          );
        },
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(requests, [12]);
    expect(card(340), findsOneWidget);
    expect(find.text('上次读到这里'), findsOneWidget);
  });

  testWidgets('author stream reads its own prefix', (tester) async {
    final requests = <(int, String?)>[];
    List<Post> posts(int number) => [
      post(1, 1, 'opening', authorUid: 'owner'),
      for (var floor = number * 10 - 8; floor <= number * 10; floor++)
        post(floor, floor, 'author floor $floor', authorUid: 'owner'),
    ];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771032,
        title: 'author prefix',
        debugResumePosition: ThreadReadPosition(
          stream: ThreadReadPositionStream.author,
          pid: 30,
          floor: 30,
          page: 2,
          ratio: 0,
          at: 50,
        ),
        loadPage: (number, author, _) {
          requests.add((number, author));
          return Future.value(page(number, tid: 771032, posts: posts(number)));
        },
      ),
      mode: CommentViewMode.author,
    );
    await tester.pump();
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(requests, [(1, null), (1, 'owner'), (2, 'owner')]);
    expect(dynamicState(tester).debugOpeningAuthor, 'owner');
    expect(
      dynamicState(tester).debugConversationIndex.postsByPid.containsKey(20),
      isTrue,
    );
    expect(find.text('上次读到这里'), findsOneWidget);
  });

  testWidgets('leaving during prefix loading cancels remaining reads', (
    tester,
  ) async {
    final requests = <int>[];
    final first = Completer<ThreadDetail>();
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771033,
        title: 'cancel',
        debugResumePosition: ThreadReadPosition(
          stream: ThreadReadPositionStream.thread,
          pid: 30,
          floor: 30,
          page: 3,
          ratio: 0,
          at: 60,
        ),
        loadPage: (number, _, _) {
          requests.add(number);
          return first.future;
        },
      ),
    );
    await tester.pump();
    expect(requests, [1]);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    first.complete(
      page(1, tid: 771033, posts: [post(1, 1, 'opening'), post(30, 30, 'x')]),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(requests, [1]);
  });

  testWidgets('long-floor ratio puts the resume marker offscreen', (
    tester,
  ) async {
    final blocks = List<ContentBlock>.generate(
      120,
      (index) => TextBlock('paragraph $index'),
    );
    final longPost = Post(
      pid: 20,
      floor: 20,
      author: 'long',
      authorUid: '20',
      timeRaw: '2026-12-10 10:00',
      content: blocks,
    );
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771034,
        title: 'ratio',
        initialThreaded: false,
        debugResumePosition: ThreadReadPosition(
          stream: ThreadReadPositionStream.thread,
          pid: 20,
          floor: 20,
          page: 1,
          ratio: .75,
          at: 70,
        ),
        loadPage: (_, _, _) => Future.value(
          page(1, tid: 771034, posts: [post(1, 1, 'opening'), longPost]),
        ),
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    final marker = find.text('上次读到这里');
    // Still in the list, but scrolled up above the navigation bar.
    if (marker.evaluate().isNotEmpty) {
      expect(
        tester.getRect(_markerRow(marker)).bottom,
        lessThanOrEqualTo(NavOverlay.barHeight + .5),
      );
    }
  });

  testWidgets('reply divider and collapsed group count frozen new replies', (
    tester,
  ) async {
    threadReadIndex.markRead(771003, 2);
    final root = post(
      3,
      3,
      'old root',
      comments: [
        PostComment(
          author: 'new reply',
          uid: '33',
          text: 'brand new reply',
          timeRaw: '2026-12-10 11:00',
        ),
      ],
    );
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771003,
        title: 'divider',
        seenReplies: 2,
        loadPage: (number, _, _) async => page(
          number,
          tid: 771003,
          more: false,
          posts: [
            post(1, 1, 'opening'),
            post(2, 2, 'old reply'),
            post(4, 4, 'new reply'),
            post(5, 5, 'another new reply'),
            root,
            post(6, 6, 'new grouped reply', target: 3, comments: const []),
          ],
        ),
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(dynamicState(tester).debugPreviousReplies, 2);
    expect(dynamicState(tester).debugDividerFloor, 3);
    expect(find.byKey(const ValueKey('new-reply-divider')), findsOneWidget);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.byKey(const ValueKey('new-reply-divider')), findsOneWidget);
    expect(dynamicState(tester).debugHiddenNewReplies(root), 1);
  });

  testWidgets('collapsed group writes its new replies into the expand label', (
    tester,
  ) async {
    threadReadIndex.markRead(771003, 2);
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771003,
        title: 'new in group',
        seenReplies: 2,
        loadPage: (number, _, _) async => page(
          number,
          tid: 771003,
          posts: [
            post(1, 1, 'opening'),
            post(2, 2, 'mixed root'),
            post(3, 3, 'old grouped reply', target: 2),
            post(4, 4, 'new grouped reply', target: 2),
            post(5, 5, 'newer grouped reply', target: 2),
            post(6, 6, 'fresh root'),
            post(7, 7, 'only new reply', target: 6),
          ],
        ),
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    final mixed = find.text('展开 3 条回复 · 2 条新', findRichText: true);
    final allNew = find.text('展开 1 条新回复', findRichText: true);
    expect(mixed, findsOneWidget);
    for (final finder in [mixed, allNew]) {
      final span =
          tester
                  .widget<Text>(
                    find
                        .ancestor(of: finder, matching: find.byType(Text))
                        .first,
                  )
                  .textSpan!
              as TextSpan;
      final emphasis = span.children!.last.style!;
      expect(emphasis.fontWeight, FontWeight.w600);
      expect(emphasis.color, AppTokens.of(tester.element(finder)).text);
    }
    expect(allNew, findsOneWidget);
    expect(find.text('+2'), findsNothing);
    // The count shares the label's line and lies inside the tap target.
    final label = tester.getRect(mixed);
    final button = tester.getRect(
      find.byKey(const ValueKey('thread-expand-replies-2')),
    );
    expect(button.contains(label.centerRight - const Offset(1, 0)), isTrue);
    expect(label.height, lessThan(30));
    await tester.tap(mixed);
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('newer grouped reply'), findsOneWidget);
  });

  testWidgets('search scans loaded page, selects a hit and floor jump closes', (
    tester,
  ) async {
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771004,
        title: 'search',
        initialThreaded: false,
        loadPage: (number, _, _) async => page(
          number,
          tid: 771004,
          more: number == 1,
          posts: [
            post(1, 1, 'opening'),
            post(2, 2, 'ordinary floor'),
            post(20, 20, 'NAS power supply'),
            if (number == 2) post(30, 30, 'second NAS hit'),
          ],
        ),
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.tap(find.byTooltip('帖内搜索'));
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.enterText(find.byType(TextField), 'NAS');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 450));
    expect(dynamicState(tester).debugSearchQuery, 'NAS');
    expect(dynamicState(tester).debugSearchHits, isNotEmpty);
    expect(find.textContaining('找到'), findsOneWidget);
    await tester.tap(find.byType(InkWell).last);
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('NAS'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    final jump = dynamicState(tester).debugSearchHits.firstWhere(
      (hit) => hit.kind == ThreadSearchHitKind.floorJump,
    );
    dynamicState(tester).debugSelectThreadSearchHit(jump);
    await tester.pumpAndSettle();
    expect(find.byType(ThreadSearchSheet), findsNothing);
  });

  testWidgets('a search hit on a tall post lands with its header in view', (
    tester,
  ) async {
    final tall = List.filled(60, '很长的一段正文').join('\n');
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771009,
        title: 'tall',
        initialThreaded: false,
        loadPage: (number, _, _) async => page(
          number,
          tid: 771009,
          posts: [
            post(1, 1, 'opening'),
            for (var floor = 2; floor <= 12; floor++)
              post(floor, floor, floor == 9 ? tall : 'floor $floor'),
          ],
        ),
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.tap(find.byTooltip('帖内搜索'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField), 'user9');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    final hit = dynamicState(tester).debugSearchHits.single;
    dynamicState(tester).debugSelectThreadSearchHit(hit);
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    final author = find.text('user9').first;
    final top = tester.getTopLeft(author).dy;
    final media = MediaQuery.of(tester.element(find.byType(ThreadDetailPage)));
    expect(top, greaterThanOrEqualTo(media.padding.top + NavOverlay.barHeight));
    expect(top, lessThan(844 / 2));
  });

  List<Post> noticePosts(int number) => [
    if (number == 1) post(1, 1, 'opening', authorUid: 'owner'),
    for (var floor = number * 10 - 8; floor <= number * 10; floor++)
      if (!(number == 3 && floor == 25)) post(floor, floor, 'floor $floor'),
    if (number == 3) post(25, 25, 'target reply', target: 5),
  ];

  Finder modeBar({required bool author}) => find.byWidgetPredicate(
    (widget) => widget is CommentModeBar && widget.showAuthor == author,
  );

  testWidgets('comment-mode notice on page three reads earlier pages first', (
    tester,
  ) async {
    final requests = <int>[];
    final times = <int>[];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771003,
        title: 'notice',
        gotoUrl: 'https://example.test/goto?pid=25',
        focusPid: 25,
        loadGoto: (_) async => page(3, tid: 771003, posts: noticePosts(3)),
        loadPage: (number, _, _) {
          requests.add(number);
          times.add(tester.binding.clock.now().millisecondsSinceEpoch);
          return Future.value(
            page(number, tid: 771003, posts: noticePosts(number), more: true),
          );
        },
      ),
    );
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(requests, [1, 2]);
    expect(times.last - times.first, greaterThanOrEqualTo(300));
    final state = dynamicState(tester);
    expect(state.debugConversationIndex.postsByPid.containsKey(1), isTrue);
    expect(state.debugOpeningAuthor, 'owner');
    // The reply is grouped under its page-one root instead of a quote card.
    expect(state.debugConversationIndex.resolutionFor(25)?.rootPid, 5);
    expect(find.text('target reply'), findsOneWidget);
    for (var i = 0; i < 6 && modeBar(author: true).evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
      await tester.pumpAndSettle();
    }
    expect(modeBar(author: true), findsOneWidget);
  });

  testWidgets('notice beyond page ten lands alone but keeps three modes', (
    tester,
  ) async {
    final requests = <int>[];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771003,
        title: 'far notice',
        gotoUrl: 'https://example.test/goto?pid=25',
        focusPid: 25,
        loadGoto: (_) async => page(12, tid: 771003, posts: noticePosts(3)),
        loadPage: (number, _, _) {
          requests.add(number);
          return Future.value(page(number, tid: 771003, posts: noticePosts(1)));
        },
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(requests, isEmpty);
    expect(find.text('target reply'), findsOneWidget);
    expect(dynamicState(tester).debugOpeningAuthor, isNull);
    // The owner is confirmed from page one only when the reader picks it.
    for (var i = 0; i < 4 && modeBar(author: true).evaluate().isEmpty; i++) {
      await tester.drag(find.text('target reply'), const Offset(0, 400));
      await tester.pumpAndSettle();
    }
    expect(find.byType(CommentModeBar), findsOneWidget);
    expect(modeBar(author: true), findsOneWidget);
  });

  testWidgets('floor-mode notice keeps the single landing page', (
    tester,
  ) async {
    final requests = <int>[];
    await mount(
      tester,
      mode: CommentViewMode.floors,
      ThreadDetailPage(
        tid: 771003,
        title: 'floor notice',
        gotoUrl: 'https://example.test/goto?pid=25',
        focusPid: 25,
        loadGoto: (_) async => page(3, tid: 771003, posts: noticePosts(3)),
        loadPage: (number, _, _) {
          requests.add(number);
          return Future.value(
            page(number, tid: 771003, posts: noticePosts(number)),
          );
        },
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(requests, isEmpty);
    expect(find.text('target reply'), findsOneWidget);
  });

  testWidgets('stuck earlier page gives up and lands within the budget', (
    tester,
  ) async {
    final stuck = Completer<ThreadDetail>();
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771003,
        title: 'notice',
        gotoUrl: 'https://example.test/goto?pid=25',
        focusPid: 25,
        loadGoto: (_) async => page(3, tid: 771003, posts: noticePosts(3)),
        loadPage: (_, _, _) => stuck.future,
      ),
    );
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('target reply'), findsNothing);
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('target reply'), findsOneWidget);
  });

  testWidgets('failed earlier page falls back to the landing page', (
    tester,
  ) async {
    final requests = <int>[];
    await mount(
      tester,
      ThreadDetailPage(
        tid: 771003,
        title: 'notice',
        gotoUrl: 'https://example.test/goto?pid=25',
        focusPid: 25,
        loadGoto: (_) async => page(3, tid: 771003, posts: noticePosts(3)),
        loadPage: (number, _, _) {
          requests.add(number);
          if (number == 2) return Future.error(StateError('offline fixture'));
          return Future.value(
            page(number, tid: 771003, posts: noticePosts(number), more: true),
          );
        },
      ),
    );
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(requests, [1, 2]);
    expect(find.text('target reply'), findsOneWidget);
    expect(find.text('加载失败'), findsNothing);
    expect(
      dynamicState(tester).debugConversationIndex.postsByPid.containsKey(1),
      isFalse,
    );
  });
}

Finder _markerRow(Finder text) => find
    .ancestor(
      of: text,
      matching: find.byWidgetPredicate((w) => w is SizedBox && w.height == 58),
    )
    .first;
