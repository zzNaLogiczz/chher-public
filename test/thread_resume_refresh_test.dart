import 'dart:io';

import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/data/thread_read_index.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/ui/nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';

const _tid = 42078;
const _pagedTid = 42079;

class _Forum extends ChhFetcher {
  _Forum(this.html);
  String Function(Uri url) html;

  /// Holds a refreshed page back until the quiet landing has been revealed,
  /// the way a slow network check does on a phone.
  Duration delay = Duration.zero;
  @override
  String get name => 'offline resume refresh';
  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return ChhResponse(200, html(url));
  }
}

/// Floors [first]..[last]; floor [quoter], when present, quotes [quoted].
String _thread({
  int tid = _tid,
  int first = 1,
  int last = 50,
  int? quoter,
  int? quoted,
  int? page,
  bool hasNext = false,
  int? replies,
}) {
  final buffer = StringBuffer(
    '<html><body><div id="wp"><h1 id="thread_subject">Resume refresh</h1><div id="postlist">',
  );
  if (replies != null) {
    buffer.write('<div class="hm">查看: 100 回复: $replies</div>');
  }
  for (var floor = first; floor <= last; floor++) {
    final pid = 1000 + floor;
    final label = floor == 1 ? '楼主' : '$floor#';
    final quote = floor == quoter && quoted != null
        ? '<div class="quote"><blockquote><a href="forum.php?mod=redirect&amp;goto=findpost&amp;ptid=$tid&amp;pid=${1000 + quoted}">user$quoted 发表于 2026-01-02 03:04</a><br>本地引用</blockquote></div>'
        : '';
    final paragraphs = [
      for (var p = 0; p < 4; p++)
        '<p>第$floor楼第$p段：这是一段用于测量排版开销的较长正文，包含不同的汉字组合，比如减负、考试、学校、家长、老师、制度、选拔、资源、财富、分配。</p>',
    ].join();
    buffer.write(
      '<table id="pid$pid"><tr><td><div class="authi"><strong><a href="space-uid-$floor.html">user$floor</a></strong></div>'
      '<a id="postnum$pid">$label</a></td><td id="postmessage_$pid">$quote$paragraphs</td></tr></table>',
    );
  }
  buffer.write('</div>');
  if (page != null) {
    buffer.write(
      '<div class="pgs"><div class="pg"><strong>$page</strong>'
      '${hasNext ? '<a class="nxt" href="thread-$tid-${page + 1}-1.html">下一页</a>' : ''}</div></div>',
    );
  }
  buffer.write('</div></body></html>');
  return buffer.toString();
}

