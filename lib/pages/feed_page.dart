/// 首页:上半编辑内容,下半社区讨论
///
/// 不再用「最新 / 热门 / 门户」三段并列 —— 它们不是同级概念:
/// 文章是编辑内容,帖子是社区内容,热门只是帖子流的一种排序。
/// 所以改成单屏下滑:幻灯片与精选占首屏吸引,帖子流占主体无限续页,
/// 热门降级为帖子流上的筛选。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import '../ui/balanced_title.dart';
import '../design/display_text.dart';
import '../design/surfaces.dart';
import '../core/display_time.dart';
import '../data/editorial_cover_cache.dart';
import '../data/featured_cover_prefetch.dart';
import '../data/portal_repository.dart';
import '../data/forum_repository.dart';
import '../widgets/shelf_scroll_physics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import '../ui/app_button.dart';
import '../ui/feedback.dart';
import '../design/typography.dart';
import '../ui/picker.dart';
import '../ui/segmented.dart';
import '../design/tokens.dart';
import '../design/home_tokens.dart';
import '../design/list_end_tokens.dart';
import '../design/shapes.dart';
import '../di.dart';
import '../models/models.dart';
import '../widgets/search_entry_route.dart';
import '../widgets/editorial_cover.dart';
import '../widgets/editorial_article_route.dart';
import '../widgets/lacquer_tab_scaffold.dart';
import '../widgets/sliver_paged_list.dart';
import '../widgets/expressive_controls.dart';
import '../ui/plain_rows.dart';
import '../ui/press.dart';
import '../ui/chrome_button.dart';
import '../widgets/net_image.dart';
import '../ui/cards.dart';
import '../ui/section_header.dart';
import 'article_page.dart';
import 'articles_view.dart';
import 'forum_threads_page.dart';
import 'search_page.dart';
import 'thread_detail_page.dart';

/// 快讯所在版块,实测区块标题链到 forum-317
const int _newsForumFid = 317;

class FeedPage extends StatefulWidget {
  final PortalRepository? portalRepository;
  final ForumRepository? forumRepository;
  final EditorialCoverCache? coverCache;
  const FeedPage({
    super.key,
    this.portalRepository,
    this.forumRepository,
    this.coverCache,
  });

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  /// 帖子流排序:最新 / 热门
  String _view = 'new';

  PortalRepository get _portal => widget.portalRepository ?? portalRepo;
  ForumRepository get _forum => widget.forumRepository ?? forumRepo;
  EditorialCoverCache get _covers => widget.coverCache ?? editorialCoverCache;
  late final _prefetch = FeaturedCoverPrefetch(
    repository: _portal,
    cache: _covers,
    imageSize: _imageSize,
  );
  late Future<PortalHighlights> _highlights = _loadHighlights();
  PortalHighlights? _lastHighlights;
  final _arrivingArticles = <int>{};
  final _arrivingNews = <int>{};
  Future<void>? _readerReturn;

  final _listKey = GlobalKey<SliverPagedListState<ThreadSummary>>();

  final _scroll = ScrollController();
  final _discussionAnchor = GlobalKey();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _pushReader(PageRoute<void> route) {
    Navigator.of(context).push(route);
    // Route.popped completes before the exit animation. Keep the painted feed
    // during that transition and give the restored route a frame of its own.
    final resume = route.completed.then((_) async {
      if (!mounted) return;
      final binding = WidgetsBinding.instance;
      binding.ensureVisualUpdate();
      await binding.endOfFrame;
    });
    _readerReturn = resume;
    unawaited(
      resume.then((_) {
        if (identical(_readerReturn, resume)) _readerReturn = null;
      }),
    );
  }

  Future<bool> _waitForReader() async {
    while (mounted) {
      final pending = _readerReturn;
      if (pending == null) return true;
      await pending;
    }
    return false;
  }

  Future<T> _publishWhenVisible<T>(Future<T> result) async {
    try {
      return await result;
    } finally {
      await _waitForReader();
    }
  }

  Future<PortalHighlights> _loadHighlights({bool refresh = false}) =>
      _publishWhenVisible(_portal.highlights(refresh: refresh));

