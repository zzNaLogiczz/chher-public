/// Portal comments and source-linked forum discussions remain distinct.
library;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'package:flutter/scheduler.dart';
import '../design/display_text.dart';
import '../models/image_stack_group.dart';
import '../widgets/chhers_loading_transition.dart';
import '../widgets/chhers_refresh_indicator.dart';
import '../widgets/reading_list_end.dart';
import '../widgets/route_entry_gate.dart';
import '../widgets/expressive_controls.dart';
import '../widgets/compact_scaffold.dart';
import '../design/motion.dart';
import '../design/reading.dart';
import '../design/list_end_tokens.dart';
import '../ui/app_button.dart';
import '../ui/bottom_bar.dart';
import '../design/shapes.dart';
import '../design/typography.dart';
import '../ui/reading_bar.dart';
import '../ui/sheet_scaffold.dart';
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:solar_icons/solar_icons.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

import '../data/article_comment_index.dart';
import '../data/article_discussion_repository.dart';
import '../design/tokens.dart';
import '../di.dart';
import '../models/article_discussion.dart';
import '../models/models.dart';
import '../widgets/article_reply_sheet.dart';
import '../widgets/article_discussion_widgets.dart';
import '../widgets/comment_mode_bar.dart';
import '../widgets/composer_sheet.dart' show showPostResult;
import '../widgets/state_view.dart';
import 'thread_detail_page.dart';

class ArticleDiscussionPage extends StatefulWidget {
  final int aid;
  final String title;
  final bool _asSheet;

  /// These optional adapters keep interaction tests independent of real accounts.
  final Future<ArticleDiscussion> Function(int page, bool refresh)? loadPage;
  final Future<PostResult> Function(String message, ArticleComment? replyTo)?
  submitReply;
  final bool Function()? isLoggedIn;
  final Future<void> Function(BuildContext context)? onLogin;

  const ArticleDiscussionPage({
    super.key,
    required this.aid,
    required this.title,
    this.loadPage,
    this.submitReply,
    this.isLoggedIn,
    this.onLogin,
  }) : _asSheet = false;

  const ArticleDiscussionPage._sheet({
    required this.aid,
    required this.title,
    this.loadPage,
    this.submitReply,
    this.isLoggedIn,
    this.onLogin,
  }) : _asSheet = true;

  /// A real draggable discussion sheet; the page constructor remains available
  /// for independent navigation and offline previews.
  static Future<void> show(
    BuildContext context, {
    required int aid,
    required String title,
    Future<ArticleDiscussion> Function(int page, bool refresh)? loadPage,
    Future<PostResult> Function(String message, ArticleComment? replyTo)?
    submitReply,
    bool Function()? isLoggedIn,
    Future<void> Function(BuildContext context)? onLogin,
  }) async {
    final t = AppTokens.of(context);
    await Navigator.of(context).push<void>(
      AppSheetRoute<void>(
        builder: (_) => ArticleDiscussionPage._sheet(
          aid: aid,
          title: title,
          loadPage: loadPage,
          submitReply: submitReply,
          isLoggedIn: isLoggedIn,
          onLogin: onLogin,
        ),
        barrierColor: t.scrim,
        barrierLabel: '关闭讨论',
        reduced: MediaQuery.disableAnimationsOf(context),
      ),
    );
  }

  @override
  State<ArticleDiscussionPage> createState() => _ArticleDiscussionPageState();
}

