import 'dart:io';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/museum/museum_downloader.dart';
import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_rules.dart';
import 'package:chh_app/pages/museum_page.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/ui/chrome_button.dart';
import 'package:chh_app/widgets/museum_cover.dart';
import 'package:chh_app/widgets/museum_me_card.dart';
import 'package:chh_app/widgets/museum_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/museum_fixture.dart';

const _tid = 910001;

ThreadDetail _detail() => const ThreadDetail(
  tid: _tid,
  fid: 290,
  forumName: '桌面与外设',
  title: '合成藏品标题',
  posts: [
    Post(
      pid: 1,
      floor: 1,
      author: '北窗',
      authorUid: '1001',
      timeRaw: '2026-12-06',
      content: [TextBlock('搬家以后书房一直很乱。')],
    ),
  ],
  page: PageInfo(current: 1, hasNext: false),
);

Widget _app(Widget home) =>
    MaterialApp(theme: buildAppTheme(Brightness.light), home: home);

Widget _thread({bool exhibit = false}) => ThreadDetailPage(
  tid: _tid,
  title: '合成藏品标题',
  exhibit: exhibit,
  loadPage: (_, _, _) async => _detail(),
);

Future<MuseumEntry> _enroll(
  WidgetTester tester, {
  int tid = _tid,
  MuseumJobState job = MuseumJobState.done,
  String? cover,
}) async => (await tester.runAsync(() async {
  final entry = await museumStore.create(
    MuseumEntry(
      tid: tid,
      title: '合成藏品标题 $tid',
      fid: 290,
      forumName: '桌面与外设',
      author: '北窗',
      authorUid: '1001',
      postedAt: DateTime(2026, 12, 6),
      archivedAt: DateTime(2026, 12, 28, 21, 40),
      pages: 1,
      floors: 9,
      images: 12,
      pageBytes: 18 << 20,
      cover: cover,
      job: job,
    ),
    MuseumJob(totalPages: 2, savedPages: 1),
  );
  return entry;
}))!;

