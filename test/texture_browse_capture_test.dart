/// flutter test --no-pub --dart-define=CHH_TEXTURE_CAPTURE=true test/texture_browse_capture_test.dart
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/data/image_disk_cache.dart';
import 'package:chh_app/data/portal_repository.dart';
import 'package:chh_app/data/thread_read_index.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/pages/feed_page.dart';
import 'package:chh_app/pages/forum_index_view.dart';
import 'package:chh_app/pages/forum_threads_page.dart';
import 'package:chh_app/widgets/app_shell.dart';
import 'package:chh_app/widgets/cached_net_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/texture_capture.dart';

const _base = 'https://fixture.invalid/';
const _boundary = ValueKey('browse-capture');
const _page = PageInfo(current: 1, hasNext: false);

class _Images extends ImageDiskCache {
  _Images() : super(null);
  final data = <String, Uint8List>{};
  @override
  Future<Uint8List> read(String url) async => data[url]!;
}

class _Portal extends PortalRepository {
  _Portal() : super(ChhClient(fetchers: []));
  @override
  Future<PortalHighlights> highlights({
    bool refresh = false,
  }) async => const PortalHighlights(
    reviews: [
      PortalArticle(
        aid: 940001,
        title: 'Gigabyte Aorus GeForce RTX 5060 ARI 8G',
        categoryName: '显卡',
        coverUrl: '${_base}cover-gpu.png',
        summary: '在当下年轻人的消费市场中，二次元文化可以说是占据了很大一部分。特别是如今海景房机箱的遍地开花，PC主机早已不再被藏在桌下',
      ),
      PortalArticle(
        aid: 940002,
        title: '静音机箱横评：五款 ITX 机箱噪音实测',
        categoryName: '评测',
        timeRaw: '12月12日',
        coverUrl: '${_base}photo-desk.jpg',
      ),
      PortalArticle(
        aid: 940003,
        title: 'RTX 5060 三款非公版对比：散热与功耗',
        categoryName: '评测',
        timeRaw: '12月9日',
        coverUrl: '${_base}cover-gpu.png',
      ),
    ],
    banners: [
      PortalArticle(
        aid: 940004,
        title: '书房桌搭：十个让桌面安静下来的小细节',
        coverUrl: '${_base}cover-desk.jpg',
      ),
      PortalArticle(
        aid: 940005,
        title: '一台安静的小型工作站，从选件到理线',
        coverUrl: '${_base}photo-532.jpg',
      ),
      PortalArticle(
        aid: 940006,
        title: '旧笔记本改家用服务器，一年下来的体会',
        coverUrl: '${_base}photo-668.jpg',
      ),
    ],
    news: [
      NewsItem(
        tid: 950001,
        timeRaw: '09:40',
        title: '27 英寸 4K 显示器新品发布，首发价 1999 元',
      ),
      NewsItem(tid: 950002, timeRaw: '09:12', title: 'DDR5 内存价格本周小幅回落'),
      NewsItem(tid: 950003, timeRaw: '08:30', title: '新一代掌机公布续航数据：最长 8 小时'),
      NewsItem(tid: 950004, timeRaw: '昨天', title: 'Chhers 1.0.24 更新：接着读与帖内搜索'),
    ],
  );
}

const _threads = [
  ('小林', '0 分钟前', '想囤一块 D5 主板，等内存降价再装机', 40),
  ('北窗', '3 分钟前', '周末把书房的工作台重新理了一遍', 111),
  ('木木', '8 分钟前', '3000K 和 4000K 的台灯，晚上用哪个更舒服', 64),
  ('老周', '12 分钟前', '二手显卡怎么验矿卡？说说我的几个土办法', 27),
  ('青柠', '20 分钟前', '理线槽买宽的还是窄的', 9),
  ('南山', '30 分钟前', '新买的键盘轴体有点涩，要不要润', 33),
  ('阿岚', '1 小时前', '显示器挂灯真的有用吗', 58),
];
const _pins = [
  '论坛已支持帖内插入「B站」视频',
  '版规：交易与求助请发到对应版块',
  '论坛升级完成，bug 反馈贴',
  '新人报到与头像问题集中回复',
  '禁止发布违法违规内容',
  '客户端反馈请注明版本号',
];
ThreadSummary _thread(int i, {bool feed = false}) {
  final (name, time, title, count) = _threads[i];
  return ThreadSummary(
    tid: 960001 + i,
    title: feed && i == 2 ? '换了 35mm 定焦以后，出门只带一个镜头' : title,
    author: name,
    replies: count,
    views: 0,
    lastPostTimeRaw: time,
    hasImages: [1, 3, 5].contains(i) || feed && i == 2,
    forumName: feed ? ['电脑讨论', '桌面与外设', '摄影'][i] : null,
  );
}