class _ArticleDiscussionPageState extends State<ArticleDiscussionPage>
    with TickerProviderStateMixin {
  late final _repository = ArticleDiscussionRepository(chhClient);
  final _scroll = ScrollController();
  final _entryGate = RouteEntryGate();
  final _sheet = SheetController();
  final _sheetExpanded = ValueNotifier<bool>(false);
  double _fullExtent = 1;
  ScrollController? _sheetScroll;
  bool _loadCheckQueued = false;
  List<ArticleComment> _items = const [];
  bool _viewportOnly = true;
  final _drafts = <int, String>{};
  ArticleDiscussion? _discussion;
  Object? _error;
  bool _first = true;
  bool _composerOpen = false;
  bool _loading = false;
  bool _hasNext = false;
  int _page = 0;

  /// 查看方式与帖子一致:评论(按引用归组)/ 原楼层 / 只看作者
  CommentViewMode _mode = CommentViewMode.threaded;
  bool _preferencesApplied = false;
  ArticleCommentIndex _index = ArticleCommentIndex.empty;
  List<_CommentEntry> _entries = const [];
  Map<Object, int> _entryIndexes = const {};

  /// 已作为一级评论展示过的 cid:后续分页揭示其引用对象时也不搬走
  Set<int> _pinnedRoots = const {};
  Map<int, List<PostContentSegment>> _longComments = const {};
  final _visibleReplies = <int, int>{};

  /// 本次展开新出现的回复,从上往下展开
  final _revealing = <int>{};
  late final _replyReveal =
      AnimationController(
        vsync: this,
        duration: AppMotion.revealDuration,
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && _revealing.isNotEmpty) {
          setState(_revealing.clear);
        }
      });
  late final _replyRevealCurve = CurvedAnimation(
    parent: _replyReveal,
    curve: AppMotion.revealCurve,
  );

  /// 切换查看方式时评论区淡入;控件所在的头部不动
  late final _modeFade = AnimationController(
    vsync: this,
    duration: AppMotion.fade,
    value: 1,
  );
  late final _modeOpacity = CurvedAnimation(
    parent: _modeFade,
    curve: Curves.easeOut,
  );

  bool get _forumOnly => _discussion?.forumOnly ?? false;

  bool get _showModes => !_forumOnly && _items.isNotEmpty;

  bool get _loggedIn => widget.isLoggedIn?.call() ?? chhSession.loggedIn;

  @override
  void initState() {
    super.initState();
    _sheet.addListener(_sheetChanged);
    if (widget._asSheet) {
      // Draw the sheet shell before doing cache lookup and request setup.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isActive == true) _load(1);
      });
    } else {
      _scroll.addListener(_checkLoadMore);
      _load(1);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget._asSheet) _entryGate.update(ModalRoute.of(context));
    final prefs = ReadingScope.maybeOf(context);
    if (!_preferencesApplied && (prefs?.ready ?? true)) {
      _preferencesApplied = true;
      final mode = prefs?.prefs.commentMode;
      _mode =
          mode == CommentViewMode.author &&
              _discussion != null &&
              !_discussion!.knowsAuthor
          ? CommentViewMode.threaded
          : mode ?? _mode;
      _rebuildEntries();
    }
    final media = MediaQuery.of(context);
    _fullExtent = (media.size.height - media.viewPadding.top - 8).clamp(
      1.0,
      double.infinity,
    );
  }

  void _sheetChanged() {
    final expanded = (_sheet.value ?? 0) > _fullExtent * .84;
    if (_sheetExpanded.value != expanded) _sheetExpanded.value = expanded;
  }

  @override
  void dispose() {
    _entryGate.dispose();
    _sheet.dispose();
    _sheetExpanded.dispose();
    _scroll.dispose();
    _replyRevealCurve.dispose();
    _replyReveal.dispose();
    _modeOpacity.dispose();
    _modeFade.dispose();
    super.dispose();
  }

  /// 按当前查看方式重排已加载的评论
  void _rebuildEntries() {
    final rows = _commentRows(
      _items,
      _discussion,
      _index,
      _longComments,
      _mode,
      _visibleReplies,
    );
    _entries = rows.entries;
    _entryIndexes = rows.indexes;
  }

  void _finishReplyReveal() {
    _revealing.clear();
    _replyReveal.value = 1;
  }

  /// 切换查看方式:控件固定在头部,新内容从列表顶部开始并淡入
  void _setMode(CommentViewMode mode) {
    _preferencesApplied = true;
    if (mode == _mode) return;
    final prefs = ReadingScope.maybeOf(context);
    if (prefs != null) prefs.set(prefs.prefs.copyWith(commentMode: mode));
    setState(() {
      _mode = mode;
      _visibleReplies.clear();
      _finishReplyReveal();
      _rebuildEntries();
    });
    final controller = widget._asSheet ? _sheetScroll : _scroll;
    if (controller != null &&
        controller.hasClients &&
        controller.positions.length == 1) {
      controller.jumpTo(0);
    }
    _modeFade.duration = MediaQuery.disableAnimationsOf(context)
        ? AppMotion.reducedFade
        : AppMotion.fade;
    _modeFade.forward(from: 0);
    // 只看作者可能需要继续读后面的分页才能找到作者的评论
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkLoadMore());
  }

  /// 楼内展开:每次最多追加 10 条,新出现的回复从上往下展开
  void _expandReplies(int rootCid) {
    if (_replyReveal.isAnimating) return;
    final before = _visibleReplies[rootCid] ?? 0;
    final total = _index.repliesFor(rootCid).length;
    setState(() {
      _visibleReplies[rootCid] = (before + 10).clamp(0, total);
      _rebuildEntries();
      if (!MediaQuery.disableAnimationsOf(context)) {
        _revealing.addAll(
          _index.repliesFor(rootCid).skip(before).take(10).map((c) => c.cid),
        );
        var budget = 24;
        for (final entry in _entries) {
          if (entry.nested && _revealing.contains(entry.comment.cid)) {
            final cost = entry.part == _CommentPart.tile
                ? entry.comment.content.length + 2
                : 1;
            entry.animateReveal = cost <= budget;
            if (entry.animateReveal) budget -= cost;
          }
        }
        _replyReveal.forward(from: 0);
      }
    });
  }

  Future<void> _load(int page, {bool refresh = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = widget.loadPage == null
          ? await _repository.load(widget.aid, page: page, refresh: refresh)
          : await widget.loadPage!(page, refresh);
      if (!mounted) return;
      final requestedMode = _mode;
      final visibleReplies = page == 1
          ? const <int, int>{}
          : Map.of(_visibleReplies);
      final input = (
        data: data,
        previous: page == 1 ? const <ArticleComment>[] : _items,
        pinnedRoots: page == 1 ? const <int>{} : _pinnedRoots,
        longComments: page == 1
            ? const <int, List<PostContentSegment>>{}
            : _longComments,
        mode: requestedMode,
        visibleReplies: visibleReplies,
      );
      final prepared = widget.loadPage == null
          ? await _repository.client.dispatchParser(_prepareComments, input)
          : _prepareComments(input);
      if (!await _readyToCommit()) return;
      if (!mounted) return;
      setState(() {
        if (page == 1) {
          _visibleReplies.clear();
          _finishReplyReveal();
        }
        _items = prepared.items;
        _discussion = data;
        _index = prepared.index;
        _pinnedRoots = prepared.pinnedRoots;
        _longComments = prepared.longComments;
        _mode = _availableMode(_mode, data);
        if (_mode == _availableMode(requestedMode, data) &&
            mapEquals(_visibleReplies, visibleReplies)) {
          _entries = prepared.rows.entries;
          _entryIndexes = prepared.rows.indexes;
        } else {
          _rebuildEntries();
        }
        // Some source pages silently return page 1 when the end is exceeded.
        _hasNext =
            data.page.hasNext &&
            data.page.current >= page &&
            prepared.hasAdditions;
        _page = data.page.current;
        _finishLoad();
      });
    } catch (error) {
      if (!await _readyToCommit()) return;
      if (!mounted) return;
      setState(() {
        _error = error;
        _finishLoad();
      });
    }
  }

  Future<bool> _readyToCommit() async {
    if (!mounted) return false;
    final ready = !_first || await (_entryGate.wait ?? true);
    return ready &&
        mounted &&
        (!widget._asSheet || ModalRoute.of(context)?.isActive == true);
  }

  void _finishLoad() {
    final first = _first;
    _loading = false;
    _first = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (first && widget._asSheet) {
        SchedulerBinding.instance.scheduleFrameCallback((_) {
          if (!mounted) return;
          setState(() => _viewportOnly = false);
          WidgetsBinding.instance.addPostFrameCallback((_) => _checkLoadMore());
        });
      }
      _checkLoadMore();
    });
  }

  void _checkLoadMore() {
    if (!mounted ||
        _loading ||
        !_hasNext ||
        _error != null ||
        (widget._asSheet && _viewportOnly)) {
      return;
    }
    final controller = widget._asSheet ? _sheetScroll : _scroll;
    final after =
        controller != null &&
            controller.hasClients &&
            controller.positions.length == 1
        ? controller.position.extentAfter
        : double.infinity;
    if (after < 400) _load(_page + 1);
  }

  void _queueSheetLoadCheck(ScrollMetrics metrics) {
    if (!widget._asSheet || metrics.axis != Axis.vertical) return;
    if (_loadCheckQueued) return;
    _loadCheckQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCheckQueued = false;
      _checkLoadMore();
    });
  }

  Future<void> _login() async {
    if (widget.onLogin != null) {
      await widget.onLogin!(context);
    } else {
      await Navigator.of(context).pushNamed('/login');
      if (!mounted) return;
      await chhSession.refresh();
    }
    if (mounted) setState(() {});
  }

  Future<void> _openComposer([ArticleComment? target]) async {
    if (_composerOpen) return;
    _composerOpen = true;
    try {
      await _composeReply(target);
    } finally {
      _composerOpen = false;
    }
  }

  Future<void> _composeReply(ArticleComment? target) async {
    if (!_loggedIn) {
      await _login();
      if (!mounted || !_loggedIn) return;
      await _load(1, refresh: true);
      if (!mounted) return;
    }
    final issue = _discussion?.replyIssue;
    if (issue != null && issue.kind != PostResultKind.loginRequired) {
      showPostResult(context, issue);
      return;
    }
    final draftKey = target?.cid ?? 0;
    final result = await ArticleReplySheet.show(
      context,
      initialText: _drafts[draftKey] ?? '',
      onDraftChanged: (text) => _drafts[draftKey] = text,
      articleTitle: normalizeDisplayText(widget.title),
      quoteAuthor: target?.author,
      quoteText: target?.text,
      onLogin: _login,
      onSubmit: (message) => widget.submitReply == null
          ? _repository.reply(widget.aid, message, replyTo: target)
          : widget.submitReply!(message, target),
    );
    if (!mounted || result == null) return;
    if (result.kind == PostResultKind.unknown) {
      await _load(1, refresh: true);
      return;
    }
    if (result.isSuccess) {
      _drafts.remove(draftKey);
      showPostResult(context, result);
      await _load(1, refresh: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    if (widget._asSheet) return _sheetPresentation(t);
    return CompactScaffold(
      title: _heading,
      showBack: Navigator.canPop(context),
      titleWidget: HeaderTrailingRow(
        trailing: _showModes ? _modeBar() : null,
        trailingMinWidth: _modeMinimumWidth,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _heading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.headline.copyWith(color: t.text),
              ),
            ),
            if (_commentCount case final count?) ...[
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '$count',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.headline.copyWith(color: t.text3),
                ),
              ),
            ],
          ],
        ),
      ),
      body: ChhersRefreshIndicator(
        onRefresh: () => _load(1, refresh: true),
        child: _discussionBody(t),
      ),
      bottomNavigationBar: _composeDock(t),
    );
  }

  double get _modeMinimumWidth =>
      CommentModeTokens.inset * 2 +
      CommentModeTokens.iconSegment *
          ((_discussion?.knowsAuthor ?? false) ? 3 : 2);

  Widget _modeBar() => CommentModeBar(
    mode: _mode,
    onChanged: _setMode,
    authorLabel: '只看作者',
    showAuthor: _discussion?.knowsAuthor ?? false,
  );

  Widget _discussionBody(AppTokens t) {
    final metrics = ReadingMetrics.of(context);
    final result = _first
        ? null
        : _error != null && _items.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: _error is PageMessage
                ? StateView.forMessage(_error as PageMessage, onLogin: _login)
                : StateView.error(
                    _error!,
                    onRetry: () => _load(1, refresh: true),
                  ),
          )
        : _items.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: StateView.empty(
              message: _forumOnly ? '这篇内容的讨论在论坛原帖中' : '暂时没有评论，写下你的看法',
            ),
          )
        : SliverMainAxisGroup(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: metrics.gutter),
                // 每种查看方式一个新列表:回到顶部时不沿用旧行的布局偏移,
                // 否则滚动校正会把位置"保留"在旧内容的高度上
                sliver: SliverList.builder(
                  key: ValueKey(_mode),
                  itemCount: _entries.length,
                  findChildIndexCallback: (key) =>
                      key is ValueKey ? _entryIndexes[key.value] : null,
                  itemBuilder: (context, index) => ContentFade(
                    background: t.bg,
                    key: ValueKey(_entries[index].id),
                    opacity: _modeOpacity,
                    child: _entryView(context, index),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ContentFade(
                  opacity: _modeOpacity,
                  background: t.bg,
                  child: Builder(builder: (context) => _tail(context, t)),
                ),
              ),
            ],
          );
    final scrollView = CustomScrollView(
      controller: widget._asSheet ? null : _scroll,
      primary: widget._asSheet ? true : null,
      physics: widget._asSheet
          ? const ClampingScrollPhysics()
          : const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
      scrollCacheExtent: widget._asSheet && _viewportOnly
          ? const ScrollCacheExtent.pixels(0)
          : null,
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 4)),
        if (_discussion?.threadId != null)
          SliverToBoxAdapter(child: _threadEntry(t)),
        if (widget._asSheet)
          result ?? const SliverFillRemaining(hasScrollBody: false)
        else
          ChhersLoadingTransition.sliver(
            placeholderBuilder: (indicator) => SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: indicator),
            ),
            child: result,
          ),
      ],
    );
    if (!widget._asSheet) return scrollView;
    return Builder(
      builder: (bodyContext) {
        // Observe the package-owned primary controller; supplying our own would
        // disconnect the list from smooth_sheets' gesture coordination.
        _sheetScroll = PrimaryScrollController.maybeOf(bodyContext);
        return NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0) {
              _queueSheetLoadCheck(notification.metrics);
            }
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth == 0) {
                _queueSheetLoadCheck(notification.metrics);
              }
              return false;
            },
            child: ChhersLoadingTransition(
              waiting: _first,
              overlapExit: true,
              placeholderBuilder: (indicator) => Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Center(child: indicator),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  var height = constraints.maxHeight;
                  // smooth_sheets translates a full-height body at the
                  // collapsed snap. Exclude the clipped part on the first pass.
                  if (_sheet.metrics case final metrics?
                      when _viewportOnly && _entries.isNotEmpty) {
                    final clipped =
                        metrics.contentSize.height +
                        metrics.contentBaseline -
                        metrics.offset;
                    height -= clipped.clamp(0, height);
                  }
                  return Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: double.infinity,
                      height: height,
                      child: scrollView,
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _entryView(BuildContext context, int index) {
    final metrics = ReadingMetrics.of(context);
    final entry = _entries[index];
    final comment = entry.comment;
    if (entry.expander > 0) {
      return _expander(context, entry, last: index == _entries.length - 1);
    }
    final grouped = _mode == CommentViewMode.threaded;
    final avatar = entry.nested ? metrics.avatarNested : metrics.avatar;
    final tile = entry.part == _CommentPart.body
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openComposer(comment),
            child: Padding(
              padding: EdgeInsets.only(left: avatar + 10),
              child: DiscussionCommentBlock(
                onTap: () => _openComposer(comment),
                key: ValueKey(
                  'article-comment-block-${comment.cid}-${entry.blockIndex}',
                ),
                block: entry.block!,
                siteLinks: entry.siteLinks,
                linksGrouped: entry.linksGrouped,
                linkGroupStart: entry.linkGroupStart,
                linkGroupEnd: entry.linkGroupEnd,
                last: entry.lastBlock,
                prefix: entry.prefix,
              ),
            ),
          )
        : ArticleCommentTile(
            key: ValueKey(
              entry.part == _CommentPart.footer
                  ? 'comment-footer-${comment.cid}'
                  : 'comment-${comment.cid}',
            ),
            part: switch (entry.part) {
              _CommentPart.header => ArticleCommentPart.header,
              _CommentPart.footer => ArticleCommentPart.footer,
              _ => ArticleCommentPart.complete,
            },
            comment: comment,
            nested: entry.nested,
            // 归组已表达回复关系时不再重复引文;认不出对象的引用仍保留
            hideQuotes: grouped && entry.nested,
            replyToAuthor: grouped ? _index.replyToAuthor(comment.cid) : null,
            byAuthor: _discussion?.byAuthor(comment) ?? false,
            onReply: () => _openComposer(comment),
          );
    final view = entry.nested
        ? Padding(
            padding: EdgeInsets.only(left: metrics.avatar + 10),
            child: tile,
          )
        : tile;
    if (!_revealing.contains(comment.cid) || !entry.animateReveal) return view;
    return SizeTransition(
      sizeFactor: _replyRevealCurve,
      alignment: Alignment.topCenter,
      child: ContentFade(
        opacity: _replyRevealCurve,
        background: AppTokens.of(context).bg,
        child: view,
      ),
    );
  }

  String _expanderLabel(_CommentEntry entry) {
    final visible = _visibleReplies[entry.comment.cid] ?? 0;
    final remaining = entry.expander;
    return visible == 0 ? '展开 $remaining 条回复' : '展开更多回复（$remaining）';
  }

  double _expanderTextInset(BuildContext context, _CommentEntry entry) =>
      centeredLabelBottomInset(
        context,
        _expanderLabel(entry),
        AppType.subhead.copyWith(fontWeight: FontWeight.w600),
        AppSizes.buttonHeight,
      );

  Widget _expander(
    BuildContext context,
    _CommentEntry entry, {
    required bool last,
  }) {
    final metrics = ReadingMetrics.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: metrics.avatar + 10,
        bottom: last
            ? metrics.postVPad.clamp(
                0.0,
                ListEndTokens.markerPadding(_expanderTextInset(context, entry)),
              )
            : metrics.postVPad,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: AppButton(
          key: ValueKey('article-expand-replies-${entry.comment.cid}'),
          label: _expanderLabel(entry),
          variant: AppButtonVariant.plain,
          icon: AppIcons.down,
          onPressed: () => _expandReplies(entry.comment.cid),
        ),
      ),
    );
  }

  Widget _sheetPresentation(AppTokens t) => Sheet(
    controller: _sheet,
    physics: AppSheetPhysics.of(context, controller: _sheet),
    initialOffset: const SheetOffset(.62),
    snapGrid: const SheetSnapGrid(snaps: [SheetOffset(.62), SheetOffset(1)]),
    scrollConfiguration: const SheetScrollConfiguration(),
    decoration: SheetDecorationBuilder(
      size: SheetSize.stretch,
      builder: (context, child) => AppSheetSurface(child: child),
    ),
    child: SheetContentScaffold(
      backgroundColor: t.bg,
      topBar: _sheetHeader(t),
      body: SizedBox.expand(
        child: ChhersRefreshIndicator(
          onRefresh: () => _load(1, refresh: true),
          child: _discussionBody(t),
        ),
      ),
      bottomBarVisibility: const BottomBarVisibility.always(
        ignoreBottomInset: true,
      ),
      bottomBar: _composeDock(t),
    ),
  );

  /// 头部只有标题与关闭;文章名一行;展开靠拖动,刷新靠下拉
  String get _heading => _forumOnly ? '原帖讨论' : '评论';

  int? get _commentCount {
    final total = _discussion?.total;
    return total == null || total <= 0 ? null : total;
  }

  Widget _sheetHeader(AppTokens t) => SheetHeader(
    title: _heading,
    count: _commentCount,
    contextLine: normalizeDisplayText(widget.title),
    trailing: _showModes ? _modeBar() : null,
    trailingMinWidth: _modeMinimumWidth,
    closeTooltip: '关闭讨论',
    grabberKey: const ValueKey('discussion-sheet-grip'),
  );

  /// 底部只有一个 fill 底输入胶囊;原帖讨论时进入论坛原帖回复
  Widget _composeDock(AppTokens t) => BottomBar(
    child: ComposeCapsule(
      key: const ValueKey('discussion-write-action'),
      placeholder: _forumOnly ? '进入原帖回复' : (_loggedIn ? '写评论…' : '登录后参与讨论'),
      color: t.fill,
      onTap: _first ? null : (_forumOnly ? _openThread : _openComposer),
    ),
  );

  void _openThread() {
    final discussion = _discussion;
    if (discussion?.threadId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ThreadDetailPage(
          tid: discussion!.threadId!,
          fid: discussion.forumId,
          title: widget.title,
        ),
      ),
    );
  }

  Widget _threadEntry(AppTokens t) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
    child: AppClip(
      radius: AppRadii.md,
      child: CupertinoButton(
        padding: const EdgeInsets.all(AppSpace.groupInset),
        color: t.accentFill,
        borderRadius: BorderRadius.zero,
        pressedOpacity: .85,
        onPressed: _openThread,
        child: Row(
          children: [
            Icon(SolarIconsBold.chatRoundDots, color: t.accent, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '论坛跟帖',
                    style: TextStyle(
                      fontSize: AppType.sizeBody,
                      fontWeight: FontWeight.w600,
                      color: t.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _forumOnly ? '在原帖中参与讨论' : '查看关联的论坛讨论',
                    style: TextStyle(
                      fontSize: AppType.sizeFootnote,
                      color: t.text2,
                    ),
                  ),
                ],
              ),
            ),
            Icon(SolarIconsBold.altArrowRight, size: 20, color: t.accent),
          ],
        ),
      ),
    ),
  );

  Widget _tail(BuildContext context, AppTokens t) {
    if (_hasNext && !_loading && _error == null) {
      return const SizedBox.shrink();
    }
    final last = _entries.lastOrNull;
    final metrics = ReadingMetrics.of(context);
    final lastRowPadding = switch (last?.expander) {
      null => 0.0,
      > 0 => metrics.postVPad + _expanderTextInset(context, last!),
      _ => metrics.commentVPad,
    };
    return Padding(
      padding: EdgeInsets.only(
        top: ListEndTokens.markerPadding(lastRowPadding),
      ),
      child: Center(
        child: _error != null
            ? Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '评论加载失败',
                    style: AppType.footnote.copyWith(color: t.text2),
                  ),
                  AppButton(
                    label: '重试',
                    variant: AppButtonVariant.plain,
                    onPressed: () => _load(_page + 1),
                  ),
                ],
              )
            : last == null && _mode == CommentViewMode.author && !_loading
            ? Text(
                '作者还没有发表评论',
                style: AppType.footnote.copyWith(color: t.text3),
              )
            : ReadingListEnd(loading: _loading),
      ),
    );
  }
}

