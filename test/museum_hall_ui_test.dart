import 'dart:io';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/museum/museum_downloader.dart';
import 'package:chh_app/museum/museum_marks.dart';
import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/pages/museum_halls_page.dart';
import 'package:chh_app/pages/museum_list_page.dart';
import 'package:chh_app/pages/museum_page.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/widgets/museum_exhibit.dart';
import 'package:chh_app/widgets/museum_rows.dart';
import 'package:chh_app/widgets/museum_sheets.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/museum_fixture.dart';

const _tid = 920001;

Widget _app(Widget home) =>
    MaterialApp(theme: buildAppTheme(Brightness.light), home: home);

MuseumEntry _entry(
  int tid, {
  String? title,
  MuseumStatus status = const MuseumStatus(),
  MuseumJobState job = MuseumJobState.done,
  int newReplies = 0,
  int year = 2025,
}) => MuseumEntry(
  tid: tid,
  title: title ?? '合成藏品 $tid',
  fid: 290,
  forumName: '桌面与外设',
  author: '北窗',
  postedAt: DateTime(year, 11, 20),
  archivedAt: DateTime(2026, 12, 8, 21, 40),
  pages: 1,
  floors: 9,
  images: 12,
  status: status,
  job: job,
  newReplies: newReplies,
);

MuseumStatus _status(MuseumStatusState state, {int blocked = 0}) =>
    MuseumStatus(
      state: state,
      reason: 'admin',
      blocked: blocked,
      foundAt: DateTime.now().subtract(const Duration(days: 3)),
      checkedAt: DateTime.now(),
    );

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('museum-hall-ui-');
    museumStore.resetForTesting(compute: inlineCompute);
    await museumStore.attach(dir);
    // 一律走假论坛,不联网。
    museumDownloader = MuseumDownloader(
      store: museumStore,
      client: ChhClient(fetchers: [FakeForum({})]),
      images: FakeImages(),
    );
  });
  tearDown(() async {
    await museumStore.flush();
    museumStore.resetForTesting();
    await dir.delete(recursive: true);
  });

  Future<void> add(WidgetTester tester, MuseumEntry entry, {MuseumJob? job}) =>
      tester.runAsync(
        () async => museumStore.create(
          entry,
          job ?? MuseumJob(totalPages: entry.pages),
        ),
      );

  testWidgets('首页:特展只在有看不到的藏品时出现,展厅卡列最近两件', (tester) async {
    await add(tester, _entry(1));
    await tester.pumpWidget(_app(const MuseumPage()));
    await tester.pumpAndSettle();
    expect(find.text('特展'), findsNothing);
    expect(find.text('展厅'), findsOneWidget);
    expect(find.text('整理'), findsOneWidget);
    expect(find.text('1 件 · 最近 12月8日'), findsOneWidget);

    await add(tester, _entry(2, status: _status(MuseumStatusState.gone)));
    await tester.pumpAndSettle();
    expect(find.text('特展'), findsOneWidget);
    expect(find.textContaining('论坛上已经看不到的'), findsOneWidget);
    expect(find.textContaining('发现消失'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('museum-special')));
    await tester.pumpAndSettle();
    expect(find.byType(MuseumCatalogRow), findsOneWidget);
    expect(find.text('已在论坛消失'), findsOneWidget);
  });

  testWidgets('目录行挤不下时只截作者名', (tester) async {
    tester.view.physicalSize = const Size(1170, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await add(
      tester,
      _entry(1)
        ..author = '名字特别特别特别特别特别长的那一位坛友'
        ..postedAt = DateTime(2025, 12, 22),
    );
    await tester.pumpWidget(
      _app(MuseumListPage(hallId: museumStore.halls.single.id)),
    );
    await tester.pumpAndSettle();
    for (final text in ['No.0001 ', ' · 12月22日 · 9 楼']) {
      final box = tester.renderObject<RenderParagraph>(find.text(text));
      expect(box.didExceedMaxLines, isFalse, reason: text);
    }
    expect(
      tester
          .renderObject<RenderParagraph>(find.textContaining('名字特别'))
          .didExceedMaxLines,
      isTrue,
    );
  });

  testWidgets('整理展厅是一张卡;「整理」单独可点;菜单不重复写占用', (tester) async {
    final semantics = tester.ensureSemantics();
    await add(tester, _entry(1));
    await tester.runAsync(() async => museumStore.createHall('空的'));
    await tester.pumpWidget(_app(const MuseumPage()));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('^整理展厅'))).label,
      isNot(contains('\n展厅')),
    );
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.textContaining('占用'), findsNothing);
    await tester.tap(find.text('整理展厅'));
    await tester.pumpAndSettle();
    expect(find.byType(ReorderableListView), findsOneWidget);
    await tester.tap(
      find.byKey(ValueKey('museum-hall-more-${museumStore.halls.first.id}')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭'), findsOneWidget);
    semantics.dispose();
    await tester.runAsync(museumStore.flush);
  });

  testWidgets('首页菜单:建展厅、整理、核对、导出全部、导入', (tester) async {
    await add(tester, _entry(1));
    await tester.pumpWidget(_app(const MuseumPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    for (final label in [
      '新建展厅',
      '整理展厅',
      '核对全部现状',
      '改名、合并、排序',
      '约 1 分钟',
      '导出全部馆藏',
      '导入备份',
      '卸载 App 会一起删掉馆藏。换手机前先导出全部馆藏。',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byTooltip('关闭'), findsOneWidget);
    await tester.tap(find.text('导出全部馆藏'));
    await tester.pumpAndSettle();
    expect(find.text('备份包'), findsOneWidget);
    expect(find.text('长图'), findsNothing);
    expect(find.text('网页'), findsNothing);
    expect(find.text('导出的东西里没有你的账号信息。'), findsOneWidget);
  });

  testWidgets('展厅页按年份分组,可换排序,现状写在行里', (tester) async {
    await add(tester, _entry(1, year: 2024));
    await add(
      tester,
      _entry(2, status: _status(MuseumStatusState.part, blocked: 3)),
    );
    final hall = museumStore.halls.single;
    await tester.pumpWidget(_app(MuseumListPage(hallId: hall.id)));
    await tester.pumpAndSettle();
    expect(find.text('收着桌面与外设的帖子'), findsOneWidget);
    expect(find.text('2025  1 件'), findsOneWidget);
    expect(find.text('2024  1 件'), findsOneWidget);
    expect(find.text('3 楼被屏蔽'), findsOneWidget);
    await tester.tap(find.text('发帖时间'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('入藏时间'));
    await tester.pumpAndSettle();
    expect(find.text('2026  2 件'), findsOneWidget);
    expect(
      museumGroups(museumStore.recent, MuseumSort.floors).single.$1,
      isNull,
    );
  });

  testWidgets('整理展厅:改名', (tester) async {
    await add(tester, _entry(1));
    final hall = museumStore.halls.single;
    await tester.pumpWidget(_app(const MuseumHallsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('museum-hall-more-${hall.id}')));
    await tester.pumpAndSettle();
    // 非空展厅不能删;只有一个展厅时没有合并。
    expect(find.text('删除展厅'), findsNothing);
    expect(find.text('合并到别的展厅'), findsNothing);
    await tester.tap(find.text('改名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '书房');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('书房'), findsOneWidget);
    await tester.runAsync(museumStore.flush);
  });

  testWidgets('展签弹层:现状、补存新回复;整帖屏蔽有说明,消失后不能补存', (tester) async {
    await add(
      tester,
      _entry(_tid, status: _status(MuseumStatusState.ok), newReplies: 3),
    );
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showMuseumSheet(context, _tid),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('论坛上还在 · 刚刚核对'), findsOneWidget);
    expect(find.text('补存新回复'), findsOneWidget);
    expect(find.text('3 条'), findsOneWidget);

    Future<void> set(MuseumStatusState state) async {
      await tester.runAsync(() async {
        museumStore[_tid]!.status = _status(state, blocked: 1);
        museumStore.touch(_tid);
        await museumStore.flush();
      });
      await tester.pumpAndSettle();
    }

    await set(MuseumStatusState.banned);
    expect(find.textContaining('论坛上整帖已被管理员屏蔽 · 3 天前发现'), findsOneWidget);
    expect(find.textContaining('以后补存也不会用屏蔽后的版本覆盖它'), findsOneWidget);
    await set(MuseumStatusState.part);
    expect(find.textContaining('论坛上有 1 楼被屏蔽 · 3 天前发现'), findsOneWidget);
    await set(MuseumStatusState.gone);
    expect(find.textContaining('论坛上已看不到 · 3 天前发现'), findsOneWidget);
    expect(find.text('补存新回复'), findsNothing);
  });

  testWidgets('失败停下的任务:进度条按已存页数 ÷ 总页数', (tester) async {
    await add(
      tester,
      _entry(_tid, job: MuseumJobState.failed)..pages = 36,
      job: MuseumJob(totalPages: 42, savedPages: 36),
    );
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showMuseumSheet(context, _tid),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('页 36 / 42'), findsOneWidget);
    expect(tester.widget<MuseumBar>(find.byType(MuseumBar)).value, 36 / 42);
  });

  testWidgets('藏品页:屏蔽说明、入藏时就屏蔽的提示、展签里的补存', (tester) async {
    await add(
      tester,
      _entry(
        _tid,
        status: _status(MuseumStatusState.part, blocked: 1),
        newReplies: 2,
      ),
    );
    await tester.runAsync(() async {
      await museumStore.writeMarks(museumStore[_tid]!, {
        2: MuseumMark(
          kind: MuseumMarkKind.suppressed,
          reason: 'author',
          foundAt: DateTime(DateTime.now().year, 12, 25),
        ),
      });
    });
    const posts = [
      Post(
        pid: 1,
        floor: 1,
        author: '北窗',
        timeRaw: '2026-12-06',
        content: [TextBlock('主楼。')],
      ),
      Post(
        pid: 2,
        floor: 2,
        author: '青柠',
        timeRaw: '2026-12-07',
        content: [TextBlock('这是原文。')],
      ),
      Post(
        pid: 3,
        floor: 3,
        author: '南山',
        timeRaw: '2026-12-07',
        content: [],
        lock: PostLock(text: '作者被禁止或删除 内容自动屏蔽', needsPassword: false),
      ),
    ];
    await tester.pumpWidget(
      _app(
        ThreadDetailPage(
          tid: _tid,
          title: '合成',
          exhibit: true,
          loadPage: (_, _, _) async => const ThreadDetail(
            tid: _tid,
            title: '合成',
            posts: posts,
            page: PageInfo(current: 1, hasNext: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('论坛上多了 2 条回复'), findsOneWidget);
    expect(find.text('补存'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('入藏时就已被屏蔽，没能存下原文'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('此楼在论坛上已被屏蔽（作者被禁言，12月25日发现），下面是入藏时的原文'), findsOneWidget);
    expect(find.byType(MuseumCapturedNotice), findsOneWidget);
  });

  testWidgets('普通帖子页:管理员屏蔽的楼照旧,只有藏品页当屏蔽楼', (tester) async {
    const text = '该帖被管理员或版主屏蔽';
    const post = Post(
      pid: 5,
      floor: 2,
      floorIsKnown: true,
      author: '青柠',
      timeRaw: '2026-12-07',
      content: [],
      lock: PostLock(text: text, needsPassword: false),
    );
    await tester.pumpWidget(
      _app(const Scaffold(body: PostCard(post: post, isOpening: false))),
    );
    // 改动前的样子:锁定面板、原文案,名字和头像不变淡。
    expect(find.byKey(const ValueKey('post-lock-5')), findsOneWidget);
    expect(find.text(text), findsOneWidget);
    expect(find.byKey(const ValueKey('suppressed-content-5')), findsNothing);
    expect(find.byKey(const ValueKey('suppressed-avatar-5')), findsNothing);
    expect(find.byType(MuseumCapturedNotice), findsNothing);
    final t = AppTokens.of(tester.element(find.byType(PostCard)));
    expect(tester.widget<Text>(find.text('青柠')).style!.color, t.text);

    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: MuseumExhibitScope(
            tid: _tid,
            child: PostCard(post: post, isOpening: false),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('post-lock-5')), findsNothing);
    expect(find.byType(MuseumCapturedNotice), findsOneWidget);
  });

  testWidgets('补存换了清单,藏品页原地重读,顶上那一楼不动', (tester) async {
    await add(tester, _entry(_tid));
    var floors = 40;
    var restored = false;
    Post post(int n) => Post(
      pid: n,
      floor: n,
      floorIsKnown: true,
      author: '作者$n',
      timeRaw: '2026-12-07',
      content: [
        TextBlock('第 $n 楼的话'),
        // 第 3 楼恢复原文后多出好几行,后面各行的序号都跟着变。
        if (n == 3 && restored)
          for (var i = 0; i < 6; i++) TextBlock('恢复的第 $i 段'),
      ],
    );
    await tester.pumpWidget(
      _app(
        ThreadDetailPage(
          tid: _tid,
          title: '合成',
          exhibit: true,
          loadPage: (page, _, _) async => ThreadDetail(
            tid: _tid,
            title: '合成',
            posts: [
              for (var n = (page - 1) * 30 + 1; n <= page * 30; n++)
                if (n <= floors) post(n),
            ],
            page: PageInfo(current: page, hasNext: page * 30 < floors),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final target = find.text('第 20 楼的话');
    await tester.scrollUntilVisible(
      target,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 200));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(target).dy;

    floors = 50;
    restored = true;
    await tester.runAsync(() async {
      museumStore[_tid]!.revision = 1;
      museumStore.touch(_tid);
      await museumStore.flush();
    });
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(target).dy, moreOrLessEquals(before, epsilon: 1));
    await tester.scrollUntilVisible(
      find.text('第 50 楼的话'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
  });

  testWidgets('打不开的帖子递上馆藏里那一份', (tester) async {
    await add(tester, _entry(_tid));
    Widget thread(int tid) => ThreadDetailPage(
      key: ValueKey(tid),
      tid: tid,
      title: '合成',
      loadPage: (_, _, _) async =>
          throw const PageMessage(PageMessageKind.message, '指定的主题不存在或已被删除'),
    );
    await tester.pumpWidget(_app(thread(_tid)));
    await tester.pumpAndSettle();
    expect(find.text('指定的主题不存在或已被删除'), findsOneWidget);
    expect(find.text('馆藏里存着一份'), findsOneWidget);
    expect(find.text('打开藏品'), findsOneWidget);
    expect(find.textContaining('12月8日入藏 · 9 楼 · 12 张图'), findsOneWidget);
    // 馆藏里没有的照旧。
    await tester.pumpWidget(_app(thread(_tid + 1)));
    await tester.pumpAndSettle();
    expect(find.text('馆藏里存着一份'), findsNothing);
  });
}
