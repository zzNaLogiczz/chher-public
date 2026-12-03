import 'dart:async';

import 'package:chh_app/data/message_repository.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/messages_page.dart';
import 'package:chh_app/pages/pm_thread_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'messages_ui_test.dart' show app, phone;

class _PmTransport extends ChhFetcher {
  _PmTransport(this.read);
  final FutureOr<String> Function(Uri) read;
  final requests = <Uri>[];

  @override
  String get name => 'pm-fixture';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    requests.add(url);
    return ChhResponse(200, await read(url));
  }

  @override
  Future<ChhResponse> postForm(Uri url, Map<String, String> form) =>
      throw StateError('PM history tests perform no writes');
}

String _inbox(Iterable<int> ids, {int? next, String? refreshedPreview}) =>
    '''
<div id="ct"><form id="deletepmform">
${ids.map((id) => '''
<dl id="pmlist_$id"><dd class="pm_c">
<a href="home.php?mod=space&uid=$id">会话$id</a> 对 您 说 :
${refreshedPreview != null && id == 15 ? refreshedPreview : '会话内容$id'}
<span class="xg1">2026-11-25 12:${id.toString().padLeft(2, '0')}</span>
<a href="home.php?mod=space&do=pm&subop=view&touid=$id#last">查看</a>
</dd></dl>''').join()}
</form>
${next == null ? '' : '''
<div class="pg"><a class="nxt" href="home.php?mod=space&do=pm&filter=privatepm&marker=from-pager&page=$next">下一页</a></div>'''}
</div>''';

const _groupView =
    'https://www.chiphell.com/home.php?mod=space&do=pm&subop=view&plid=36&type=1';

String _message(int id) => '历史消息$id ${List.filled(42, '正文').join()}';

String _history(Iterable<int> ids, {int? older, int? newer}) =>
    '''
<div id="ct"><div id="pm_ul">
${ids.map((id) => '''
<dl id="pmlist_$id"><dd class="ptm">
<a class="xw1" href="home.php?mod=space&uid=2">对方</a>
<span class="xg1">2026-10-${id.toString().padLeft(2, '0')} 10:00</span>
${_message(id)}</dd></dl>''').join()}
</div><div class="pbm bbda cl"><div class="pg">
${older == null ? '' : '<span class="pgb"><a href="$_groupView&page=$older#last">上一页</a></span>'}
${newer == null ? '' : '<a class="nxt" href="$_groupView&page=$newer#last">下一页</a>'}
</div></div></div>''';

Iterable<int> _ids(int start, int end) =>
    Iterable.generate(end - start + 1, (i) => i + start);

void main() {
  testWidgets(
    'inbox traverses duplicate pages and refresh keeps loaded history',
    (tester) async {
      phone(tester);
      var firstPageVisits = 0;
      final transport = _PmTransport((url) {
        final q = url.queryParameters;
        if (q['do'] == 'notice') return '<div id="ct"></div>';
        final page = int.parse(q['page']!);
        if (page > 1) expect(q['marker'], 'from-pager');
        return switch (page) {
          1 => switch (++firstPageVisits) {
            1 => _inbox(_ids(8, 15), next: 2),
            2 => _inbox(_ids(8, 15), next: 2, refreshedPreview: '更新后的预览'),
            _ => _inbox(_ids(9, 16), next: 2),
          },
          2 => _inbox(_ids(8, 15), next: 3),
          3 => _inbox(_ids(1, 7)),
          _ => throw StateError('unexpected page $page'),
        };
      });
      await tester.pumpWidget(
        app(
          MessagesPage(
            repository: MessageRepository(ChhClient(fetchers: [transport])),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('私信').hitTestable().first);
      await tester.pumpAndSettle();
      final scroll = find.byType(CustomScrollView).hitTestable();
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('会话1').hitTestable(), findsOneWidget);
      expect(find.text('已显示全部消息').hitTestable(), findsOneWidget);

      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.drag(scroll, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('更新后的预览').hitTestable(), findsOneWidget);
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('会话1').hitTestable(), findsOneWidget);
      expect(
        transport.requests
            .where((url) => url.queryParameters['do'] == 'pm')
            .map((url) => url.queryParameters['page']),
        ['1', '2', '3', '1'],
      );

      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.drag(scroll, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('会话16').hitTestable(), findsOneWidget);
      expect(transport.requests.last.queryParameters['page'], '1');
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('会话1').hitTestable(), findsOneWidget);
      expect(find.text('已显示全部消息').hitTestable(), findsOneWidget);
      expect(
        transport.requests
            .where((url) => url.queryParameters['do'] == 'pm')
            .map((url) => url.queryParameters['page']),
        ['1', '2', '3', '1', '1', '2', '3'],
      );
    },
  );

  testWidgets(
    'conversation loads earlier pages in place and refresh keeps them',
    (tester) async {
      phone(tester);
      var latestVisits = 0;
      final transport = _PmTransport((url) {
        final q = url.queryParameters;
        expect(q['daterange'], isNull);
        expect(q['plid'], '36');
        expect(q['type'], '1');
        expect(url.hasFragment, isFalse);
        return switch (q['page']) {
          null => _history(_ids(17, ++latestVisits == 1 ? 26 : 27), older: 2),
          '2' => _history(_ids(9, 18), older: 1, newer: 3),
          '1' => _history(_ids(1, 9), newer: 2),
          final page => throw StateError('unexpected page $page'),
        };
      });
      await tester.pumpWidget(
        app(
          PmThreadPage(
            conversation: const PmConversation(
              id: '36',
              peer: '对方',
              preview: '',
              timeRaw: '',
              viewUrl: '$_groupView&daterange=1#last',
            ),
            repository: MessageRepository(ChhClient(fetchers: [transport])),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_message(26)).hitTestable(), findsOneWidget);
      expect(transport.requests.length, 1);

      final scroll = find.byType(CustomScrollView);
      final position = tester
          .widget<CustomScrollView>(scroll)
          .controller!
          .position;
      Future<void> scrollToEarlier() async {
        position.jumpTo(position.minScrollExtent + 100);
        await tester.pumpAndSettle();
        await tester.drag(scroll, const Offset(0, 110));
        await tester.pumpAndSettle();
      }

      await scrollToEarlier();
      expect(transport.requests.map((u) => u.queryParameters['page']), [
        null,
        '2',
      ]);
      expect(find.text(_message(17)).hitTestable(), findsOneWidget);
      await scrollToEarlier();
      expect(transport.requests.map((u) => u.queryParameters['page']), [
        null,
        '2',
        '1',
      ]);
      position.jumpTo(position.minScrollExtent);
      await tester.pumpAndSettle();
      final oldest = find.text(_message(1)).hitTestable();
      expect(oldest, findsOneWidget);
      final positionBeforeRefresh = tester.getTopLeft(oldest);
      await tester.drag(scroll, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(oldest, findsOneWidget);
      expect(tester.getTopLeft(oldest), positionBeforeRefresh);
      expect(transport.requests.map((u) => u.queryParameters['page']), [
        null,
        '2',
        '1',
        null,
      ]);

      await tester.scrollUntilVisible(
        find.text(_message(27)),
        450,
        scrollable: find.descendant(
          of: scroll,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_message(27)).hitTestable(), findsOneWidget);
    },
  );
}