enum _CommentPart { tile, header, body, footer }

/// One outer-sliver child; a long comment never becomes a nested full-height box.
class _CommentEntry {
  final ArticleComment comment;
  final bool nested;
  final int expander;
  final _CommentPart part;
  final ContentBlock? block;
  final List<SiteLinkBlock>? siteLinks;
  final bool linksGrouped;
  final bool linkGroupStart;
  final bool linkGroupEnd;
  final int blockIndex;
  final bool lastBlock;
  final String? prefix;
  bool animateReveal = false;
  Object get id => (comment.cid, part, blockIndex, expander > 0);

  _CommentEntry(
    this.comment, {
    this.nested = false,
    this.expander = 0,
    this.part = _CommentPart.tile,
    this.block,
    this.siteLinks,
    this.linksGrouped = false,
    this.linkGroupStart = true,
    this.linkGroupEnd = true,
    this.blockIndex = 0,
    this.lastBlock = false,
    this.prefix,
  });
}

CommentViewMode _availableMode(CommentViewMode mode, ArticleDiscussion data) =>
    mode == CommentViewMode.author && !data.knowsAuthor
    ? CommentViewMode.threaded
    : mode;

typedef _CommentRows = ({
  List<_CommentEntry> entries,
  Map<Object, int> indexes,
});

