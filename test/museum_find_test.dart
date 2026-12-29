import 'dart:convert';
import 'dart:io';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/museum/museum_downloader.dart';
import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_reader.dart';
import 'package:chh_app/museum/museum_search.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/pages/museum_gallery_page.dart';
import 'package:chh_app/pages/museum_page.dart';
import 'package:chh_app/pages/museum_search_page.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/widgets/image_grid.dart';
import 'package:chh_app/widgets/museum_marked_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';
import 'support/museum_fixture.dart';

Widget _app(Widget home) =>
    MaterialApp(theme: buildAppTheme(Brightness.light), home: home);

FakePost _post(int n, String text, {List<String> images = const []}) =>
    FakePost(n, n, uid: n == 1 ? opUid : '2002', text: text, images: images);

void main() {
  group('文字和搜索', () {
    late MuseumHarness h;
    setUp(() async {
      h = await MuseumHarness.open({
        1: [
          [_post(1, '水冷排装在顶部'), _post(2, '风冷就够了')],
          [_post(3, 'ＷＡＴＥＲ 水冷 泵声很小')],
        ],
        2: [
          [_post(1, '机械键盘推荐'), _post(2, '我也想问水冷')],
        ],
        3: [
          [_post(1, '出行装备')],
        ],
      });
      addTearDown(h.close);
      for (final tid in [1, 2, 3]) {
        await h.archive(tid);
      }
    });

    File textFile(int tid) => File(h.store.textPath(tid));
    Map<String, Object?> textOf(int tid) =>
        (jsonDecode(utf8.decode(gzip.decode(textFile(tid).readAsBytesSync())))
                as Map)
            .cast();

    Future<MuseumSearch> search(String query, {String? hallId}) async {
      final search = MuseumSearch(
        store: h.store,
        dispatch: parseForumInline,
        hallId: hallId,
      );
      await search.search(query);
      return search;
    }

    test('入藏时就抽好字:楼层、作者、正文', () {
      final posts = textOf(1)['posts'] as List;
      expect(posts, hasLength(3));
      expect(posts.first, {
        'pid': 1,
        'floor': 1,
        'author': (posts.first as Map)['author'],
        'text': '水冷排装在顶部',
      });
    });

    test('空格分开的词都要出现,全角按半角算;按命中数排', () async {
      final result = await search('水冷');
      expect([for (final r in result.results) r.tid], [1, 2]);
      expect(result.hitCount, 3);
      expect((result.total, result.scanned, result.running), (3, 3, false));
      expect([for (final r in (await search('water 水冷')).results) r.tid], [1]);
      expect((await search('水冷 键盘')).results, isEmpty);
      expect((await search('  ')).results, isEmpty);
    });

    test('标题命中排最前,没有命中的楼也算一件', () async {
      h.store[3]!.title = '水冷以外的事';
      final result = await search('水冷');
      expect([for (final r in result.results) r.tid], [3, 1, 2]);
      expect(result.results.first.hits, isEmpty);
    });

    test('没有文字文件的旧藏品搜到时补上;过期的重抽', () async {
      textFile(1).deleteSync();
      textFile(2).writeAsBytesSync(gzip.encode(utf8.encode('{"stamp":"x"}')));
      final result = await search('水冷');
      expect(result.hitCount, 3);
      expect(textFile(1).existsSync(), isTrue);
      expect(textOf(2)['stamp'], isNot('x'));
    });

    test('补存后文字跟着重写', () async {
      h.forum.threads[1] = [
        h.forum.threads[1]![0],
        [...h.forum.threads[1]![1], _post(4, '新来的水冷回复')],
      ];
      h.client.clearCache();
      await h.downloader.supplement(1);
      await h.downloader.idle;
      expect(textOf(1)['posts'], hasLength(4));
      expect((await search('新来的')).hitCount, 1);
    });

    test('只搜这个展厅;摘要从命中前面起', () async {
      final hall = h.store.createHall('空的');
      expect((await search('水冷', hallId: hall.id)).total, 0);
      h.store.moveTo(2, hall.id);
      expect((await search('水冷', hallId: hall.id)).results.single.tid, 2);
      final snippet = museumSnippet('${'前' * 40}水冷${'后' * 10}', ['水冷']);
      expect(snippet, startsWith('…${'前' * 14}水冷'));
    });
  });

  group('界面', () {
    late Directory dir;
    const tid = 930001;
    const posts = [
      Post(
        pid: 1,
        floor: 1,
        floorIsKnown: true,
        author: '北窗',
        timeRaw: '2026-12-06',
        content: [TextBlock('先把线藏起来,理线槽很好用。')],
      ),
      Post(
        pid: 2,
        floor: 2,
        floorIsKnown: true,
        author: '青柠',
        timeRaw: '2026-12-07',
        content: [TextBlock('理线这个思路好。')],
      ),
    ];

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('museum-find-');
      museumStore.resetForTesting(compute: inlineCompute);
      await museumStore.attach(dir);
      museumDispatch = parseForumInline;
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

    Future<void> add(
      WidgetTester tester, {
      int images = 0,
      List<FakePost>? floors,
    }) => tester.runAsync(() async {
      final entry = await museumStore.create(
        MuseumEntry(
          tid: tid,
          title: '周末理线记录',
          fid: 290,
          forumName: '桌面与外设',
          archivedAt: DateTime(2026, 12, 8),
          pages: 1,
          floors: 2,
          images: images,
          job: MuseumJobState.done,
        ),
        MuseumJob(),
      );
      await museumStore.writePage(
        entry,
        1,
        fakePage(
          tid: tid,
          page: 1,
          totalPages: 1,
          posts:
              floors ??
              [
                _post(1, '先把线藏起来,理线槽很好用。', images: [imageUrl('a.jpg')]),
                _post(2, '没有图的一楼'),
                _post(3, '理线这个思路好。', images: [imageUrl('b.jpg')]),
              ],
        ),
      );
    });

    /// 读文件和解析要走真实的异步。
    Future<void> settleIO(WidgetTester tester, Finder until) async {
      for (var i = 0; i < 600 && until.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('首页搜索框进搜索页,边输边出结果;展厅页也能进', (tester) async {
      await add(tester);
      await tester.pumpWidget(_app(const MuseumPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索馆藏：标题、正文、作者'));
      await tester.pumpAndSettle();
      expect(find.byType(MuseumSearchPage), findsOneWidget);
      await tester.enterText(find.byType(TextField), '理线');
      await settleIO(tester, find.text('1 件藏品 · 已搜完 1 件'));
      expect(find.text('找到 2 处'), findsOneWidget);
      expect(find.text('1 件藏品 · 已搜完 1 件'), findsOneWidget);
      expect(find.byKey(const ValueKey('museum-hit-$tid-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('museum-hit-$tid-3')), findsOneWidget);
      expect(find.textContaining('还有'), findsNothing);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      final hall = museumStore.halls.single;
      await tester.tap(find.byKey(ValueKey('museum-hall-${hall.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MuseumSearchPage>(find.byType(MuseumSearchPage)).hallId,
        hall.id,
      );
      await tester.runAsync(museumStore.flush);
    });

    testWidgets('从藏品返回搜索页,键盘不再弹出;作者名命中也标底色', (tester) async {
      await add(tester);
      await tester.pumpWidget(_app(const MuseumSearchPage()));
      await tester.enterText(find.byType(TextField), '示例作者甲');
      await tester.pump(const Duration(seconds: 1));
      final hit = find.byKey(const ValueKey('museum-hit-$tid-1'));
      await settleIO(tester, hit);
      expect(
        find.descendant(of: hit, matching: find.byType(MuseumMarks)),
        findsOneWidget,
      );
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(hit);
      await settleIO(tester, find.byType(ThreadDetailPage));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      // 藏品页在后台核对现状,等它写完。
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ThreadDetailPage), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.runAsync(museumStore.flush);
    });

    testWidgets('搜索结果点进来:抽屉带着词、选中那一楼', (tester) async {
      await add(tester);
      await tester.pumpWidget(
        _app(
          ThreadDetailPage(
            tid: tid,
            title: '周末理线记录',
            exhibit: true,
            initialSearch: '理线',
            initialSearchPid: 2,
            loadPage: (page, _, _) async {
              return ThreadDetail(
                tid: tid,
                title: '周末理线记录',
                posts: [posts[page - 1]],
                page: PageInfo(current: page, hasNext: page < 2),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已搜完全部 2 楼'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '理线',
      );
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.runAsync(museumStore.flush);
    });

    testWidgets('图集:有图才有按钮,按楼分组,看图器里能回到那一楼', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await add(tester);
      Widget thread() => ThreadDetailPage(
        tid: tid,
        title: '周末理线记录',
        exhibit: true,
        loadPage: (_, _, _) async => const ThreadDetail(
          tid: tid,
          title: '周末理线记录',
          posts: posts,
          page: PageInfo(current: 1, hasNext: false),
        ),
      );
      await tester.pumpWidget(_app(thread()));
      await tester.pumpAndSettle();
      expect(find.byTooltip('图集'), findsNothing);
      await tester.runAsync(() async {
        museumStore[tid]!.images = 2;
        museumStore.touch(tid);
        await museumStore.flush();
      });
      await tester.pumpWidget(_app(const SizedBox()));
      await tester.pumpWidget(_app(thread()));
      await settleIO(tester, find.byTooltip('图集'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('图集'));
      await settleIO(tester, find.text('周末理线记录 · 2 张'));
      expect(find.text('周末理线记录 · 2 张'), findsOneWidget);
      expect(find.textContaining('主楼'), findsWidgets);
      expect(find.textContaining('#3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('museum-tile-1')));
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(ImageViewerPage), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.text('回到这一楼'));
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ImageViewerPage), findsNothing);
      expect(find.byType(MuseumGalleryPage), findsNothing);
      expect(find.byType(ThreadDetailPage), findsOneWidget);
      await tester.runAsync(museumStore.flush);
    });

    testWidgets('图都在引用里:不给图集按钮', (tester) async {
      final url = imageUrl('quoted.jpg');
      await add(
        tester,
        images: 1,
        floors: [
          _post(
            1,
            '<div class="quote"><blockquote>引用的话'
            '<img src="$url" zoomfile="$url"></blockquote></div>回一句。',
          ),
        ],
      );
      final reader = MuseumReader(
        store: museumStore,
        tid: tid,
        dispatch: museumDispatch,
      );
      await tester.runAsync(() async {
        final page = await reader.loadPage(1, null, false);
        final quote = page.posts.single.content.whereType<QuoteBlock>().single;
        expect(quote.children.whereType<ImageBlock>(), hasLength(1));
        expect(await museumHasGalleryImages(reader), isFalse);
      });
      await tester.pumpWidget(
        _app(
          ThreadDetailPage(
            tid: tid,
            title: '周末理线记录',
            exhibit: true,
            loadPage: reader.loadPage,
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byTooltip('分享和导出'), findsOneWidget);
      expect(find.byTooltip('图集'), findsNothing);
      await tester.runAsync(museumStore.flush);
    });

    testWidgets('普通看图器没有「回到这一楼」', (tester) async {
      await tester.pumpWidget(_app(ImageViewerPage(urls: [imageUrl('a.jpg')])));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('回到这一楼'), findsNothing);
      expect(find.text('双击放大'), findsOneWidget);
    });
  });
}
