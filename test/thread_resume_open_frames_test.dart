import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/data/thread_read_index.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';

const _frame = Duration(microseconds: 8333);

class _Forum extends ChhFetcher {
  _Forum(this.html);
  final String html;
  int requests = 0;
  @override
  String get name => 'offline resume bench';
  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    requests++;
    return ChhResponse(200, html);
  }
}

String _thread() {
  final buffer = StringBuffer(
    '<html><body><div id="wp"><h1 id="thread_subject">Resume bench</h1><div id="postlist">',
  );
  for (var floor = 1; floor <= 50; floor++) {
    final pid = 1000 + floor;
    final label = floor == 1 ? '楼主' : '$floor#';
    final paragraphs = [
      for (var p = 0; p < 4; p++)
        '<p>第$floor楼第$p段：这是一段用于测量排版开销的较长正文，包含不同的汉字组合，比如减负、考试、学校、家长、老师、制度、选拔、资源、财富、分配。</p>',
    ].join();
    buffer.write(
      '<table id="pid$pid"><tr><td><div class="authi"><strong><a href="space-uid-$floor.html">user$floor</a></strong></div>'
      '<a id="postnum$pid">$label</a></td><td id="postmessage_$pid">$paragraphs</td></tr></table>',
    );
  }
  buffer.write('</div></div></body></html>');
  return buffer.toString();
}

void main() {
  testWidgets('a cached resume keeps the first frame light and lands later', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 905);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final forum = _Forum(_thread());
    final repository = ForumRepository(
      ChhClient(
        fetchers: [forum],
        threadRequestInterval: Duration.zero,
        dispatchParser: parseForumInline,
      ),
    );
    ThreadReadPosition? resume;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                AppEdgeGesturePageRoute<void>(
                  builder: (_) => ThreadDetailPage(
                    tid: 42077,
                    title: 'Resume bench',
                    repository: repository,
                    observedReplies: 49,
                    debugResumePosition: resume,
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
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(reader)).pop();
    await tester.pumpAndSettle();
    resume = const ThreadReadPosition(
      stream: ThreadReadPositionStream.thread,
      pid: 1030,
      floor: 30,
      page: 1,
      ratio: 0,
      at: 30,
    );
    for (final round in [1, 2]) {
      await tester.tap(find.text('Open'));
      await tester.pump(_frame);
      // The route's first frame lays out what is on screen, not the whole
      // prefix up to the 30th floor.
      final built = find
          .textContaining(RegExp(r'^第\d+楼第0段'), skipOffstage: false)
          .evaluate()
          .length;
      expect(built, lessThan(6), reason: 'round $round built $built floors');
      await tester.pumpAndSettle();
      final anchor = find.textContaining('第30楼第0段').hitTestable();
      expect(anchor, findsOneWidget, reason: 'round $round');
      final marker = find.text('上次读到这里');
      expect(marker, findsOneWidget);
      final media = MediaQuery.of(tester.element(reader));
      expect(
        tester.getTopLeft(marker).dy,
        lessThan(media.padding.top + 120),
        reason: 'the marker lands under the bar',
      );
      Navigator.of(tester.element(reader)).pop();
      await tester.pumpAndSettle();
    }
  });
}