_CommentRows _commentRows(
  List<ArticleComment> items,
  ArticleDiscussion? discussion,
  ArticleCommentIndex index,
  Map<int, List<PostContentSegment>> longComments,
  CommentViewMode mode,
  Map<int, int> visibleReplies,
) {
  final comments = switch (mode) {
    CommentViewMode.floors => items.map(_CommentEntry.new),
    CommentViewMode.author =>
      items
          .where((c) => discussion?.byAuthor(c) ?? false)
          .map(_CommentEntry.new),
    CommentViewMode.threaded => index.roots.expand(
      (root) => _threadedEntries(root, index, visibleReplies),
    ),
  };
  final entries = [
    for (final entry in comments)
      ..._splitComment(entry, longComments[entry.comment.cid], mode, index),
  ];
  return (
    entries: entries,
    indexes: {for (var i = 0; i < entries.length; i++) entries[i].id: i},
  );
}

({
  List<ArticleComment> items,
  ArticleCommentIndex index,
  Set<int> pinnedRoots,
  Map<int, List<PostContentSegment>> longComments,
  _CommentRows rows,
  bool hasAdditions,
})
_prepareComments(
  ({
    ArticleDiscussion data,
    List<ArticleComment> previous,
    Set<int> pinnedRoots,
    Map<int, List<PostContentSegment>> longComments,
    CommentViewMode mode,
    Map<int, int> visibleReplies,
  })
  input,
) {
  final seen = input.previous.map((c) => c.cid).toSet();
  final additions = input.data.items.where((c) => seen.add(c.cid)).toList();
  final items = [...input.previous, ...additions];
  final index = ArticleCommentIndex.build(
    items,
    pinnedRoots: input.pinnedRoots,
  );
  final longComments = {...input.longComments};
  for (final comment in additions) {
    final blocks = comment.content;
    if (blocks.length <= 12) continue;
    final segments = groupPostImages(blocks, groupImages: false);
    if (blocks.length > 24 || segments.any((segment) => segment.linksGrouped)) {
      longComments[comment.cid] = segments;
    }
  }
  return (
    items: items,
    index: index,
    pinnedRoots: {...input.pinnedRoots, ...index.roots.map((root) => root.cid)},
    longComments: longComments,
    rows: _commentRows(
      items,
      input.data,
      index,
      longComments,
      _availableMode(input.mode, input.data),
      input.visibleReplies,
    ),
    hasAdditions: additions.isNotEmpty,
  );
}