  Future<Size?> _imageSize(String url) async {
    if (!mounted) return null;
    final stream = boundedNetworkImage(
      url,
      boundedImageDecodeWidth(
        MediaQuery.sizeOf(context).width,
        MediaQuery.devicePixelRatioOf(context),
      ),
    ).resolve(createLocalImageConfiguration(context));
    final result = Completer<Size?>();
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!result.isCompleted) {
          result.complete(
            Size(info.image.width.toDouble(), info.image.height.toDouble()),
          );
        }
        info.dispose();
      },
      onError: (Object _, StackTrace? stack) {
        if (!result.isCompleted) result.complete(null);
      },
    );
    stream.addListener(listener);
    try {
      return await result.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () => null,
      );
    } finally {
      stream.removeListener(listener);
    }
  }

  Future<void> _refresh() async {
    final highlights = _loadHighlights(refresh: true);
    setState(() {
      _highlights = highlights;
    });
    await Future.wait([
      highlights,
      if (_listKey.currentState != null) _listKey.currentState!.refresh(),
    ]);
  }

  String _today() {
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return '${now.month}月${now.day}日 星期${weekdays[now.weekday - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final misty = AppTokens.of(context).style == AppearanceStyle.misty;
    final searchButton = Hero(
      tag: 'search-entry-feed',
      child: ChromeButton(
        tooltip: '搜索',
        icon: AppIcons.search,
        visualSize: TabChromeTokens.actionSize,
        onLac: !misty,
        onPressed: () => Navigator.of(context).push(
          SearchEntryRoute(
            builder: (_) => const SearchPage(
              entryHeroTag: 'search-entry-feed',
              autofocus: true,
            ),
          ),
        ),
      ),
    );
    return LacquerTabScaffold(
      title: '精选',
      eyebrow: _today(),
      actions: [searchButton],
      controller: _scroll,
      onRefresh: _refresh,
      seamOverlap:
          6 +
          (MediaQuery.sizeOf(context).width - 36) /
              HomeFeatureTokens.imageRatio /
              2,
      discussionAnchor: _discussionAnchor,
      compactAccessory: _sortControl(onLac: !misty),
      slivers: [
        SliverToBoxAdapter(child: _highlightsSection()),
        SliverToBoxAdapter(child: _discussionHeader()),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            HomeTokens.inset,
            0,
            HomeTokens.inset,
            ListEndTokens.navigationGap + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverPagedList<ThreadSummary>(
            key: _listKey,
            sliverBuilder: (rows) => DecoratedSliver(
              key: const ValueKey('feed-discussion-card'),
              decoration: AppFaces.longSheet(AppTokens.of(context)),
              sliver: SliverPadding(
                padding: const EdgeInsets.all(HomeTokens.cardPadding),
                sliver: rows,
              ),
            ),
            controller: _scroll,
            itemKey: (thread) => thread.tid,
            loader: (page, {bool refresh = false}) async {
              final view = _view;
              if (!await _waitForReader()) {
                return Paged(
                  items: const [],
                  page: PageInfo(current: page, hasNext: false),
                );
              }
              final r = await _publishWhenVisible(
                _forum.guide(view: view, page: page, refresh: refresh),
              );
              return Paged(items: r.threads, page: r.page);
            },
            itemBuilder: (context, item) => ReadStateBuilder(
              tid: item.tid,
              replies: item.replies,
              builder: (context, state) => PlainRowScope(
                inset: HomeTokens.rowInset,
                child: ThreadRow(
                  thread: item,
                  readState: state,
                  onTap: () => _pushReader(
                    MaterialPageRoute<void>(
                      builder: (_) => ThreadDetailPage(
                        tid: item.tid,
                        seenReplies: item.replies,
                        observedReplies: item.observedReplies,
                        title: item.title,
                        fid: item.forumFid,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _highlightsSection() {
    return FutureBuilder<PortalHighlights>(
      future: _highlights,
      builder: (context, snap) {
        final t = AppTokens.of(context);
        final h = snap.data ?? _lastHighlights;
        if (h != null && !identical(h, _lastHighlights)) {
          final previous = _lastHighlights;
          final previousArticles = {
            ...?previous?.reviews.map((a) => a.aid),
            ...?previous?.banners.map((a) => a.aid),
          };
          final previousNews = previous?.news.map((n) => n.tid).toSet();
          _arrivingArticles
            ..clear()
            ..addAll(
              [
                ...h.reviews,
                ...h.banners,
              ].map((a) => a.aid).where((id) => !previousArticles.contains(id)),
            );
          _arrivingNews
            ..clear()
            ..addAll(
              h.news
                  .map((n) => n.tid)
                  .where((id) => !(previousNews?.contains(id) ?? false)),
            );
          _lastHighlights = h;
        }
        if (h == null && snap.connectionState != ConnectionState.done) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: HomeTokens.inset),
            child: LoadingPlaceholder(
              child: Container(
                key: const ValueKey('feed-highlights-skeleton'),
                height: HomeFeatureTokens.estimatedHeight(
                  MediaQuery.sizeOf(context).width - HomeTokens.inset * 2,
                  MediaQuery.textScalerOf(context),
                ),
                decoration: ShapeDecoration(
                  color: t.fill,
                  shape: appShape(HomeTokens.cardRadius),
                ),
              ),
            ),
          );
        }
        if (h == null || h.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(AppSpace.screen),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '精选暂时没有加载出来',
                    style: TextStyle(
                      fontSize: AppType.sizeFootnote,
                      color: t.text2,
                    ),
                  ),
                ),
                AppButton(
                  label: '重试',
                  variant: AppButtonVariant.plain,
                  onPressed: () => setState(() {
                    _highlights = _loadHighlights(refresh: true);
                  }),
                ),
              ],
            ),
          );
        }
        final readableReviews = h.reviews
            .where(
              (a) => !RegExp(
                r'youtu\.?be|bilibili|视频地址',
                caseSensitive: false,
              ).hasMatch(a.summary ?? ''),
            )
            .toList();
        final feature =
            readableReviews.firstOrNull ??
            h.reviews.firstOrNull ??
            h.banners.firstOrNull;
        final shelf = h.banners.where((a) => a.aid != feature?.aid).toList();
        final moreReviews = h.reviews
            .where((a) => a.aid != feature?.aid)
            .toList();
        if (feature != null) {
          // The portal banner is 585 wide. The article's first photo fills the
          // feature frame sharply; one attempt per article, after the reader
          // has returned and only while the feed is on screen.
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (await _waitForReader()) {
              await _prefetch.fetch(
                feature.aid,
                waitUntilVisible: _waitForReader,
              );
            }
          });
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (feature != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  HomeTokens.inset,
                  0,
                  HomeTokens.inset,
                  0,
                ),
                child: _articleArrival(
                  feature,
                  ListenableBuilder(
                    listenable: _covers,
                    builder: (context, _) {
                      final photo = _covers.lookup(feature.aid);
                      return RepaintBoundary(
                        child: PressScale(
                          scale: .98,
                          onTap: () => _openArticle(
                            feature,
                            heroTag: 'feed-feature-${feature.aid}',
                            eyebrow: '本期精选',
                            coverFit: BoxFit.contain,
                            coverUrl: photo,
                          ),
                          child: EditorialCover(
                            article: feature,
                            heroTag: 'feed-feature-${feature.aid}',
                            eyebrow: '本期精选',
                            fit: BoxFit.contain,
                            imageUrl: photo,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            if (shelf.isNotEmpty) _editorialShelf(shelf),
            if (h.news.isNotEmpty) _newsSection(h.news),
            if (moreReviews.isNotEmpty) _reviewSection(moreReviews),
            if (snap.hasError)
              AppButton(
                label: '未能刷新，轻点重试',
                variant: AppButtonVariant.plain,
                onPressed: () => setState(() {
                  _highlights = _loadHighlights(refresh: true);
                }),
              ),
          ],
        );
      },
    );
  }

  Widget _articleArrival(PortalArticle article, Widget child) =>
      ExpressivePageReveal(
        key: ValueKey(article.aid),
        active: true,
        animateOnMount: _arrivingArticles.remove(article.aid),
        child: child,
      );

  Widget _editorialShelf(List<PortalArticle> articles) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        title: '社区精选',
        actionLabel: '全部',
        onAction: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const ArticlesPage())),
      ),
      // 横滑卡:图上字下,只有图片部分参与展开成文章的 Hero
      SizedBox(
        height: ShelfCard.heightFor(MediaQuery.textScalerOf(context)),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: ShelfScrollPhysics(
            reducedMotion: MediaQuery.disableAnimationsOf(context),
            itemExtent: ShelfCard.width + HomeTokens.shelfGap,
          ),
          clipBehavior: Clip.none,
          padding: const EdgeInsets.symmetric(horizontal: HomeTokens.inset),
          itemCount: articles.length,
          findItemIndexCallback: (key) {
            if (key is! ValueKey<int>) return null;
            final index = articles.indexWhere((a) => a.aid == key.value);
            return index < 0 ? null : index;
          },
          separatorBuilder: (_, _) =>
              const SizedBox(width: HomeTokens.shelfGap),
          itemBuilder: (context, i) {
            final a = articles[i];
            final tag = 'feed-shelf-${a.aid}';
            return Align(
              key: ValueKey(a.aid),
              alignment: Alignment.topCenter,
              child: _articleArrival(
                a,
                ShelfCard(
                  title: a.title,
                  onTap: () => _openArticle(a, directDetail: true),
                  image: EditorialCover(
                    article: a,
                    heroTag: tag,
                    showText: false,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );

  Widget _newsSection(List<NewsItem> news) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        title: '快讯',
        actionLabel: '全部',
        onAction: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                const ForumThreadsPage(fid: _newsForumFid, title: '快讯'),
          ),
        ),
      ),
      _card([
        for (final n in news.take(4))
          ExpressivePageReveal(
            key: ValueKey(n.tid),
            active: true,
            animateOnMount: _arrivingNews.remove(n.tid),
            child: _CardRow(
              onTap: () => _pushReader(
                MaterialPageRoute<void>(
                  builder: (_) => ThreadDetailPage(tid: n.tid, title: n.title),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (news
                      .take(4)
                      .any((item) => item.timeRaw?.isNotEmpty == true)) ...[
                    SizedBox(
                      width: HomeTokens.newsTimeWidth,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          formatDisplayTime(
                            raw: n.timeRaw,
                            style: DisplayTimeStyle.list,
                          ),
                          style: AppType.footnote.copyWith(
                            color: AppTokens.of(context).text3,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      normalizeDisplayText(n.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.subhead.copyWith(
                        color: AppTokens.of(context).text,
                        height: 1.6,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ]),
    ],
  );

  Widget _reviewSection(List<PortalArticle> reviews) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        title: '更多评测',
        actionLabel: '全部',
        onAction: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const ArticlesPage(initialCategoryName: '评测'),
          ),
        ),
      ),
      _card([
        for (final a in reviews.take(3))
          _articleArrival(
            a,
            _CardRow(
              onTap: () => _openArticle(a),
              child: Row(
                children: [
                  if (a.coverUrl?.isNotEmpty ?? false) ...[
                    DecoratedBox(
                      decoration: AppFaces.ring(
                        AppTokens.of(context),
                        radius: 10,
                      ),
                      child: AppClip(
                        radius: 10,
                        child: NetImage(
                          url: a.coverUrl!,
                          width: 96,
                          height: 64,
                          dimInDark: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BalancedTitle(
                          a.title,
                          maxLines: 2,
                          style: AppType.subhead.copyWith(
                            color: AppTokens.of(context).text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (a.categoryName?.isNotEmpty == true ||
                            a.timeRaw?.isNotEmpty == true)
                          Text(
                            [
                              if (a.categoryName?.isNotEmpty == true)
                                a.categoryName!,
                              if (a.timeRaw?.isNotEmpty == true)
                                formatDisplayTime(
                                  raw: a.timeRaw,
                                  style: DisplayTimeStyle.list,
                                ),
                            ].join(' · '),
                            style: AppType.footnote.copyWith(
                              color: AppTokens.of(context).text3,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ]),
    ],
  );

  Widget _card(List<Widget> rows) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: HomeTokens.inset),
    child: DecoratedBox(
      decoration: AppFaces.sheet(AppTokens.of(context)),
      child: Padding(
        padding: const EdgeInsets.all(HomeTokens.cardPadding),
        child: Column(children: rows),
      ),
    ),
  );

  /// 讨论区标题行。热门不再占一级入口,只是这里的排序。
  Widget _discussionHeader() => SectionHeader(
    key: _discussionAnchor,
    title: '社区讨论',
    trailing: _sortControl(),
  );

  Widget _sortControl({bool onLac = false}) => AppSegmented<String>(
    compact: true,
    onLac: onLac,
    fallbackTitle: '排序',
    options: const [
      PickerOption(value: 'new', label: '最新'),
      PickerOption(value: 'hot', label: '热门'),
    ],
    value: _view,
    onChanged: _setSort,
  );

  void _setSort(String value) {
    if (_view == value) return;
    setState(() => _view = value);
    _listKey.currentState?.refresh();
  }

  void _openArticle(
    PortalArticle a, {
    String? heroTag,
    String? eyebrow,
    BoxFit coverFit = BoxFit.cover,
    bool directDetail = false,
    String? coverUrl,
  }) {
    HapticFeedback.selectionClick();
    Widget reader(BuildContext context) => ArticlePage(
      aid: a.aid,
      title: a.title,
      preview: directDetail ? null : a,
      heroTag: heroTag,
      eyebrow: eyebrow,
      coverFit: coverFit,
      coverUrl: coverUrl,
      loadPage: (page, refresh) =>
          _portal.openArticle(a.aid, page: page, refresh: refresh),
    );
    _pushReader(
      heroTag == null || directDetail
          ? MaterialPageRoute<void>(builder: reader)
          : EditorialArticleRoute(builder: reader),
    );
  }
}

class _CardRow extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;
  const _CardRow({required this.child, required this.onTap});
  @override
  Widget build(BuildContext context) => PressHighlight(
    onTap: onTap,
    borderRadius: BorderRadius.circular(HomeTokens.rowRadius),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: HomeTokens.rowInset,
          vertical: 8,
        ),
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    ),
  );
}
