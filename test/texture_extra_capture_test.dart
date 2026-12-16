/// flutter test --no-pub --dart-define=CHH_TEXTURE_CAPTURE=true test/texture_extra_capture_test.dart
library;

import 'dart:io';

import 'package:chh_app/data/follow_index.dart';
import 'package:chh_app/data/history_index.dart';
import 'package:chh_app/data/image_disk_cache.dart';
import 'package:chh_app/data/user_block_index.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/di.dart' show chhClient;
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/models/article_discussion.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/about_page.dart';
import 'package:chh_app/pages/article_discussion_page.dart';
import 'package:chh_app/pages/articles_view.dart';
import 'package:chh_app/pages/credit_log_page.dart';
import 'package:chh_app/pages/favorites_page.dart';
import 'package:chh_app/pages/follow_block_page.dart';
import 'package:chh_app/pages/follow_feed_page.dart';
import 'package:chh_app/pages/history_page.dart';
import 'package:chh_app/pages/log_page.dart';
import 'package:chh_app/pages/login_page.dart';
import 'package:chh_app/pages/medals_page.dart';
import 'package:chh_app/pages/my_threads_page.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/pages/source_page_drawer.dart';
import 'package:chh_app/pages/support_page.dart';
import 'package:chh_app/pages/user_drawer.dart';
import 'package:chh_app/pages/web_post_page.dart';
import 'package:chh_app/widgets/browse_controls.dart';
import 'package:chh_app/widgets/cached_net_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/space_fixtures.dart';
import 'support/texture_capture.dart';

const _key = ValueKey('texture-extra');
const _base = 'https://fixture.invalid/';
const _title = '书房桌搭与理线';
const _page = PageInfo(current: 1, hasNext: false);

class _Space extends FixtureSpace {
  @override
  Future<UserProfile> profile(String uid, {bool refresh = false}) async =>
      UserProfile(
        uid: uid,
        name: '阿岚',
        avatarUrl: '${_base}av-alan.jpg',
        group: '大天使',
        groupId: 39,
        onlineHours: 320,
        credits: 760,
        evil: 1123,
        threads: 16,
        replies: 207,
        friends: 12,
        registeredAt: '2025-02-03',
        lastVisitAt: '2026-12-15',
        lastPostAt: '2026-12-09',
      );
}

class _Images extends ImageDiskCache {
  _Images() : super(null);
  final local = <String, Uint8List>{};
  @override
  Future<Uint8List> read(String url) async =>
      local[url] ?? (throw StateError('Unmapped image $url'));
}

// No native browser, controller, cookies or form interaction.
class _WebView extends PlatformInAppWebViewWidget {
  _WebView(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const Center(child: Text('离线样例，未加载网页'));
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      throw StateError('Offline');
  @override
  void dispose() {}
}

class _Platform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _WebView(params);
}