List<String> _tooltips(WidgetTester tester) => [
  for (final item in tester.widget<ChromeGroup>(find.byType(ChromeGroup)).items)
    item.tooltip,
];

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('museum-ui-');
    museumStore.resetForTesting(compute: inlineCompute);
    await museumStore.attach(dir);
  });
  tearDown(() async {
    await museumStore.flush();
    museumStore.resetForTesting();
    await dir.delete(recursive: true);
  });

  testWidgets('入藏按钮三态跟着任务实时变', (tester) async {
    await tester.pumpWidget(_app(_thread()));
    await tester.pumpAndSettle();
    expect(_tooltips(tester), ['帖内搜索', '入藏', '查看原页面', '阅读设置']);
    expect(find.byKey(const ValueKey('museum-none')), findsOneWidget);

    final entry = await _enroll(tester, job: MuseumJobState.running);
    await tester.pump();
    expect(find.byKey(const ValueKey('museum-running')), findsOneWidget);
    await tester.tap(find.byTooltip('入藏'));
    await tester.pumpAndSettle();
    expect(find.text('正在入藏'), findsOneWidget);
    expect(find.text('可以接着读，也可以离开这一页'), findsOneWidget);
    expect(find.text('取消入藏'), findsOneWidget);
    expect(find.text('No.0001'), findsOneWidget);

    // 开着弹层时下完了,原地换成展签。
    await tester.runAsync(() async {
      entry.job = MuseumJobState.done;
      museumStore.touch(_tid);
      await museumStore.flush();
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('museum-done')), findsOneWidget);
    expect(find.text('已入藏'), findsOneWidget);
    expect(find.text('9 楼 · 12 张图 · 18 MB'), findsOneWidget);
    expect(find.text('在馆藏里打开'), findsOneWidget);
    await tester.tap(find.text('移出馆藏'));
    await tester.pumpAndSettle();
    expect(find.text('移出馆藏？'), findsOneWidget);
    expect(find.text('存下的内容和图片会删掉，论坛上的原帖不受影响。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(museumStore[_tid], isNotNull);
  });

  testWidgets('没接上馆藏目录时帖子页保持原样', (tester) async {
    // 在真实时钟里重置,写盘队列才不会绑在测试的假时钟上。
    await tester.runAsync(() async => museumStore.resetForTesting());
    await tester.pumpWidget(_app(_thread()));
    await tester.pumpAndSettle();
    expect(_tooltips(tester), ['帖内搜索', '查看原页面', '阅读设置']);
  });

  testWidgets('藏品页只读:展签、末尾、胶囊,没有回复和收藏', (tester) async {
    await _enroll(tester);
    await tester.pumpWidget(_app(_thread(exhibit: true)));
    await tester.pumpAndSettle();
    // 页面里没有图,不给图集。
    expect(_tooltips(tester), ['分享和导出', '展签', '阅读设置']);
    expect(find.text('北窗 · 2026年12月6日发帖 · 桌面与外设'), findsOneWidget);
    expect(find.byKey(const ValueKey('museum-plaque')), findsOneWidget);
    expect(find.text('No.0001'), findsOneWidget);
    expect(find.text('原帖'), findsOneWidget);
    expect(find.text('在这件藏品里搜索…'), findsOneWidget);
    expect(
      find.text(museumEndLabel(DateTime(2026, 12, 28, 21, 40))),
      findsOneWidget,
    );
    expect(find.text('写回复…'), findsNothing);
    expect(find.byTooltip('收藏'), findsNothing);
    expect(museumExhibitsOpen, 1);

    await tester.longPress(find.byTooltip('更多操作').first);
    await tester.pumpAndSettle();
    expect(find.text('复制文字'), findsNothing);
    await tester.tap(find.byTooltip('更多操作').first);
    await tester.pumpAndSettle();
    expect(find.text('复制文字'), findsOneWidget);
    for (final write in ['回复', '点评', '评分', '加入黑名单']) {
      expect(find.text(write), findsNothing);
    }

    await tester.pumpWidget(const SizedBox());
    expect(museumExhibitsOpen, 0);
  });

  testWidgets('弹层里的页数和图数,读屏跟着画面变', (tester) async {
    final semantics = tester.ensureSemantics();
    final entry = await _enroll(tester, job: MuseumJobState.running);
    await tester.pumpWidget(_app(_thread()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('入藏'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'页 1 / 2')), findsOneWidget);
    await tester.runAsync(() async {
      entry.pages = 2;
      museumStore.touch(_tid);
      await museumStore.flush();
    });
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp(r'页 2 / 2')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'页 1 / 2')), findsNothing);
    semantics.dispose();
  });

  testWidgets('失败的弹层标题是「没存完」', (tester) async {
    await _enroll(tester, job: MuseumJobState.failed);
    await tester.pumpWidget(_app(_thread()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('入藏'));
    await tester.pumpAndSettle();
    expect(find.text('没存完'), findsOneWidget);
    expect(find.text('正在入藏'), findsNothing);
    expect(find.text('继续入藏'), findsOneWidget);
  });

  testWidgets('我的页入口卡:没有藏品、没有封面、有封面', (tester) async {
    await tester.pumpWidget(_app(const Scaffold(body: MuseumMeCard())));
    expect(find.text('还没有藏品'), findsOneWidget);
    expect(find.byType(MuseumCover), findsNothing);

    await _enroll(tester);
    await tester.pump();
    expect(find.text('1 件'), findsOneWidget);
    expect(find.byType(MuseumCover), findsNothing);

    for (var tid = 2; tid <= 5; tid++) {
      await _enroll(tester, tid: tid, cover: 'ab/cd/missing.jpg');
    }
    await tester.pump();
    expect(find.text('5 件'), findsOneWidget);
    expect(find.byType(MuseumCover), findsNWidgets(3));
    // 叠图区按实际张数占位。
    double width() => tester
        .getSize(
          find
              .ancestor(
                of: find.byType(MuseumCover).first,
                matching: find.byType(Stack),
              )
              .first,
        )
        .width;
    expect(width(), 76);
    for (var tid = 3; tid <= 5; tid++) {
      await tester.runAsync(() => museumStore.remove(tid));
    }
    await tester.pump();
    expect(width(), 44);
  });

  testWidgets('馆藏首页:正在入藏的排最前,下面是总数', (tester) async {
    await _enroll(tester, tid: 1);
    await _enroll(tester, tid: 2, job: MuseumJobState.running);
    await _enroll(tester, tid: 3);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const MuseumPage()));
    await tester.pumpAndSettle();
    expect(find.text('最近入藏'), findsOneWidget);
    expect(find.text('共 3 件'), findsOneWidget);
    expect(find.textContaining('正在入藏 · 第 1 / 2 页'), findsOneWidget);
    final running = tester.getTopLeft(
      find.byKey(const ValueKey('museum-row-2')),
    );
    expect(
      running.dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('museum-row-3'))).dy,
      ),
    );
  });

  testWidgets('大帖确认写清页数、图数和只存楼主', (tester) async {
    MuseumScope? chosen;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await showMuseumLargeSheet(
              context,
              MuseumPlan(
                tid: _tid,
                detail: _detail(),
                estimate: const MuseumEstimate(pages: 186, images: 1860),
                authorEstimate: const MuseumEstimate(pages: 20, images: 410),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('这一帖很大'), findsOneWidget);
    expect(find.text('186'), findsOneWidget);
    expect(find.text('约 1860'), findsOneWidget);
    expect(find.textContaining('只存楼主的楼：约 410 张图、451 MB'), findsOneWidget);
    // 三栏等分,数字离格子边至少 8。
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final well = tester.getRect(
      find
          .ancestor(of: find.text('186'), matching: find.byType(DecoratedBox))
          .first,
    );
    final last = tester.getRect(find.textContaining('GB'));
    expect(last.right, lessThanOrEqualTo(well.right - 8 + .01));
    expect(
      tester.getCenter(find.text('约 1860')).dx,
      moreOrLessEquals(well.center.dx, epsilon: .5),
    );
    await tester.tap(find.text('只存楼主的楼').last);
    await tester.pumpAndSettle();
    expect(chosen, MuseumScope.author);
  });
}
