/// Interaction checks use a fake repository; no real private messages are sent.
library;

import 'dart:async';

import 'package:chh_app/data/message_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/pages/messages_page.dart';
import 'package:chh_app/pages/pm_thread_page.dart';
import 'package:chh_app/parser/header_parser.dart';
import 'package:chh_app/ui/app_button.dart';
import 'package:chh_app/ui/message_filters.dart';
import 'package:chh_app/ui/chat.dart';
import 'package:chh_app/widgets/lacquer_tab_scaffold.dart';
import 'package:chh_app/widgets/compact_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

const pmFixture = PmConversation(
  id: 'conversation-1',
  peer: '对方',
  preview: '最近一条消息',
  timeRaw: '2026-10-26 10:30',
  viewUrl:
      'https://www.chiphell.com/home.php?mod=space&do=pm&subop=view&plid=1',
);
const notice = Notice(
  id: 'notice-1',
  category: 'post',
  actor: '坛友',
  occurredAtText: '2026-10-26 10:30',
  summary: '坛友回复了你的装机帖',
  tid: 123,
  pid: 987,
  targetUrl:
      'https://www.chiphell.com/forum.php?mod=redirect&goto=findpost&ptid=123&pid=987',
);

class FakeMessages extends MessageRepository {
  int sends = 0;
  int reads = 0;
  int nextReads = 0;
  bool more = false;
  bool failNext = false;
  Object? readError;
  Completer<PostResult>? pending;
  PostResult response = const PostResult(PostResultKind.failed, '站点暂时无法发送');
  NoticeView? lastView;
  String? lastType;
  PmFilter? lastPm;
  bool emptyNotices = false;
  FakeMessages() : super(ChhClient(fetchers: []));
  @override
  Future<PmHistoryPage> conversation(
    String viewUrl, {
    bool refresh = true,
  }) async {
    reads++;
    if (readError != null) throw readError!;
    return const PmHistoryPage([
      PmMessage(
        author: '对方',
        authorUid: '2',
        timeRaw: '2026-10-26 10:30',
        text: '你好，这个配置看起来不错。',
      ),
    ]);
  }

  @override
  Future<PostResult> reply({
    required String viewUrl,
    required String message,
  }) async {
    sends++;
    return pending != null ? pending!.future : response;
  }

  @override
  Future<Paged<Notice>> notices({
    NoticeView view = NoticeView.all,
    String? type,
    int page = 1,
    bool refresh = false,
  }) async {
    lastView = view;
    lastType = type;
    return Paged(
      items: emptyNotices ? const [] : const [notice],
      page: PageInfo(current: page, hasNext: more),
      nextUrl: more
          ? 'https://www.chiphell.com/home.php?mod=space&do=notice&page=2&isread=1'
          : null,
    );
  }

  @override
  Future<Paged<Notice>> noticesNext(
    Paged<Notice> previous, {
    bool refresh = false,
  }) async {
    nextReads++;
    if (failNext) throw StateError('offline');
    return const Paged(items: [], page: PageInfo(current: 2, hasNext: false));
  }

  @override
  Future<Paged<PmConversation>> conversations({
    PmFilter filter = PmFilter.privatePm,
    int page = 1,
    bool refresh = false,
  }) async {
    lastPm = filter;
    return Paged(
      items: const [pmFixture],
      page: PageInfo(current: page, hasNext: false),
    );
  }
}

Widget app(Widget child) =>
    MaterialApp(theme: buildAppTheme(Brightness.light), home: child);
Future<void> showPm(WidgetTester tester, FakeMessages repository) async {
  await tester.pumpWidget(
    app(PmThreadPage(conversation: pmFixture, repository: repository)),
  );
  await tester.pumpAndSettle();
}