void main() {
  testWidgets(
    'texture extra pages offline',
    (tester) async {
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = const Size(540, 1188);
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
        top: 60,
        bottom: 33,
      );
      tester.platformDispatcher.textScaleFactorTestValue = .9;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final oldWeb = InAppWebViewPlatform.instance;
      final oldFetchers = chhClient.fetchers.toList();
      final oldImages = imageDiskCache;
      final images = _Images();
      final shadows = debugDisableShadows;
      InAppWebViewPlatform.instance = _Platform();
      chhClient.fetchers.clear();
      imageDiskCache = images;
      debugDisableShadows = false;
      try {
        await loadTextureFonts(tester);
        await tester.runAsync(() async {
          // The support badge uses dart:ui paragraphs outside the theme.
          for (final family in ['monospace', 'sans-serif']) {
            await (FontLoader(family)..addFont(
                  File(
                    'design-prototypes/texture-2026-12-16/fonts/OPPOSansSC-400.ttf',
                  ).readAsBytes().then(ByteData.sublistView),
                ))
                .load();
          }
          for (final name in [
            'av-alan.jpg',
            'av-mumu.jpg',
            'av-laozhou.jpg',
            'cover-gpu.png',
            'cover-desk.jpg',
          ]) {
            images.local['$_base$name'] = await File(
              'design-prototypes/texture-2026-12-16/img/$name',
            ).readAsBytes();
          }
        });
        final base = buildAppTheme(Brightness.light, AppearanceStyle.misty);
        final theme = base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'TextureOPPO'),
          primaryTextTheme: base.primaryTextTheme.apply(
            fontFamily: 'TextureOPPO',
          ),
        );
        Future<void> capture(String name, [Widget? page]) async {
          if (page != null) {
            await tester.pumpWidget(
              RepaintBoundary(
                key: _key,
                child: MaterialApp(
                  key: ValueKey(name),
                  debugShowCheckedModeBanner: false,
                  theme: theme,
                  home: page,
                ),
              ),
            );
          }
          // Time-box settling: support keeps ticking and login polls at 800 ms.
          for (int i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 12)),
            );
            await tester.pump(const Duration(milliseconds: 90));
          }
          expect(tester.takeException(), isNull, reason: name);
          expect(downloadCount, 0);
          await saveTexture(tester, _key, 'extra-$name');
          debugPrint('saved extra-$name');
        }

        final repo = _Space();
        final history = HistoryIndex(null);
        final follows = FollowIndex.forTesting(null);
        final blocks = UserBlockIndex.forTesting(null);
        addTearDown(history.dispose);
        addTearDown(follows.dispose);
        addTearDown(blocks.dispose);
        final now = DateTime.now();
        history.record(
          type: HistoryType.article,
          id: 940002,
          title: '安静的小型工作站',
          author: '木木',
          column: '电脑硬件',
          at: now.subtract(const Duration(days: 1)),
        );
        history.record(
          type: HistoryType.thread,
          id: 940001,
          title: _title,
          author: '阿岚',
          forumName: '桌面与外设',
          at: now,
        );
        await follows.follow(
          uid: '901002',
          name: '阿岚',
          avatar: '${_base}av-alan.jpg',
          at: now.subtract(const Duration(days: 1)),
        );
        await follows.follow(
          uid: '901003',
          name: '木木',
          avatar: '${_base}av-mumu.jpg',
        );
        await follows.sightThreads([
          ThreadSummary(
            tid: 940001,
            title: _title,
            author: '阿岚',
            authorUid: '901002',
            createdAt: now,
            forumFid: 150,
            forumName: '桌面与外设',
            replies: 8,
            views: 120,
          ),
        ]);
        await blocks.block(
          uid: '901004',
          name: '老周',
          avatarUrl: '${_base}av-laozhou.jpg',
        );
        await capture('favorites', FavoritesPage(repository: repo));
        await capture('history', HistoryPage(index: history));
        await capture('my-threads', MyThreadsPage(repository: repo));
        await capture(
          'following',
          FollowBlockPage(follows: follows, blocks: blocks),
        );
        await tester.tap(find.text('黑名单').hitTestable().first);
        await capture('blocked');
        await capture('follow-feed', FollowFeedPage(index: follows));
        await capture('medals', MedalsPage(repository: repo));
        await capture('credits', CreditLogPage(repository: repo));
        await capture(
          'user-drawer',
          UserDrawer(uid: '901002', repository: repo, blockIndex: blocks),
        );
        await capture(
          'articles',
          BrowseScaffold(
            title: '发现文章',
            body: ArticlesView(
              loadCategories: () async => const [PortalCategory.all],
              loadArticles: (_, _, _) async => const Paged(
                page: _page,
                items: [
                  PortalArticle(
                    aid: 940001,
                    title: _title,
                    categoryName: '外设',
                    coverUrl: '${_base}cover-desk.jpg',
                    timeRaw: '2026-12-07',
                  ),
                  PortalArticle(
                    aid: 940002,
                    title: '显卡散热测试',
                    categoryName: '显卡',
                    coverUrl: '${_base}cover-gpu.png',
                    timeRaw: '2026-12-06',
                  ),
                ],
              ),
            ),
          ),
        );
        await capture(
          'article-discussion',
          ArticleDiscussionPage(
            aid: 940001,
            title: _title,
            loadPage: (_, _) async => const ArticleDiscussion(
              aid: 940001,
              title: _title,
              page: _page,
              items: [
                ArticleComment(
                  cid: 1,
                  author: '阿岚',
                  avatarUrl: '${_base}av-alan.jpg',
                  text: '理线槽装在桌面下面吗？',
                  timeRaw: '2026-12-07 12:05',
                ),
                ArticleComment(
                  cid: 2,
                  author: '木木',
                  avatarUrl: '${_base}av-mumu.jpg',
                  text: '桌子很整洁。',
                  timeRaw: '2026-12-07 12:12',
                ),
              ],
            ),
            submitReply: (_, _) => throw StateError('Offline'),
          ),
        );
        await capture(
          'editor',
          NewThreadPage(
            fid: 150,
            forumName: '桌面与外设',
            currentUid: () => null,
            loadForm: () async =>
                const PostForm(action: _base, formhash: 'offline'),
            onSubmit: (_, _, _) => throw StateError('Offline'),
            formattingTutorial: FormattingTutorial(directory: () async => null),
          ),
        );
        await capture('about', const AboutPage());
        await capture('support', const SupportPage());
        await capture('log', const LogPage());
        await capture('login', const LoginPage());
        await capture('source-drawer', SourcePageDrawer(url: Uri.parse(_base)));
        await capture(
          'web-post',
          WebPostPage(submission: WebSubmission(Uri.parse(_base), const {})),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        imageDiskCache = oldImages;
        if (oldWeb != null) InAppWebViewPlatform.instance = oldWeb;
        chhClient.fetchers
          ..clear()
          ..addAll(oldFetchers);
        debugDisableShadows = shadows;
      }
    },
    skip: !const bool.fromEnvironment('CHH_TEXTURE_CAPTURE'),
  );
}
