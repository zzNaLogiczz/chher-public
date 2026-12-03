import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/core/touch_sampling.dart';
import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/forum_threads_page.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';

const _frame = Duration(microseconds: 8333);
const _title = '示例 mini sea view 装机记录';
const _opening = 'Offline thread enters its first viewport';
const _detailHtml =
    '''
<div id="postlist"><table id="pid101"><tr>
<td><div class="authi"><strong><a href="space-uid-10.html">Local author</a></strong></div>
<a id="postnum101">楼主</a></td>
<td id="postmessage_101"><p>$_opening</p></td>
</tr></table></div>
''';

class _TestBinding extends AutomatedTestWidgetsFlutterBinding
    with ImmediateTapBinding {}

class _OfflineForum extends ChhFetcher {
  final detail = Completer<ChhResponse>();
  int detailRequests = 0;

  @override
  String get name => 'offline forum entry fixture';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    if (url.path.startsWith('/thread-')) {
      detailRequests++;
      return detail.future;
    }
    return ChhResponse(
      200,
      File('test_data/thread_list_synthetic.html').readAsStringSync(),
    );
  }
}

void _packet(WidgetTester tester, ui.PointerChange change, Offset position) {
  final timestamp = Duration(
    microseconds: tester.binding.clock.now().microsecondsSinceEpoch,
  );
  tester.binding.platformDispatcher.onPointerDataPacket!(
    ui.PointerDataPacket(
      data: [
        ui.PointerData(
          viewId: tester.view.viewId,
          timeStamp: timestamp,
          change: change,
          kind: ui.PointerDeviceKind.touch,
          device: 1,
          physicalX: position.dx * tester.view.devicePixelRatio,
          physicalY: position.dy * tester.view.devicePixelRatio,
        ),
      ],
    ),
  );
}

void main() {
  _TestBinding();
  testWidgets(
    'forum tap starts the cold slide without dropping a 120Hz slot',
    (tester) async {
      tester.view.devicePixelRatio = 4;
      tester.view.physicalSize = const Size(1440, 3168);
      tester.view.display.refreshRate = 60;
      final sampling = TouchSampling(frames: 2);
      addTearDown(sampling.dispose);
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.resetRefreshRate);
      final transport = _OfflineForum();
      final repository = ForumRepository(
        ChhClient(
          fetchers: [transport],
          dispatchParser: parseForumInline,
          threadRequestInterval: Duration.zero,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: ForumThreadsPage(
            fid: 290,
            title: 'Offline forum',
            repository: repository,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final position = tester.getCenter(find.text(_title));
      _packet(tester, ui.PointerChange.down, position);
      _packet(tester, ui.PointerChange.up, position);
      final reader = find.byType(ThreadDetailPage, skipOffstage: false);
      for (var frame = 1; frame <= 49; frame++) {
        var submitted = false;
        tester.binding.addPostFrameCallback((_) => submitted = true);
        await tester.pump(_frame);
        expect(submitted, isTrue, reason: 'No scene submitted on slot $frame');
        if (frame == 1) {
          expect(reader, findsOneWidget);
          expect(transport.detailRequests, 0);
        }
        if (frame == 2) {
          final route = ModalRoute.of(tester.element(reader))!;
          expect(route.animation!.value, greaterThan(0));
        }
        expect(find.text(_opening), findsNothing);
      }
      expect(transport.detailRequests, 1);

      transport.detail.complete(const ChhResponse(200, _detailHtml));
      await tester.pumpAndSettle(_frame);
      expect(find.text(_opening), findsOneWidget);
      Navigator.of(tester.element(reader)).pop();
      await tester.pumpAndSettle(_frame);
      expect(reader, findsNothing);

      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final start = tester.getCenter(find.text(_title));
      final previousOffset = scroll.pixels;
      _packet(tester, ui.PointerChange.down, start);
      for (var step = 1; step <= 8; step++) {
        await tester.pump(_frame);
        _packet(
          tester,
          ui.PointerChange.move,
          start - Offset(0, 24 * step.toDouble()),
        );
      }
      _packet(tester, ui.PointerChange.up, start - const Offset(0, 192));
      await tester.pumpAndSettle(_frame);
      expect(scroll.pixels, greaterThan(previousOffset));
      expect(reader, findsNothing);
      expect(transport.detailRequests, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