class _Forums extends ForumRepository {
  _Forums() : super(ChhClient(fetchers: []));
  @override
  Future<ThreadListPage> guide({
    String view = 'new',
    String? type,
    int page = 1,
    bool refresh = false,
  }) async => ThreadListPage(
    threads: [for (int i = 0; i < 3; i++) _thread(i, feed: true)],
    page: _page,
  );
  @override
  Future<List<ThreadType>> threadTypes(int fid, {bool refresh = false}) async =>
      const [ThreadType(typeid: 1, name: '样例')];
  @override
  Future<ThreadListPage> threadList(
    int fid, {
    int page = 1,
    int? typeid,
    String? filter,
    String? orderby,
    bool refresh = false,
  }) async => ThreadListPage(
    page: _page,
    threads: [
      for (final (i, title) in _pins.indexed)
        ThreadSummary(
          tid: 970001 + i,
          title: title,
          author: '样例',
          replies: 0,
          views: 0,
          sticky: true,
          siteSticky: i < 2,
        ),
      for (var i = 0; i < _threads.length; i++) _thread(i),
    ],
  );
}

const _categories = [
  ForumCategory(
    name: '互动区-勋章和活动的会场',
    forums: [
      Forum(
        fid: 9811,
        name: '勋章申请区',
        threadCount: 2,
        lastPostTimeRaw: '11月16日',
      ),
      Forum(
        fid: 9812,
        name: 'iGame Mini 桌搭“小钢炮”装机赛',
        threadCount: 20,
        lastPostTimeRaw: '昨天 23:32',
      ),
      Forum(
        fid: 9813,
        name: '大恶魔的Blog',
        threadCount: 88,
        lastPostTimeRaw: '11月30日',
      ),
    ],
  ),
  ForumCategory(
    name: '分享区-产品开箱与用户体验的分享',
    forums: [
      Forum(
        fid: 9814,
        name: '电脑讨论',
        threadCount: 32000,
        lastPostTimeRaw: '0 分钟前',
      ),
      Forum(
        fid: 9815,
        name: '桌面与外设',
        threadCount: 8641,
        lastPostTimeRaw: '3 分钟前',
      ),
      Forum(fid: 9816, name: '摄影', threadCount: 5120, lastPostTimeRaw: '8 分钟前'),
      Forum(
        fid: 9817,
        name: '手机与平板',
        threadCount: 11000,
        lastPostTimeRaw: '12 分钟前',
      ),
    ],
  ),
  ForumCategory(
    name: '讨论区',
    forums: [
      Forum(
        fid: 9818,
        name: '交易区',
        threadCount: 2143,
        lastPostTimeRaw: '5 分钟前',
      ),
      Forum(
        fid: 9819,
        name: '自由水世界2024',
        threadCount: 100000,
        lastPostTimeRaw: '2 分钟前',
      ),
      Forum(fid: 9820, name: '示例讨论甲'),
      Forum(fid: 9821, name: '示例讨论乙'),
      Forum(fid: 9822, name: '示例讨论丙'),
      Forum(fid: 9823, name: '示例讨论丁'),
    ],
  ),
];