void main() {
  testWidgets(
    'a background refresh that adds replies above keeps the resume landing still',
    (tester) async {
      tester.view.physicalSize = const Size(411, 905);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 40, bottom: 24);
      tester.view.padding = tester.view.viewPadding;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('resume-refresh'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      await tester.runAsync(
        () => threadReadIndex.attach(File('${dir.path}/read.json')),
      );
      addTearDown(() => threadReadIndex.attach(null));
      final forum = _Forum((_) => _thread());
      final repository = ForumRepository(
        ChhClient(
          fetchers: [forum],
          threadRequestInterval: Duration.zero,
          dispatchParser: parseForumInline,
        ),
      );
      var observed = 49;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  AppEdgeGesturePageRoute<void>(
                    builder: (_) => ThreadDetailPage(
                      tid: _tid,
                      title: 'Resume refresh',
                      repository: repository,
                      observedReplies: observed,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      final reader = find.byType(ThreadDetailPage);
      final list = find.byType(Scrollable).first;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('第30楼第0段'),
        600,
        scrollable: list,
      );
      await tester.pumpAndSettle();
      final bar =
          MediaQuery.of(tester.element(reader)).padding.top +
          NavOverlay.barHeight;
      final y30 = tester.getTopLeft(find.textContaining('第30楼第0段')).dy;
      await tester.drag(list, Offset(0, bar + 60 - y30));
      await tester.pumpAndSettle(const Duration(seconds: 2));
      Navigator.of(tester.element(reader)).pop();
      await tester.pumpAndSettle(const Duration(seconds: 2));
      final saved = threadReadIndex.positionOf(_tid)?.floor;
      expect(saved, isNotNull);

      Future<double> reopen() async {
        await tester.tap(find.text('Open'));
        // Step through the transition so a late refresh lands after reveal.
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle(const Duration(seconds: 1));
        final marker = find.text('上次读到这里');
        expect(marker, findsOneWidget);
        return tester.getTopLeft(marker).dy;
      }

      Future<void> leave() async {
        Navigator.of(tester.element(reader)).pop();
        await tester.pumpAndSettle(const Duration(seconds: 2));
      }

      final landed = await reopen();
      await leave();
      expect(threadReadIndex.positionOf(_tid)?.floor, saved);

      // A new post now answers the floor right above the resume floor; the
      // reopen check fetches it after the landing is already on screen.
      forum
        ..html = ((_) => _thread(last: 51, quoter: 51, quoted: saved! - 1))
        ..delay = const Duration(milliseconds: 900);
      observed = 50;
      final afterRefresh = await reopen();
      expect(
        find.textContaining('展开', findRichText: true),
        findsWidgets,
        reason: 'the refresh must have grouped the new reply',
      );
      expect(afterRefresh, moreOrLessEquals(landed, epsilon: .5));
      await leave();
      expect(threadReadIndex.positionOf(_tid)?.floor, saved);

      forum.delay = Duration.zero;
      final again = await reopen();
      expect(again, moreOrLessEquals(landed, epsilon: .5));
      await leave();
      expect(threadReadIndex.positionOf(_tid)?.floor, saved);
    },
  );

  testWidgets(
    'a later page that brings replies above keeps the resume landing still',
    (tester) async {
      tester.view.physicalSize = const Size(411, 905);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 40, bottom: 24);
      tester.view.padding = tester.view.viewPadding;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('resume-append'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      await tester.runAsync(
        () => threadReadIndex.attach(File('${dir.path}/read.json')),
      );
      addTearDown(() => threadReadIndex.attach(null));
      // Floor 31 opens page 2 and answers floor 19.
      final forum = _Forum(
        (url) => url.path.contains('-2-1')
            ? _thread(
                tid: _pagedTid,
                first: 31,
                last: 45,
                quoter: 31,
                quoted: 19,
                page: 2,
                replies: 44,
              )
            : _thread(
                tid: _pagedTid,
                last: 30,
                page: 1,
                hasNext: true,
                replies: 44,
              ),
      );
      final repository = ForumRepository(
        ChhClient(
          fetchers: [forum],
          threadRequestInterval: Duration.zero,
          dispatchParser: parseForumInline,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  AppEdgeGesturePageRoute<void>(
                    builder: (_) => ThreadDetailPage(
                      tid: _pagedTid,
                      title: 'Resume refresh',
                      repository: repository,
                      observedReplies: 44,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      final reader = find.byType(ThreadDetailPage);
      final list = find.byType(Scrollable).first;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('第21楼第0段'),
        600,
        scrollable: list,
      );
      await tester.pumpAndSettle();
      final bar =
          MediaQuery.of(tester.element(reader)).padding.top +
          NavOverlay.barHeight;
      final y21 = tester.getTopLeft(find.textContaining('第21楼第0段')).dy;
      // Position floor 20 below the navigation bar even with the compact comment rows.
      await tester.drag(list, Offset(0, bar + 100 - y21));
      await tester.pumpAndSettle(const Duration(seconds: 2));
      Navigator.of(tester.element(reader)).pop();
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(threadReadIndex.positionOf(_pagedTid)?.floor, 20);

      final replies = find.textContaining('展开', findRichText: true);
      for (final round in [1, 2]) {
        await tester.tap(find.text('Open'));
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle(const Duration(seconds: 1));
        final marker = find.text('上次读到这里');
        expect(marker, findsOneWidget, reason: 'round $round');
        expect(replies, findsOneWidget, reason: 'page 2 grouped, round $round');
        // The marker row still sits flush under the bar, with floor 19's new
        // reply row hidden above it.
        final markerRow = find.ancestor(
          of: marker,
          matching: find.byWidgetPredicate(
            (widget) => widget is SizedBox && widget.height == 58,
          ),
        );
        expect(
          tester.getTopLeft(markerRow.first).dy,
          moreOrLessEquals(bar, epsilon: .5),
          reason: 'round $round',
        );
        expect(
          tester.getCenter(replies).dy,
          lessThan(bar),
          reason: 'the new reply row stays under the bar, round $round',
        );
        Navigator.of(tester.element(reader)).pop();
        await tester.pumpAndSettle(const Duration(seconds: 2));
        expect(threadReadIndex.positionOf(_pagedTid)?.floor, 20);
      }
    },
  );
}