Future<void> pullPmToRefresh(WidgetTester tester) async {
  expect(find.byTooltip('刷新会话'), findsNothing);
  await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  hostDictationKeyboardTests('private message', (tester) async {
    phone(tester);
    await showPm(tester, FakeMessages());
    return find.byKey(const ValueKey('pm-input'));
  });
  testWidgets('dictation inserts and undoes private message text', (
    tester,
  ) async {
    phone(tester);
    final engine = installVoiceFixture();
    final repository = FakeMessages();
    await showPm(tester, repository);
    await expectHostDictation(
      tester,
      engine,
      find.byKey(const ValueKey('pm-input')),
    );
    expect(repository.sends, 0);
  });

  testWidgets('titled messages keep section state and shared back navigation', (
    tester,
  ) async {
    phone(tester);
    final repository = _CountingMessages();
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    MessagesBody(showTitle: true, repository: repository),
              ),
            ),
            child: const Text('打开消息'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开消息'));
    await tester.pumpAndSettle();
    final scaffold = tester.widget<LacquerTabScaffold>(
      find.byType(LacquerTabScaffold),
    );
    expect(scaffold.title, '消息');
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(repository.noticeReads, 1);
    expect(repository.pmReads, 0);
    await tester.tap(find.text('私信').hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('提醒').hitTestable().first);
    await tester.pumpAndSettle();
    expect(repository.noticeReads, 1);
    expect(repository.pmReads, 1);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(MessagesBody), findsNothing);
  });
  testWidgets('switching sections keeps both lists instead of reloading', (
    tester,
  ) async {
    phone(tester);
    final repository = _CountingMessages();
    await tester.pumpWidget(
      app(Scaffold(body: MessagesBody(repository: repository))),
    );
    await tester.pumpAndSettle();
    expect(repository.noticeReads, 1);
    // 私信列表在第一次切过去之前不加载
    expect(repository.pmReads, 0);
    await tester.tap(find.text('私信').hitTestable().first);
    await tester.pumpAndSettle();
    expect(repository.pmReads, 1);
    await tester.tap(find.text('提醒').hitTestable().first);
    await tester.pump();
    // 切回来是原来的列表:不重新请求,也不再做整列表淡入
    expect(repository.noticeReads, 1);
    final fading = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.text(notice.summary).hitTestable(),
            matching: find.byType(Opacity),
          ),
        )
        .where((o) => o.opacity < 1);
    expect(fading, isEmpty);
    await tester.tap(find.text('私信').hitTestable().first);
    await tester.pumpAndSettle();
    expect(repository.pmReads, 1);
  });
  testWidgets('a message the source marks as yours is your bubble', (
    tester,
  ) async {
    phone(tester);
    await showPm(tester, _SelfMarked());
    final bubble = tester.widget<ChatBubble>(
      find.ancestor(
        of: find.text('可以先看看实物'),
        matching: find.byType(ChatBubble),
      ),
    );
    expect(bubble.mine, isTrue);
    expect(tester.getCenter(find.text('可以先看看实物')).dx, greaterThan(195));
  });
  testWidgets('conversation title centers the peer name', (tester) async {
    phone(tester);
    await showPm(tester, FakeMessages());
    final name = tester.getCenter(
      find.descendant(
        of: find.byType(CompactScaffold),
        matching: find.byKey(const ValueKey('compact-scaffold-title')),
      ),
    );
    expect(name.dx, moreOrLessEquals(195, epsilon: 1));
  });
  test('notification route preserves exact source redirect and floor ID', () {
    final target = noticeThreadTarget(notice)!;
    expect(target.tid, 123);
    expect(target.gotoUrl, notice.targetUrl);
    expect(target.focusPid, 987);
    expect(target.focusOpeningFeedback, isFalse);
    expect(
      noticeThreadTarget(
        const Notice(
          id: 's',
          category: 'system',
          occurredAtText: '',
          summary: '系统公告',
        ),
      ),
      isNull,
    );
  });

  for (final category in ['rate', 'pcomment']) {
    test('$category notice keeps its PID and requests opening feedback', () {
      final target = noticeThreadTarget(
        Notice(
          id: 'feedback-$category',
          category: category,
          occurredAtText: notice.occurredAtText,
          summary: notice.summary,
          tid: notice.tid,
          pid: notice.pid,
          targetUrl: notice.targetUrl,
        ),
      )!;
      expect(target.tid, notice.tid);
      expect(target.gotoUrl, notice.targetUrl);
      expect(target.focusPid, notice.pid);
      expect(target.focusOpeningFeedback, isTrue);
    });
  }

  testWidgets('pm send capsule docks in place and enables only for text', (
    tester,
  ) async {
    phone(tester);
    final repository = FakeMessages();
    await showPm(tester, repository);
    final send = find.byKey(const ValueKey('pm-send'));
    final field = find.byKey(const ValueKey('pm-input'));
    final surface = find.descendant(
      of: send,
      matching: find.byKey(AppButton.surfaceKey),
    );
    final label = find.descendant(of: send, matching: find.text('发送'));
    expect(label, findsOneWidget);
    final empty = tester.getRect(surface);
    expect(empty.size, const Size(60, 36));
    expect(tester.getCenter(label), empty.center);
    expect(empty.right, 390 - 8);
    expect(tester.getSize(send).height, greaterThanOrEqualTo(44));
    expect(
      tester.widget<AppButton>(send).variant,
      AppButtonVariant.composerSend,
    );
    expect(tester.widget<AppButton>(send).onPressed, isNull);
    await tester.tap(send);
    await tester.pump();
    expect(repository.sends, 0);

    await tester.enterText(field, '打字以启用发送');
    await tester.pumpAndSettle();
    expect(tester.getRect(surface), empty);
    expect(tester.widget<AppButton>(send).onPressed, isNotNull);
    await tester.enterText(field, '  ');
    await tester.pumpAndSettle();
    expect(tester.getRect(surface), empty);
    expect(tester.widget<AppButton>(send).onPressed, isNull);
  });

  testWidgets(
    'failed send retains draft and rapid repeat cannot submit twice',
    (tester) async {
      phone(tester);
      final repository = FakeMessages()..pending = Completer<PostResult>();
      await showPm(tester, repository);
      await tester.enterText(
        find.byKey(const ValueKey('pm-input')),
        '请问电源的具体型号？',
      );
      await tester.pump();
      final originY = tester
          .getTopLeft(find.byKey(const ValueKey('pm-composer')))
          .dy;
      final send = find.byKey(const ValueKey('pm-send'));
      await tester.tap(send);
      await tester.pump();
      final button = tester.widget<AppButton>(send);
      expect(button.state, AppButtonState.busy);
      expect(button.label, '发送中');
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('pm-input')))
            .enabled,
        isFalse,
      );
      expect(
        tester.widget<ChatArrival>(find.byType(ChatArrival)).originY,
        originY,
      );
      await tester.tap(send);
      await tester.pump();
      expect(repository.sends, 1);
      repository.pending!.complete(
        const PostResult(PostResultKind.failed, '站点暂时无法发送'),
      );
      await tester.pumpAndSettle();
      expect(find.text('未送达，轻点重试'), findsOneWidget);
      expect(find.text('请问电源的具体型号？'), findsNWidgets(2));
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('pm-input')),
      );
      expect(field.controller!.text, '请问电源的具体型号？');
      expect(repository.reads, 1);
    },
  );

  testWidgets(
    'uncertain result keeps text and offers refresh without auto resend',
    (tester) async {
      final repository = FakeMessages()
        ..response = const PostResult(PostResultKind.unknown, 'unknown');
      await showPm(tester, repository);
      await tester.enterText(find.byKey(const ValueKey('pm-input')), '未确认的消息');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pm-send')));
      await tester.pumpAndSettle();
      expect(find.textContaining('发送结果未确认'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('pm-input')))
            .controller!
            .text,
        '未确认的消息',
      );
      await tester.pump();
      expect(repository.sends, 1);
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(repository.reads, 2);
      expect(repository.sends, 1);
    },
  );

  testWidgets(
    'confirmed success clears input, reloads and scrolls to the end',
    (tester) async {
      phone(tester);
      final repository = _RefreshingMessages()
        ..server = [for (var i = 0; i < 32; i++) _sent('$i', '已发送的私信 $i')];
      await showPm(tester, repository);
      final position = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!
          .position;
      position.jumpTo(0);
      await tester.pump();
      expect(position.pixels, lessThan(position.maxScrollExtent));
      await tester.enterText(find.byKey(const ValueKey('pm-input')), '谢谢分享');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pm-send')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('pm-input')))
            .controller!
            .text,
        isEmpty,
      );
      expect(repository.reads, 2);
      expect(repository.sends, 1);
      expect(position.pixels, closeTo(position.maxScrollExtent, .5));
      expect(find.text('谢谢分享').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'confirmed bubble appears before refresh and survives stale data',
    (tester) async {
      final repository = _RefreshingMessages();
      await showPm(tester, repository);
      repository.pending = Completer<PostResult>();
      repository.refresh = Completer<List<PmMessage>>();
      await _sendText(tester, '谢谢分享');
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ChatBubble), findsOneWidget);
      expect(
        tester.widget<ChatBubble>(find.byType(ChatBubble)).pending,
        isTrue,
      );
      repository.pending!.complete(
        const PostResult(PostResultKind.success, '发送成功'),
      );
      await tester.pumpAndSettle();
      expect(find.text('谢谢分享'), findsOneWidget);
      expect(tester.widget<ChatBubble>(find.byType(ChatBubble)).mine, isTrue);
      expect(repository.reads, 2);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('pm-input')))
            .enabled,
        isTrue,
      );
      repository.refresh!.complete(
        [],
      ); // Source has not reflected the send yet.
      await tester.pumpAndSettle();
      expect(find.text('谢谢分享'), findsOneWidget);
      repository.refresh = null;
      repository.server = [_sent('new-1', '谢谢分享')];
      await pullPmToRefresh(tester);
      await tester.pumpAndSettle();
      expect(find.text('谢谢分享'), findsOneWidget);
      expect(repository.sends, 1);
    },
  );

  testWidgets('a read arriving before the send response cannot duplicate it', (
    tester,
  ) async {
    final repository = _RefreshingMessages();
    await showPm(tester, repository);
    repository.refresh = Completer<List<PmMessage>>();
    await pullPmToRefresh(tester);
    await tester.pump();
    repository.pending = Completer<PostResult>();
    await _sendText(tester, '先到达的记录');
    repository.refresh!.complete([_sent('new-1', '先到达的记录')]);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('先到达的记录'), findsNWidgets(2)); // Bubble and draft.
    repository.refresh = null;
    repository.server = [_sent('new-1', '先到达的记录')];
    repository.pending!.complete(
      const PostResult(PostResultKind.success, '发送成功'),
    );
    await tester.pumpAndSettle();
    expect(find.text('先到达的记录'), findsOneWidget);
    expect(repository.sends, 1);
    await pullPmToRefresh(tester);
    await tester.pumpAndSettle();
    expect(find.text('先到达的记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('old identical text and repeated sends reconcile one for one', (
    tester,
  ) async {
    final repository = _RefreshingMessages()..server = [_sent('old', '收到')];
    await showPm(tester, repository);
    repository.refresh = Completer<List<PmMessage>>();
    await _sendText(tester, '收到');
    await _sendText(tester, '收到'); // Allowed while the read is still pending.
    expect(repository.sends, 2);
    expect(find.text('收到'), findsNWidgets(3));
    repository.refresh!.complete(repository.server);
    await tester.pumpAndSettle();
    expect(find.text('收到'), findsNWidgets(3));
    repository.refresh = null;
    repository.server = [_sent('old', '收到'), _sent('new-1', '收到')];
    for (var i = 0; i < 2; i++) {
      await pullPmToRefresh(tester);
      await tester.pumpAndSettle();
      expect(find.text('收到'), findsNWidgets(3));
    }
    repository.server = [...repository.server, _sent('new-2', '收到')];
    await pullPmToRefresh(tester);
    await tester.pumpAndSettle();
    expect(find.text('收到'), findsNWidgets(3));
    expect(repository.sends, 2);
  });

  testWidgets(
    'refresh failure cannot hide a confirmed send or restore its draft',
    (tester) async {
      final repository = _RefreshingMessages();
      await showPm(tester, repository);
      repository.refresh = Completer<List<PmMessage>>();
      await _sendText(tester, '确认收到');
      repository.refresh!.completeError(StateError('offline fixture'));
      await tester.pumpAndSettle();
      expect(find.text('确认收到'), findsOneWidget);
      expect(find.text('刷新未完成，轻点重试'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('pm-input')))
            .controller!
            .text,
        isEmpty,
      );
      expect(repository.sends, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'composer stays above keyboard and public messages have no send affordance',
    (tester) async {
      phone(tester);
      final repository = FakeMessages();
      await showPm(tester, repository);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      expect(
        tester.getRect(find.byKey(const ValueKey('pm-input'))).bottom,
        lessThanOrEqualTo(844 - 280),
      );
      await tester.pumpWidget(
        app(
          PmThreadPage(
            repository: repository,
            conversation: const PmConversation(
              id: 'g1',
              peer: '公共公告',
              preview: '',
              timeRaw: '',
              viewUrl:
                  'https://www.chiphell.com/home.php?mod=space&do=pm&subop=viewg&pmid=1',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pm-send')), findsNothing);
      final panel = tester.getRect(
        find.byKey(const ValueKey('pm-announcement')),
      );
      final label = tester.getRect(find.text('公共消息不能回复'));
      expect(panel, const Rect.fromLTRB(0, 462, 390, 564));
      expect(label.left, 20);
      expect(label.center.dy, panel.top + 6 + 22);
      expect(tester.getRect(find.byType(CustomScrollView)).bottom, panel.top);
    },
  );

  testWidgets(
    'server counters and all notification/private/public filters remain available',
    (tester) async {
      final previous = chhSession.badges;
      addTearDown(() => chhSession.badges = previous);
      chhSession.badges = const HeaderBadges(notices: 3, messages: 2);
      final repository = FakeMessages();
      await tester.pumpWidget(
        app(Scaffold(body: MessagesBody(repository: repository))),
      );
      await tester.pumpAndSettle();
      expect(find.text('提醒'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('私信'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      Future<void> pick(String current, String next) async {
        await tester.tap(find.text(current));
        await tester.pumpAndSettle();
        await tester.tap(find.text(next).last);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的帖子').last);
      await tester.pumpAndSettle();
      expect(repository.lastView, NoticeView.mypost);
      await tester.tap(find.text('点评').last);
      await tester.pumpAndSettle();
      expect(repository.lastType, 'pcomment');
      await pick('点评', '全部类型');
      expect(repository.lastType, isNull);
      await tester.tap(find.text('我的帖子'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用').last);
      await tester.pumpAndSettle();
      expect(repository.lastView, NoticeView.app);
      await tester.tap(find.text('全部类型').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('私信'));
      await tester.pumpAndSettle();
      expect(repository.lastPm, PmFilter.privatePm);
      await pick('私人消息', '公共消息');
      expect(repository.lastPm, PmFilter.announcePm);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notice type picker sits in the first date row and survives an empty list',
    (tester) async {
      final repository = FakeMessages();
      await tester.pumpWidget(
        app(Scaffold(body: MessagesBody(repository: repository))),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('message-filter-row'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(NoticeFilter)),
        findsOneWidget,
      );
      // 日期与选择按钮同一行
      expect(
        find.descendant(of: row, matching: find.byType(Text)),
        findsWidgets,
      );

      repository.emptyNotices = true;
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('系统').last);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部类型').last);
      await tester.pumpAndSettle();
      expect(find.text('没有系统提醒'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('message-filter-row')),
          matching: find.text('系统'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'pagination failure preserves existing messages and allows explicit retry',
    (tester) async {
      final repository = FakeMessages()
        ..more = true
        ..failNext = true;
      await tester.pumpWidget(
        app(Scaffold(body: MessagesBody(repository: repository))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('回复了你的装机帖', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('未能加载更多，轻点重试'), findsOneWidget);
      repository.failNext = false;
      await tester.tap(find.text('未能加载更多，轻点重试'));
      await tester.pumpAndSettle();
      expect(repository.nextReads, 2);
      expect(find.text('已显示全部消息'), findsOneWidget);
    },
  );

  testWidgets('send requiring login preserves the draft through login', (
    tester,
  ) async {
    final repository = FakeMessages()
      ..response = const PostResult(PostResultKind.loginRequired, '请先登录');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        routes: {'/login': (_) => const Scaffold(body: Text('登录页面'))},
        home: PmThreadPage(conversation: pmFixture, repository: repository),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('pm-input'));
    await tester.enterText(input, '登录后继续的私信');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pm-send')));
    await tester.pumpAndSettle();
    expect(find.text('请先登录'), findsOneWidget);
    expect(find.text('未送达，轻点重试'), findsNothing);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('登录页面'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '登录后继续的私信');
    expect(repository.reads, 2);
    expect(repository.sends, 1);
  });

  testWidgets('login state offers an actionable login route', (tester) async {
    final repository = FakeMessages()
      ..readError = const PageMessage(PageMessageKind.loginRequired, '请先登录');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        routes: {'/login': (_) => const Scaffold(body: Text('登录页面'))},
        home: PmThreadPage(conversation: pmFixture, repository: repository),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('登录后查看消息'), findsOneWidget);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('登录页面'), findsOneWidget);
  });
}

/// 会话里自己那条:源站标成"您",没有可比对的会话 UID 时也要认出来
class _SelfMarked extends FakeMessages {
  @override
  Future<PmHistoryPage> conversation(
    String viewUrl, {
    bool refresh = true,
  }) async => const PmHistoryPage([
    PmMessage(
      author: '您',
      timeRaw: '2026-6-30 10:53',
      text: '可以先看看实物',
      fromSelf: true,
    ),
  ]);
}

class _CountingMessages extends FakeMessages {
  int noticeReads = 0;
  int pmReads = 0;
  @override
  Future<Paged<Notice>> notices({
    NoticeView view = NoticeView.all,
    String? type,
    int page = 1,
    bool refresh = false,
  }) {
    noticeReads++;
    return super.notices(view: view, type: type, page: page, refresh: refresh);
  }

  @override
  Future<Paged<PmConversation>> conversations({
    PmFilter filter = PmFilter.privatePm,
    int page = 1,
    bool refresh = false,
  }) {
    pmReads++;
    return super.conversations(filter: filter, page: page, refresh: refresh);
  }
}

PmMessage _sent(String id, String text) => PmMessage(
  pmid: id,
  author: '您',
  fromSelf: true,
  timeRaw: '2026-11-11 16:00',
  text: text,
);

Future<void> _sendText(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('pm-input')), text);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('pm-send')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

class _RefreshingMessages extends FakeMessages {
  List<PmMessage> server = [];
  Completer<List<PmMessage>>? refresh;
  _RefreshingMessages() {
    response = const PostResult(PostResultKind.success, '发送成功');
  }
  @override
  Future<PmHistoryPage> conversation(
    String viewUrl, {
    bool refresh = true,
  }) async {
    reads++;
    return PmHistoryPage(await this.refresh?.future ?? server);
  }
}