/// Keep short comments intact; long bodies share the outer sliver viewport.
Iterable<_CommentEntry> _splitComment(
  _CommentEntry entry,
  List<PostContentSegment>? segments,
  CommentViewMode mode,
  ArticleCommentIndex index,
) sync* {
  final comment = entry.comment;
  final hideQuotes = mode == CommentViewMode.threaded && entry.nested;
  final blocks = comment.content;
  if (entry.expander > 0 || segments == null) {
    yield entry;
    return;
  }
  yield _CommentEntry(comment, nested: entry.nested, part: _CommentPart.header);
  final firstText = blocks.indexWhere((b) => b is TextBlock);
  final author = mode == CommentViewMode.threaded
      ? index.replyToAuthor(comment.cid)
      : null;
  final prefix = author == null ? null : '回复 $author：';
  if (firstText < 0 && prefix != null) {
    yield _CommentEntry(
      comment,
      nested: entry.nested,
      part: _CommentPart.body,
      block: TextBlock(prefix),
      blockIndex: -1,
    );
  }
  for (final segment in segments) {
    final i = segment.blockIndex;
    if (hideQuotes &&
        segment.block is QuoteBlock &&
        !(segment.block as QuoteBlock).isNotice) {
      continue;
    }
    yield _CommentEntry(
      comment,
      nested: entry.nested,
      part: _CommentPart.body,
      block: segment.block,
      siteLinks: segment.siteLinks,
      linksGrouped: segment.linksGrouped,
      linkGroupStart: segment.linkGroupStart,
      linkGroupEnd: segment.linkGroupEnd,
      blockIndex: i,
      lastBlock: i + (segment.siteLinks?.length ?? 1) == blocks.length,
      prefix: i == firstText ? prefix : null,
    );
  }
  yield _CommentEntry(comment, nested: entry.nested, part: _CommentPart.footer);
}

Iterable<_CommentEntry> _threadedEntries(
  ArticleComment root,
  ArticleCommentIndex index,
  Map<int, int> visibleReplies,
) sync* {
  yield _CommentEntry(root);
  final replies = index.repliesFor(root.cid);
  final visible = (visibleReplies[root.cid] ?? 0).clamp(0, replies.length);
  for (var i = 0; i < visible; i++) {
    yield _CommentEntry(replies[i], nested: true);
  }
  if (visible < replies.length) {
    yield _CommentEntry(root, expander: replies.length - visible);
  }
}