void main() {
  final images = _Images();
  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      final prefix = '${style.name}-${brightness.name}';
      testWidgets(
        'offline browse $prefix',
        (tester) async {
          tester.view.devicePixelRatio = 1.5;
          tester.view.physicalSize = const Size(540, 1188);
          tester.view.padding = const FakeViewPadding(top: 60, bottom: 33);
          tester.view.viewPadding = tester.view.padding;
          tester.platformDispatcher.textScaleFactorTestValue = .9;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final previous = imageDiskCache;
          final shadows = debugDisableShadows;
          imageDiskCache = images;
          debugDisableShadows = false;
          chhSession.loggedIn = true;
          favoriteIndex.setUid(990001);
          favoriteIndex.merge([
            for (final f in _categories.last.forums.take(2))
              FavoriteItem(
                type: FavoriteType.forum,
                targetId: f.fid,
                favid: '${f.fid}',
                title: f.name,
                url: '',
              ),
          ]);
          threadReadIndex.markRead(960002, 99);
          addTearDown(() {
            imageDiskCache = previous;
            chhSession.loggedIn = false;
            favoriteIndex.setUid(null);
          });
          try {
            await loadTextureFonts(tester);
            if (images.data.isEmpty) {
              await tester.runAsync(() async {
                await for (final f in Directory(
                  'design-prototypes/texture-2026-12-16/img',
                ).list()) {
                  if (f is File) {
                    images.data['$_base${f.uri.pathSegments.last}'] = await f
                        .readAsBytes();
                  }
                }
              });
            }
            final base = buildAppTheme(brightness, style);
            final theme = base.copyWith(
              textTheme: base.textTheme.apply(fontFamily: 'TextureOPPO'),
              primaryTextTheme: base.primaryTextTheme.apply(
                fontFamily: 'TextureOPPO',
              ),
            );
            Future<void> settle() async {
              for (var i = 0; i < 5; i++) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 20)),
                );
                await tester.pump(const Duration(milliseconds: 100));
              }
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            }

            Future<void> mount(Widget page, [AppDestination? tab]) async {
              await tester.pumpWidget(
                RepaintBoundary(
                  key: _boundary,
                  child: MaterialApp(
                    debugShowCheckedModeBanner: false,
                    theme: theme,
                    home: tab == null
                        ? page
                        : Scaffold(
                            body: page,
                            bottomNavigationBar: AppBottomNavigation(
                              current: tab,
                              onNavigate: (_) {},
                            ),
                          ),
                  ),
                ),
              );
              await settle();
            }

            Future<void> capture(String name) async {
              expect(downloadCount, 0);
              await saveTexture(tester, _boundary, '$prefix-$name');
            }

            Future<void> jump(double offset) async {
              final state = tester.state<ScrollableState>(
                find.byType(Scrollable).first,
              );
              state.position.jumpTo(
                offset.clamp(0, state.position.maxScrollExtent),
              );
              await settle();
            }

            final forums = _Forums();
            await mount(
              FeedPage(portalRepository: _Portal(), forumRepository: forums),
              AppDestination.feed,
            );
            await capture('feed-1');
            await jump(574);
            await capture('feed-2');
            await jump(double.infinity);
            await capture('feed-3');
            await mount(
              ForumIndexView(loadForums: (_) async => _categories),
              AppDestination.forums,
            );
            await capture('forums-1');
            await jump(228);
            await capture('forums-2');
            await mount(
              ForumThreadsPage(
                fid: 9819,
                title: '自由水世界2024',
                repository: forums,
              ),
            );
            if (find.text('收起').evaluate().isNotEmpty) {
              await tester.tap(find.text('置顶'));
              await settle();
            }
            await tester.tap(find.text('最新回复'));
            await settle();
            await capture('sort');
            await tester.tapAt(const Offset(100, 100));
            await settle();
            await tester.tap(find.text('置顶'));
            await settle();
            await capture('forum-1');
            await tester.drag(
              find.byType(ListView).last,
              const Offset(0, -484),
            );
            await settle();
            await tester.drag(find.byType(ListView).last, const Offset(0, 30));
            await settle();
            await capture('forum-2');
            await tester.pumpWidget(const SizedBox.shrink());
          } finally {
            debugDisableShadows = shadows;
          }
        },
        skip: !const bool.fromEnvironment('CHH_TEXTURE_CAPTURE'),
      );
    }
  }
}
