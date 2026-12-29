/// 连续楼层阅读：沿站点分页顺序追加，保留提醒的真实落地页与楼层定位。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, VelocityTracker;
import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import '../ui/balanced_title.dart';
import '../design/display_text.dart';
import '../ui/reading_settings_sheet.dart';
import '../ui/app_button.dart';
import '../design/typography.dart';
import '../ui/feedback.dart';

import '../core/app_log.dart';
import '../core/chh_urls.dart';
import '../design/tokens.dart';
import '../design/reading.dart';
import '../design/list_end_tokens.dart';
import '../design/feedback.dart';
import '../design/thread_page_tokens.dart';
import '../ui/hit_slop.dart';
import '../design/scroll_progress.dart';
import '../ui/press.dart';
import '../design/motion.dart';
import '../ui/reading_bar.dart';
import '../ui/image_viewer_chrome.dart';
import '../ui/favorite_action.dart';
import '../data/favorite_index.dart';
import '../data/history_index.dart';
import '../ui/chrome_button.dart';
import '../ui/nav_bar.dart';
import '../di.dart';
import '../models/models.dart';
import '../models/poll.dart';
import '../models/image_stack_group.dart';
import '../models/post_interaction.dart';
import '../data/post_interaction_repository.dart';
import '../data/user_block_index.dart';
import '../data/blocked_post_projection.dart';
import '../ui/user_block_action.dart';
import '../widgets/chhers_loader.dart';
import '../widgets/chhers_loading_transition.dart';
import '../widgets/chhers_refresh_indicator.dart';
import '../widgets/post_action_menu.dart';
import '../widgets/comment_row_interaction.dart';
import '../widgets/post_interaction_sheet.dart';
import '../widgets/rating_preview_sheet.dart';
import '../attachments/attachment_controller.dart';
import '../widgets/composer_sheet.dart';
import 'source_page_drawer.dart';
import 'user_drawer.dart';
import '../widgets/expressive_controls.dart';
import '../widgets/avatar_image.dart';
import '../widgets/post_card.dart';
import '../widgets/connected_thread_poll.dart';
import '../widgets/thread_poll_card.dart';
import '../widgets/reading_list_end.dart';
import '../widgets/post_feedback.dart';
import '../widgets/state_view.dart';
import '../data/thread_conversation_index.dart';
import '../data/thread_page_reading.dart';
import '../data/forum_repository.dart';
import '../museum/museum_merge.dart';
import '../museum/museum_models.dart';
import '../museum/museum_reader.dart';
import '../museum/museum_rules.dart';
import '../widgets/museum_entry.dart';
import '../widgets/museum_exhibit.dart';
import '../widgets/museum_long_image.dart' show museumRepliesOf;
import '../widgets/museum_share_sheet.dart';
import 'museum_gallery_page.dart';
import '../widgets/museum_sheets.dart';
import 'museum_page.dart';
import '../network/chh_client.dart' show ChhClient, ThreadReadCancelled;
import '../widgets/password_sheet.dart';
import '../data/thread_read_index.dart';
import '../widgets/thread_comment_widgets.dart';
import '../widgets/anchored_reading_list.dart';
import '../search/thread_search.dart';
import '../search/thread_search_highlight.dart';
import '../search/thread_search_sheet.dart';
import '../widgets/thread_landing.dart';
import '../widgets/route_entry_gate.dart';

typedef ThreadPageLoader =
    Future<ThreadDetail> Function(int page, String? authorUid, bool refresh);
typedef ThreadGotoLoader = Future<ThreadDetail> Function(String url);
typedef _ThreadCoverage = ({
  int lastPage,
  bool recent,
  int? replyCount,
  int? verifiedCountSequence,
});
typedef ThreadReplySubmitter =
    Future<PostResult> Function({
      required int tid,
      required int fid,
      required String message,
      int? quotePid,
      int page,
    });

class ThreadDetailPage extends StatefulWidget {
  final int tid;
  final String title;
  final int initialPage;
  final ThreadDetail? initialDetail;
  final int? initialDetailCacheGeneration;
  final int? initialDetailThreadRevision;

  /// A portal reader keeps ownership of the route surface and its chrome.
  final ThreadLandingChrome? landingChrome;
  final String? landingTitle;
  final bool landingSkeletonVisible;

  /// 首屏就绪后限速补齐的页数，包含落地页；后续仍按阅读进度追加。
  final int preloadPages;
  final int? fid;
  final int? seenReplies;
  final int? observedReplies;
  final String? gotoUrl;
  final int? focusPid;
  final BlockedUserSource? blockedSource;
  final bool? initialThreaded;

  /// 点评/评分提醒仅在目标为主楼时定位附属模块。
  final bool focusOpeningFeedback;

  /// 测试与离线预览可注入读取/提交；默认仍使用真实仓库。
  final ThreadPageLoader? loadPage;
  final ThreadGotoLoader? loadGoto;
  final ThreadReplySubmitter? submitReply;
  final ForumRepository? repository;
  final PostInteractionRepository? interactions;
  final UserBlockIndex? blockIndex;
  final ThreadReadPosition? debugResumePosition;

  /// 馆藏里的藏品:内容来自 [loadPage] / [loadGoto],只读,不记阅读痕迹。
  final bool exhibit;

  /// 从馆内搜索进来:内容到了就带着这个词打开帖内搜索,选中这一楼。
  final String? initialSearch;
  final int? initialSearchPid;

  const ThreadDetailPage({
    super.key,
    required this.tid,
    required this.title,
    this.initialPage = 1,
    this.initialDetail,
    this.initialDetailCacheGeneration,
    this.initialDetailThreadRevision,
    this.landingChrome,
    this.landingTitle,
    this.landingSkeletonVisible = false,
    this.preloadPages = 30,
    this.fid,
    this.seenReplies,
    this.observedReplies,
    this.gotoUrl,
    this.focusPid,
    this.blockedSource,
    this.initialThreaded,
    this.focusOpeningFeedback = false,
    this.loadPage,
    this.loadGoto,
    this.submitReply,
    this.repository,
    this.interactions,
    this.blockIndex,
    this.debugResumePosition,
    this.exhibit = false,
    this.initialSearch,
    this.initialSearchPid,
  });

  @override
  State<ThreadDetailPage> createState() => _ThreadDetailPageState();
}

class _ThreadDetailPageState extends State<ThreadDetailPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  bool _initialDetailConsumed = false;
  double? _initialAnchorPixels;
  late final _scroll = AnchoredReadingScrollController(
    onAttach: (position) {
      final pixels = _initialAnchorPixels;
      if (pixels == null) return;
      _initialAnchorPixels = null;
      position.correctPixels(pixels);
      _animateFocus(_highlightPid);
    },
  );
  final _entryGate = RouteEntryGate();
  final _readListKey = GlobalKey();
  String? _centerEntryKey;

  /// 顶栏渐隐与居中小标题跟随的滚动距离
  late final _chrome = widget.landingChrome ?? ThreadLandingChrome();
  ValueNotifier<double> get _navOffset => _chrome.offset;
  ValueNotifier<double> get _readingProgress => _chrome.progress;

  bool get _portalLanding => widget.landingChrome != null;
  Timer? _landingSkeletonDelay;
  late bool _landingSkeletonVisible = widget.landingSkeletonVisible;
  late bool _landingPaintPending = _portalLanding;
  late final _landingArrival = AnimationController(
    vsync: this,
    duration: AppMotion.fade,
  );
  late final _landingOpacity = CurveTween(
    curve: AppMotion.contentFadeCurve,
  ).animate(_landingArrival);
  late final _skeletonOpacity = Tween(begin: 1.0, end: 0.0).animate(
    CurveTween(
      curve: Interval(
        0,
        AppMotion.skeletonFade.inMicroseconds /
            _landingArrival.duration!.inMicroseconds,
        curve: AppMotion.skeletonFadeCurve,
      ),
    ).animate(_landingArrival),
  );
  int? _readingTotalPosts;
  final _entryProgress = <String, ({double start, double span})>{};
  final _titleKey = GlobalKey();
  double _titleAt = 140;
  late final _barProgress = ScrollDeltaProgress(
    vsync: this,
    travel: ThreadPageTokens.readingBarTravel,
  );
  VelocityTracker? _barDragVelocity;
  bool _barReleasedToBallistic = false;

  /// 评论区标题是否已滚到顶栏下方:决定阅读工具栏圆钮是"评论数"还是"回到顶部"
  final _inComments = ValueNotifier<bool>(false);
  final _commentsKey = GlobalKey();

  /// "回到顶部 / 跳到评论"的弹簧滚动;手指一碰列表就停
  bool _springing = false;
  ValueNotifier<bool> get _collapsedTitle => _chrome.collapsed;
  final _focusKey = GlobalKey();
  final _feedbackKey = GlobalKey();
  late bool _focusOpeningFeedback = widget.focusOpeningFeedback;
  late final _focusHighlight = AnimationController(
    vsync: this,
    duration: ThreadPageTokens.focusDuration,
    value: 1,
  );
  final _pages = <int, ThreadDetail>{};
  Map<int, int> _postPages = const {};
  final _commentHighlights = <int, String>{};
  int? _singleReadPage;
  final _entries = <_ThreadReadEntry>[];
  final _entryIndices = <String, int>{};
  Iterator<_ThreadReadEntry>? _firstViewport;
  _FirstThreadRead? _firstRead;
  static const _visibleRows = ScrollCacheExtent.pixels(0);
  final _initialViewport = ValueNotifier<ReadingViewportLayout>((
    rowCount: null,
    cacheExtent: _visibleRows,
  ));
  final _showReadingBar = ValueNotifier(true);
  bool _animateInitialArrival = false;
  Post? _openingPost;
  ThreadDetail? _loadedDetail;
  int? _replyCountSequence;
  ({int replies, int sequence})? _verifiedReplyCount;
  int? get _replyCount {
    final verified = _verifiedReplyCount;
    if (_authorUid == null &&
        verified != null &&
        verified.sequence >= (_replyCountSequence ?? 0)) {
      return verified.replies;
    }
    return _loadedDetail?.replyCount;
  }

  String? _authorUid;
  String? _openingAuthor;
  bool _loading = true;
  Object? _beforeLoad;
  bool get _loadingBefore => _beforeLoad != null;
  bool _hasNext = false;
  Object? _updateCheck;
  int? _failedUpdatePage;
  ({String key, double y})? _endPullAnchor;
  int _dragRevision = 0;
  Timer? _preloadTimer;
  bool _prefetching = false;
  Completer<void>? _appendCompletion;
  ValueNotifier<bool>? _navigationGesture;
  Completer<void>? _navigationIdle;
  bool _routeCurrent = true;
  bool _viewerCovered = false;
  int _preloadEndPage = 0;

  bool get _navigationBusy =>
      _viewerCovered || (_navigationGesture?.value ?? false);

  bool get _canPreload =>
      mounted &&
      _routeCurrent &&
      !_navigationBusy &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed) &&
      !_loading &&
      _firstRead?.cached != true &&
      _firstRead?.positioning != true &&
      !_loadingBefore &&
      _updateCheck == null &&
      !_landingPaintPending &&
      _pendingMode == null &&
      !_composerOpen &&
      !_searchOpen &&
      !_postActionOpen &&
      _unlocking.isEmpty &&
      _error == null &&
      _tailError == null &&
      _hasNext &&
      _pages.isNotEmpty &&
      _lastPage < _preloadEndPage;

  void _schedulePreload() {
    if (!_canPreload || _expandingRoot != null) {
      _preloadTimer?.cancel();
      _preloadTimer = null;
      return;
    }
    if (_prefetching || _preloadTimer != null) return;
    final cached =
        widget.loadPage == null &&
        _repository.hasCachedThread(
          widget.tid,
          page: _lastPage + 1,
          authorUid: _authorUid,
        );
    _preloadTimer = Timer(
      cached ? Duration.zero : ChhClient.defaultThreadRequestInterval,
      () {
        _preloadTimer = null;
        if (_canPreload && _expandingRoot == null) _append(background: true);
      },
    );
  }

  void _navigationGestureChanged() {
    if (!_navigationBusy) {
      _navigationIdle?.complete();
      _navigationIdle = null;
    }
    _schedulePreload();
  }

  Future<void> _waitForNavigationIdle(int generation) async {
    // Keep an arrived page without rebuilding the reading tree under a drag.
    while (mounted && generation == _generation && _navigationBusy) {
      await (_navigationIdle ??= Completer<void>()).future;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _schedulePreload();
    if (state != AppLifecycleState.resumed) {
      _rememberReadingPosition();
      threadReadIndex.flush();
    }
  }

  void _openThreadSearch() {
    if (_searchOpen) return;
    _searchHighlightFade.stop();
    _searchHighlightClosing = false;
    _searchHighlightFade.value = 0;
    final anchor = _readingAnchor();
    final index = anchor == null ? null : _entryIndices[anchor.key];
    final post = index == null ? null : _entries[index - 1].post;
    _searchPositionFloor = post?.floorIsKnown == true ? post!.floor : null;
    if (_scroll.hasClients) {
      _searchReturn = (
        pid: post?.pid,
        floor: _searchPositionFloor ?? 1,
        offset: _scroll.offset,
      );
    }
    _showReadingBar.value = false;
    _update(() {
      _searchOpen = true;
      _searchSheetLeaving = false;
      _searchHeight = .input;
    });
    // 藏品在本地,一打开就把整件读齐。
    if (widget.exhibit) unawaited(_searchExhibit());
    if (_searchQuery.trim().isEmpty) {
      _scheduleThreadSearch();
    } else if (!widget.exhibit && _searchScanner?.isRunning != true) {
      _startThreadSearchScan();
    }
  }

  Future<bool>? _wholeExhibit;

  /// 读齐藏品的每一页,一次放进列表;读不出来返回 false。
  Future<bool> _loadWholeExhibit() =>
      _wholeExhibit ??= _readWholeExhibit().whenComplete(() {
        _wholeExhibit = null;
      });

  Future<bool> _readWholeExhibit() async {
    try {
      if (_pages.isEmpty) return false;
      if (_firstPage == 1 &&
          !_hasNext &&
          _pages.length == _lastPage - _firstPage + 1) {
        return true;
      }
      final generation = _generation;
      final pages = <ThreadDetail>[];
      for (var page = 1; ; page++) {
        final detail = await _read(page);
        if (!mounted || generation != _generation) return false;
        pages.add(detail);
        if (!detail.page.hasNext) break;
      }
      final anchor = _scroll.hasClients ? _readingAnchor() : null;
      _update(() {
        _keepingReadingAnchor(anchor, () => _rememberPages(pages));
        _hasNext = false;
      });
      return true;
    } catch (error) {
      AppLog.w('MUSEUM', '读整件失败 ${error.runtimeType}');
      return false;
    }
  }

  /// 藏品里搜索:本地一次读齐,不走逐页扫描。
  Future<void> _searchExhibit() async {
    final complete = await _loadWholeExhibit();
    if (!mounted || !_searchOpen) return;
    _refreshThreadSearch();
    // 有页读坏了:退回逐页扫,能点重试。
    if (!complete && _searchQuery.trim().isNotEmpty) _startThreadSearchScan();
  }

  var _initialSearchDone = false;

  Future<void> _openInitialSearch() async {
    final query = widget.initialSearch;
    if (query == null || _initialSearchDone || _pages.isEmpty) return;
    _initialSearchDone = true;
    _searchQuery = query;
    _openThreadSearch();
    // 不抢键盘,直接停在半屏。
    _update(() => _searchHeight = .half);
    await _searchExhibit();
    if (!mounted || !_searchOpen || _searchQuery != query) return;
    final hit = _searchHits
        .where(
          (hit) => hit.pid == widget.initialSearchPid && hit.kind != .floorJump,
        )
        .firstOrNull;
    if (hit != null) await _revealThreadSearchHit(hit);
  }

  /// 图集里点「回到这一楼」。
  Future<void> _jumpToExhibitFloor(int pid) async {
    await _loadWholeExhibit();
    if (!mounted) return;
    _update(() {
      _focusTargetPid = pid;
      _highlightPid = null;
      _focusDone = false;
      _expandToFocus(pid);
      _rebuildReadIndex();
    });
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _locateFocusedPost();
  }

  Future<void> _openGallery() async {
    final pid = await openMuseumGallery(context, widget.tid);
    if (pid != null && mounted) await _jumpToExhibitFloor(pid);
  }

  void _closeThreadSearch() {
    _searchDebounce?.cancel();
    _searchScanner?.cancel();
    if (!_searchOpen) return;
    _showReadingBar.value = true;
    final moved =
        _scroll.hasClients &&
        _searchReturn != null &&
        (_searchReturn!.offset - _scroll.offset).abs() >
            _scroll.position.viewportDimension * .5;
    _update(() {
      _searchOpen = false;
      _searchSheetLeaving = !MediaQuery.disableAnimationsOf(context);
      _searchReturnVisible = moved;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _searchHighlightClosing = false;
      _searchHighlightFade.value = 0;
    } else {
      _searchHighlightClosing = true;
      unawaited(
        _searchHighlightFade
            .forward(from: 0)
            .orCancel
            .then((_) {
              if (mounted) _update(() => _searchHighlightClosing = false);
            })
            .catchError((Object error) {}),
      );
    }
    if (moved) {
      _searchReturnTimer?.cancel();
      _searchReturnTimer = Timer(AppMotion.searchReturnHold, () {
        if (mounted) _update(() => _searchReturnVisible = false);
      });
    }
  }

  int? get _searchLastFloor {
    var last = 0;
    for (final post in _orderedPosts) {
      if (post.floorIsKnown && post.floor > last) last = post.floor;
    }
    return last > 0 ? last : null;
  }

  /// Floors on a full page; only pages followed by another page are full.
  int get _searchFloorsPerPage {
    var floors = 0;
    for (final detail in _pages.values) {
      if (detail.page.hasNext && detail.posts.length > floors) {
        floors = detail.posts.length;
      }
    }
    return floors;
  }

  void _setSearchHeight(ThreadSearchSheetHeight height) {
    if (!(_searchHits.isNotEmpty && _searchSelected >= 0) && height == .mini) {
      height = .half;
    }
    if (height != _searchHeight) _update(() => _searchHeight = height);
  }

  void _scheduleThreadSearch() {
    _searchDebounce?.cancel();
    _searchScanner?.cancel();
    _searchDebounce = Timer(AppMotion.searchDebounce, () {
      if (!mounted) return;
      _refreshThreadSearch();
      if (_searchQuery.trim().isNotEmpty && mounted && _pages.isNotEmpty) {
        if (widget.exhibit) {
          unawaited(_searchExhibit());
        } else {
          _startThreadSearchScan();
        }
      }
    });
  }

  void _refreshThreadSearch() {
    final terms = searchTerms(_searchQuery);
    final floorJump = parseFloorJump(_searchQuery);
    final seen = <(int, ThreadSearchHitKind, int)>{};
    final hits = <ThreadSearchHit>[
      for (final detail in _pages.values)
        for (final hit in hitsInDetail(detail, terms))
          if (seen.add((hit.pid, hit.kind, hit.commentIndex))) hit,
    ]..sort((a, b) => a.floor.compareTo(b.floor));
    final jumpPost = floorJump == null
        ? null
        : _orderedPosts
              .where((post) => post.floorIsKnown && post.floor == floorJump)
              .firstOrNull;
    if (jumpPost != null) {
      hits.insert(
        0,
        ThreadSearchHit(
          pid: jumpPost.pid,
          floor: floorJump!,
          page: _pageForPost(jumpPost.pid) ?? 1,
          kind: .floorJump,
          author: jumpPost.author,
          timeRaw: jumpPost.timeRaw,
          source: searchablePostText(jumpPost) ?? '',
        ),
      );
    }
    _update(() {
      _searchHits = hits;
      if (_searchSelected >= hits.length) _searchSelected = -1;
    });
  }

  void _startThreadSearchScan() {
    _searchScanner?.cancel();
    final author = _authorUid;
    final scanner = ThreadSearchScanner(
      loadPage: (page, retry) => _readAs(
        author,
        page,
        refresh: retry,
        shouldContinue: () => mounted && _searchOpen,
      ),
      // 本地读页,不用替论坛限速。
      delay: widget.exhibit ? (_) async {} : Future<void>.delayed,
      onPageLoaded: (detail) {
        if (!mounted || !_searchOpen || detail.tid != widget.tid) return;
        _remember(detail);
        _refreshThreadSearch();
      },
    );
    _searchScanner = scanner;
    unawaited(
      scanner
          .start(
            landingPage: _lastPage,
            landingHasNext: _hasNext,
            landingHasPrevious: _firstPage > 1,
          )
          .then((_) {
            if (mounted && _searchOpen) _update(() {});
          }),
    );
  }

  void _moveThreadSearchSelection(int delta) {
    final next = (_searchSelected + delta).clamp(0, _searchHits.length - 1);
    if (next == _searchSelected) return;
    _selectThreadSearchHit(_searchHits[next]);
  }

  Future<void> _revealThreadSearchHit(ThreadSearchHit hit) async {
    if (!_pages.containsKey(hit.page)) {
      final detail = await _readAs(
        _authorUid,
        hit.page,
        shouldContinue: () => mounted && _searchOpen,
      );
      if (!mounted || !_searchOpen || detail.tid != widget.tid) return;
      _remember(detail);
    }
    if (!mounted || !_searchOpen) return;
    _update(() {
      _searchHeight = .half;
      _searchSelected = _searchHits.indexOf(hit);
      _focusTargetPid = hit.pid;
      _highlightPid = null;
      _focusDone = false;
      if (hit.kind == .comment && hit.commentId != null) {
        _commentHighlights[hit.pid] = hit.commentId!;
      }
      _expandToFocus(hit.pid);
      _rebuildReadIndex();
    });
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _locateFocusedPost();
  }

  void _retryThreadSearch() {
    final failed = _searchScanner?.progress.failedPage;
    if (failed == null) return;
    unawaited(
      _searchScanner!.retry(failed).then((_) {
        if (mounted && _searchOpen) _update(() {});
      }),
    );
  }

  void _returnToSearchOrigin() {
    final anchor = _searchReturn;
    if (anchor == null || !_scroll.hasClients) return;
    _scroll.jumpTo(
      anchor.offset.clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
    );
    _searchReturnTimer?.cancel();
    _update(() => _searchReturnVisible = false);
  }

  void _hideSearchReturn() {
    _searchReturnTimer?.cancel();
    if (_searchReturnVisible) _update(() => _searchReturnVisible = false);
  }

  void _selectThreadSearchHit(ThreadSearchHit hit) {
    if (hit.kind == .floorJump) {
      _closeThreadSearch();
      _update(() {
        _focusTargetPid = hit.pid;
        _highlightPid = null;
        _focusDone = false;
        _rebuildReadIndex();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _locateFocusedPost());
      return;
    }
    unawaited(_revealThreadSearchHit(hit));
  }

  bool _markedRead = false;
  bool _historyRecorded = false;
  // Positions live only in the file-backed index; a memory-only index (tests,
  // or before di.dart attaches the file) neither restores nor records them.
  bool get _acceptsResume =>
      !widget.exhibit &&
      widget.initialDetail == null &&
      (widget.debugResumePosition != null || threadReadIndex.persistent);
  bool get _recordsPositions => !widget.exhibit && threadReadIndex.persistent;
  String? _resumeGotoUrl;
  int? _previousRepliesAtOpen;
  ThreadReadPosition? _resumePosition;
  bool _quietResume = false;
  bool _quietLayingOut = false;
  ThreadDetail? _resumeLandingDetail;
  List<ThreadDetail> _resumePages = const [];
  String? _resumeTargetAuthor;
  String? _resumeTargetKey;
  bool _resumePlaced = false;
  double? _resumeRowRatio;
  int? _resumeAnchorPid;
  final _resumeMarkerKey = GlobalKey();
  bool _searchOpen = false;
  // The sheet stays mounted while it slides away after closing.
  bool _searchSheetLeaving = false;
  String _searchQuery = '';
  List<ThreadSearchHit> _searchHits = const [];
  int _searchSelected = -1;
  int? _searchPositionFloor;
  Timer? _searchDebounce;
  ThreadSearchScanner? _searchScanner;
  ThreadSearchSheetHeight _searchHeight = .input;
  ({int? pid, int floor, double offset})? _searchReturn;
  Timer? _searchReturnTimer;
  bool _searchReturnVisible = false;
  bool _searchHighlightClosing = false;
  late final _searchHighlightFade = AnimationController(
    vsync: this,
    duration: AppMotion.searchHighlightFade,
  );
  bool _focusDone = false;
  bool _composerOpen = false;
  bool _postActionOpen = false;
  UserBlockIndex get _blocks => widget.blockIndex ?? userBlockIndex;
  late final int _blockSourceEpoch;
  BlockedUserSource? get _activeBlockSource =>
      _blockSourceEpoch == _blocks.epoch ? widget.blockedSource : null;
  PostInteractionRepository get _interactions =>
      widget.interactions ?? postInteractionRepo;
  bool _blocked(Post post) => _blocks.isBlocked(post.authorUid);
  bool _isSourcePost(Post post) => post.pid == _activeBlockSource?.pid;
  Post? get _blockedSourcePost {
    final pid = _activeBlockSource?.pid;
    final post = _index.postsByPid[pid];
    return post != null && _blocked(post) ? post : null;
  }

  List<Post> _conversationReplies(int pid) {
    final replies = _index.repliesFor(pid);
    if (_blocks.blockedUids.isEmpty) return replies;
    return replies.where((p) => !_blocked(p) || _isSourcePost(p)).toList();
  }

  int _shownReplyCount = 0;
  bool _completeReplyCount = false;
  final _unlocking = <int>{};
  bool _forumPasswordOpen = false;
  ForumRepository get _repository => widget.repository ?? forumRepo;

  /// 正在读取的查看方式(进出只看楼主要读网络):控件先选中它,计数处显示等待
  ThreadViewMode? _pendingMode;

  /// 进入只看楼主前已读的楼层;退出时原样还原,不重新读取
  _ReadSnapshot? _beforeAuthor;

  /// 切换查看方式时只淡化/淡入评论区,首楼和标题不动
  late final _commentsFade = AnimationController(
    vsync: this,
    duration: AppMotion.fade,
    value: 1,
  );
  late final _commentsOpacity = CurvedAnimation(
    parent: _commentsFade,
    curve: Curves.linear,
  );
  Object? _error;
  Object? _tailError;
  Object? _beforeError;
  int _generation = 0;
  int _authorEpoch = 0;
  bool _sourceMayHaveChanged = false;
  bool _authReloadQueued = false;
  late bool _sessionLoggedIn;
  late String? _sessionUid;

  late bool _threaded = widget.initialThreaded ?? true;
  bool _preferencesApplied = false;
  bool _preferAuthor = false;
  late int? _focusTargetPid = _activeBlockSource?.pid ?? widget.focusPid;
  String? get _gotoUrl {
    final source = _activeBlockSource;
    if (source != null &&
        (widget.loadPage == null || widget.loadGoto != null)) {
      return _postLocationUrl(source.tid, source.pid);
    }
    return widget.gotoUrl ?? _resumeGotoUrl;
  }

  int? _highlightPid;
  bool _pauseHiddenAppend = false;
  Set<int> _pinnedRoots = const {};
  final _visibleReplies = <int, int>{};
  final _heldReplies = <int, ValueNotifier<bool>>{};
  int? _expandingRoot;
  final _revealingEntries = <String>{};
  late final _replyReveal =
      AnimationController(
        vsync: this,
        duration: AppMotion.revealDuration,
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed &&
            _revealingEntries.isNotEmpty) {
          _update(_revealingEntries.clear);
        }
      });
  late final _replyRevealCurve = CurvedAnimation(
    parent: _replyReveal,
    curve: AppMotion.revealCurve,
  );
  Iterable<Post> get _orderedPosts => _index.postsByPid.values;
  late ThreadConversationIndex _index = ThreadConversationIndex.build(
    tid: widget.tid,
    posts: const [],
  );
  @visibleForTesting
  ThreadConversationIndex get debugConversationIndex => _index;
  @visibleForTesting
  int get debugPreparedEntryCount => _entries.length;
  @visibleForTesting
  bool get debugPreparingEntries => _firstViewport != null;
  @visibleForTesting
  bool get debugSearchOpen => _searchOpen;
  @visibleForTesting
  String get debugSearchQuery => _searchQuery;
  @visibleForTesting
  List<ThreadSearchHit> get debugSearchHits => _searchHits;
  @visibleForTesting
  ThreadSearchProgress get debugSearchProgress =>
      _searchScanner?.progress ?? const ThreadSearchProgress(.idle);
  @visibleForTesting
  int? get debugPreviousReplies => _previousRepliesAtOpen;
  @visibleForTesting
  String? get debugOpeningAuthor => _openingAuthor;
  @visibleForTesting
  int? get debugDividerFloor => _dividerFloor;
  @visibleForTesting
  int debugHiddenNewReplies(Post root) => _hiddenNewReplies(root);
  @visibleForTesting
  void debugSelectThreadSearchHit(ThreadSearchHit hit) =>
      _selectThreadSearchHit(hit);

  void _update(VoidCallback change) => setState(change);

  bool get _grouped => _threaded && _authorUid == null;

  void _finishReplyReveal() {
    _revealingEntries.clear();
    _replyReveal.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gesture = Navigator.maybeOf(context)?.userGestureInProgressNotifier;
    if (_navigationGesture != gesture) {
      _navigationGesture?.removeListener(_navigationGestureChanged);
      _navigationGesture = gesture;
      gesture?.addListener(_navigationGestureChanged);
    }
    _navigationGestureChanged();
    final prefs = ReadingScope.maybeOf(context);
    if (!_preferencesApplied && (prefs?.ready ?? true)) {
      _preferencesApplied = true;
      final mode = prefs?.prefs.commentMode;
      if (widget.initialThreaded == null) {
        _threaded = mode != ThreadViewMode.floors;
        // 通知与跳楼入口必须保留目标楼层，不能被楼主筛选隐藏。
        _preferAuthor =
            mode == ThreadViewMode.author &&
            _gotoUrl == null &&
            _focusTargetPid == null &&
            widget.initialPage == 1;
        if (_loadedDetail != null && !_loading) {
          if (_firstRead case final firstRead? when !firstRead.layoutReported) {
            _restartFirstProjection();
          } else {
            _rebuildReadEntries();
          }
          if (_preferAuthor && _firstRead == null) {
            _preferAuthor = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _enterAuthorMode(null);
            });
          }
        }
      }
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _finishReplyReveal();
      if (_portalLanding && _landingArrival.isAnimating) {
        _landingArrival.value = 1;
      }
    }
    if (!_initialReadStarted) {
      _initialReadStarted = true;
      if (_acceptsResume) {
        unawaited(_startInitialRead());
      } else {
        _loadInitial(
          useGoto: true,
          deferColdStart:
              !_portalLanding &&
              widget.loadPage == null &&
              widget.loadGoto == null,
        );
      }
    }
  }

  Future<void> _startInitialRead() async {
    if (!mounted) return;
    final resumeEligible =
        _gotoUrl == null &&
        _focusTargetPid == null &&
        widget.initialPage <= 1 &&
        _activeBlockSource == null;
    if (resumeEligible && _acceptsResume) {
      final position =
          widget.debugResumePosition ?? threadReadIndex.positionOf(widget.tid);
      final sameStream =
          position != null &&
          position.pid != null &&
          ((position.stream == .thread && !_preferAuthor) ||
              (position.stream == .author && _preferAuthor));
      final authorToNormal =
          position != null && position.stream == .author && !_preferAuthor;
      final author = _preferAuthor ? await _resumeOwner() : null;
      if (!mounted) return;
      final crossAuthor =
          position != null &&
          position.pid != null &&
          position.stream == .thread &&
          _preferAuthor &&
          author != null;
      if (sameStream || crossAuthor) {
        _resumePosition = position;
        _quietResume = true;
        _resumeAnchorPid = position.pid;
        if (_preferAuthor && author != null) {
          _resumeTargetAuthor = author;
          _authorUid = author;
          _openingAuthor ??= author;
          _threaded = false;
          _preferAuthor = false;
        }
        final landingPage = _resumeLandingDetail?.page.current ?? position.page;
        if (!authorToNormal &&
            landingPage >= 2 &&
            landingPage <= 10 &&
            _resumePages.isEmpty) {
          _resumePages = await _readResumePrefix(landingPage);
          if (!mounted) return;
          if (_resumePages.isEmpty) return;
        }
        if (authorToNormal) {
          final pid = position.pid;
          if (pid == null) return;
          _focusTargetPid = pid;
          final floor = position.floor;
          final estimatedPage = floor == null ? null : (floor - 1) ~/ 30 + 1;
          // A nearby author hit can be assembled from the ordinary stream.
          // Far targets keep the source's precise findpost landing.
          if (estimatedPage != null && estimatedPage <= 10) {
            _resumePages = await _readResumePrefix(estimatedPage);
            if (!mounted || _resumePages.isEmpty) return;
          } else if (widget.loadPage == null || widget.loadGoto != null) {
            _resumeGotoUrl = _postLocationUrl(widget.tid, pid);
          }
        } else if (position.stream == .thread && crossAuthor) {
          final landing = await _resolveAuthorLanding(position, author);
          if (!mounted) return;
          _resumeLandingDetail = landing.detail;
          _resumePages = landing.pages;
          _resumeTargetAuthor = author;
          _authorUid = author;
          _openingAuthor ??= author;
          _threaded = false;
          _preferAuthor = false;
          // No owner post after the record: land at the end of the last one.
          final ownerPost = landing.post ?? landing.detail.posts.lastOrNull;
          if (ownerPost != null) {
            _resumePosition = ThreadReadPosition(
              stream: .author,
              pid: ownerPost.pid,
              floor: ownerPost.floorIsKnown ? ownerPost.floor : null,
              page: landing.detail.page.current,
              ratio: landing.end ? 1 : 0,
              at: position.at,
            );
            _focusTargetPid = ownerPost.pid;
            _resumeAnchorPid = ownerPost.pid;
          } else {
            _resumePosition = null;
          }
        } else {
          _focusTargetPid = position.pid;
        }
      }
    }
    if (!mounted) return;
    await _loadInitial(
      useGoto: true,
      page:
          _resumeLandingDetail?.page.current ??
          (_resumeGotoUrl == null ? _resumePosition?.page : null),
      deferColdStart:
          !_portalLanding && widget.loadPage == null && widget.loadGoto == null,
    );
  }

  Future<String?> _resumeOwner() async {
    if (_openingAuthor != null) return _openingAuthor;
    final first = await _readAs(
      null,
      1,
      shouldContinue: () => mounted && _pages.isEmpty,
    );
    return first.posts.where(postIsOpening).firstOrNull?.authorUid;
  }

  Future<
    ({ThreadDetail detail, Post? post, bool end, List<ThreadDetail> pages})
  >
  _resolveAuthorLanding(ThreadReadPosition position, String owner) async {
    ThreadDetail last;
    Post? landing;
    final details = <ThreadDetail>[];
    var previousWasNetwork = false;
    for (var page = 1; ; page++) {
      if (!mounted) throw const ThreadReadCancelled();
      final cached = widget.loadPage == null
          ? _repository.cachedThreadPage(widget.tid, page)
          : null;
      if (cached != null) {
        last = cached;
        previousWasNetwork = false;
      } else {
        if (previousWasNetwork) {
          await Future<void>.delayed(ChhClient.defaultThreadRequestInterval);
          if (!mounted) throw const ThreadReadCancelled();
        }
        last = await _readAs(owner, page, shouldContinue: () => mounted);
        previousWasNetwork = true;
      }
      details.add(last);
      if (last.page.current != page) break;
      final floor = position.floor;
      landing = last.posts
          .where(
            (post) => floor == null
                ? post.pid == position.pid
                : post.floorIsKnown && post.floor >= floor,
          )
          .firstOrNull;
      if (landing != null || !last.page.hasNext) break;
    }
    return (detail: last, post: landing, end: landing == null, pages: details);
  }

  Future<List<ThreadDetail>> _readResumePrefix(int landingPage) async {
    final owner = _resumeTargetAuthor;
    final details = <ThreadDetail>[];
    var previousWasNetwork = false;
    for (var page = 1; page <= landingPage; page++) {
      final cached = widget.loadPage == null
          ? _repository.cachedThreadPage(widget.tid, page)
          : null;
      if (cached != null) {
        details.add(cached);
        previousWasNetwork = false;
        continue;
      }
      if (previousWasNetwork) {
        await Future<void>.delayed(ChhClient.defaultThreadRequestInterval);
        if (!mounted || _pages.isNotEmpty) return const [];
      }
      details.add(
        await _readAs(
          owner,
          page,
          shouldContinue: () => mounted && _pages.isEmpty,
        ),
      );
      previousWasNetwork = true;
    }
    return details;
  }

  /// 跳楼落地页之前的第 1..landingPage-1 页；缓存命中立即用，网络读取之间
  /// 按站点间隔排队。读不到任何一页就返回 null，退回只用落地页。
  Future<List<ThreadDetail>?> _readPagesBefore(
    int landingPage,
    bool Function() active, {
    required bool afterNetwork,
  }) async {
    var abandoned = false;
    bool wanted() => active() && !abandoned;
    Future<List<ThreadDetail>?> read() async {
      final details = <ThreadDetail>[];
      var previousWasNetwork = afterNetwork;
      for (var page = 1; page < landingPage; page++) {
        final cached = widget.loadPage == null
            ? _repository.cachedThreadPage(widget.tid, page)
            : null;
        if (cached != null) {
          details.add(cached);
          previousWasNetwork = false;
          continue;
        }
        if (previousWasNetwork) {
          await Future<void>.delayed(ChhClient.defaultThreadRequestInterval);
          if (!wanted()) return null;
        }
        details.add(await _readAs(null, page, shouldContinue: wanted));
        if (!wanted()) return null;
        previousWasNetwork = true;
      }
      return details;
    }

    try {
      // 网络卡住时不让通知一直停在加载态
      return await read().timeout(_prefixBudget);
    } on ThreadReadCancelled {
      return null;
    } catch (error) {
      abandoned = true;
      AppLog.w('FOCUS', '补读前文失败，只用落地页: $error');
      return null;
    }
  }

  static const _prefixBudget = Duration(seconds: 8);

  bool _initialReadStarted = false;

  String? _replyToAuthor(Post post) {
    if (!_grouped) return null;
    final resolution = _index.resolutionFor(post.pid);
    final target = resolution?.directTarget;
    if (resolution == null ||
        !resolution.isGroupedReply ||
        target == null ||
        target.tid != widget.tid ||
        target.pid == resolution.rootPid) {
      return null;
    }
    if (_blocks.isBlocked(_index.postsByPid[target.pid]?.authorUid)) {
      return '已屏蔽用户';
    }
    final author = _index.postsByPid[target.pid]?.author.trim();
    return author == null || author.isEmpty ? null : author;
  }

  ({ThreadConversationIndex index, Map<int, int> postPages}) _buildReadIndex() {
    final keys = _pages.keys.toList()..sort();
    final postPages = <int, int>{};
    final orderedPosts = <Post>[];
    for (final page in keys) {
      for (final post in _pages[page]!.posts) {
        if (!postPages.containsKey(post.pid)) {
          postPages[post.pid] = page;
          orderedPosts.add(post);
        }
      }
    }
    final complete =
        _authorUid == null &&
        !_sourceMayHaveChanged &&
        keys.firstOrNull == 1 &&
        keys.last == keys.length &&
        !_pages[keys.last]!.page.hasNext;
    return (
      postPages: postPages,
      index: ThreadConversationIndex.build(
        tid: widget.tid,
        posts: orderedPosts,
        sourceComplete: complete,
        pinnedRootPids: _pinnedRoots,
      ),
    );
  }

  void _applyReadIndex(
    ({ThreadConversationIndex index, Map<int, int> postPages}) snapshot,
  ) {
    _firstViewport = null;
    _index = snapshot.index;
    _singleReadPage = null;
    _postPages = snapshot.postPages;
    _openingPost = _orderedPosts.where(postIsOpening).firstOrNull;
    _shownReplyCount = _orderedPosts
        .where((post) => !postIsOpening(post) && !_blocked(post))
        .length;
    _completeReplyCount = _index.sourceComplete && !_orderedPosts.any(_blocked);
    _pinnedRoots = {..._pinnedRoots, ..._index.roots.map((p) => p.pid)};
  }

  int? _pageForPost(int pid) => _singleReadPage == null
      ? _postPages[pid]
      : _index.postsByPid.containsKey(pid)
      ? _singleReadPage
      : null;

  void _rebuildReadIndex() {
    _applyReadIndex(_buildReadIndex());
    _rebuildReadEntries();
  }

  /// Runs [change] without moving the row the reader is on when it adds or
  /// removes rows above that row (a floor's reply group arriving with a later
  /// page, say).
  void _keepingReadingAnchor(
    ({String key, double y})? anchor,
    VoidCallback change,
  ) {
    final before = anchor == null ? null : _entryIndices[anchor.key];
    change();
    if (anchor != null &&
        before != null &&
        _scroll.hasClients &&
        before != _entryIndices[anchor.key]) {
      _retainReadingAnchor(anchor);
    }
  }

  // 展开数量变化只更新展示投影，已加载楼层和引用归组快照保持不变。
  void _rebuildReadEntries() {
    _firstViewport = null;
    _applyReadEntries(_projectReadEntries());
  }

  Iterable<_ThreadReadEntry> _projectReadEntries() sync* {
    final ordered = _orderedPosts;
    var commentsStarted = false;
    var newReplyDividerShown = false;
    final dividerFloor = _dividerFloor;
    for (final post in _grouped ? _index.roots : ordered) {
      if (!newReplyDividerShown &&
          !postIsOpening(post) &&
          dividerFloor != null &&
          post.floorIsKnown &&
          post.floor > dividerFloor) {
        yield _ThreadReadEntry.divider(post);
        newReplyDividerShown = true;
      }
      if (!postIsOpening(post) && !commentsStarted) {
        commentsStarted = true;
        yield _ThreadReadEntry(post, _ThreadEntryKind.commentsHeading);
      }
      final replies = _grouped
          ? _conversationReplies(post.pid)
          : const <Post>[];
      if (_blocked(post)) {
        if (!postIsOpening(post) &&
            (_isSourcePost(post) || (_grouped && replies.isNotEmpty))) {
          yield _ThreadReadEntry(post, _ThreadEntryKind.blocked);
        }
      } else {
        yield* _projectPostEntries(post);
      }
      if (_grouped && !postIsOpening(post)) {
        final visible = (_visibleReplies[post.pid] ?? 0).clamp(
          0,
          replies.length,
        );
        for (var i = 0; i < visible; i++) {
          final reply = replies[i];
          if (_blocked(reply)) {
            yield _ThreadReadEntry(
              reply,
              _ThreadEntryKind.blocked,
              nested: true,
            );
          } else {
            yield* _projectPostEntries(reply, nested: true);
          }
        }
        // Source pages contain mixed conversations, so the source-wide total
        // must never be advertised as this root's remaining reply count.
        if (replies.isNotEmpty || _visibleReplies.containsKey(post.pid)) {
          yield _ThreadReadEntry(post, _ThreadEntryKind.replies);
        }
      }
    }
    // 查看方式切换在评论区标题上;只有首楼(例如只看楼主时)也必须给出标题,
    // 否则用户无法切回评论或原楼层
    if (!commentsStarted && ordered.isNotEmpty) {
      yield _ThreadReadEntry(ordered.last, _ThreadEntryKind.commentsHeading);
    }
  }

  int? get _dividerFloor {
    final previous = _previousRepliesAtOpen;
    final count = _replyCount;
    if (previous == null || count == null || count <= previous) return null;
    return previous + 1;
  }

  int _hiddenNewReplies(Post root) {
    final threshold = _dividerFloor;
    if (threshold == null) return 0;
    final replies = _conversationReplies(root.pid);
    final visible = (_visibleReplies[root.pid] ?? 0).clamp(0, replies.length);
    return replies
        .skip(visible)
        .where(
          (post) =>
              !_blocked(post) && post.floorIsKnown && post.floor > threshold,
        )
        .length;
  }

  void _applyReadEntries(Iterable<_ThreadReadEntry> entries) {
    _entries
      ..clear()
      ..addAll(entries);
    _entryIndices.clear();
    for (var i = 0; i < _entries.length; i++) {
      _entryIndices[_entries[i].key] = i + 1;
    }
    _rebuildProgressIndex();
    if (_centerEntryKey != null &&
        !_entryIndices.containsKey(_centerEntryKey)) {
      _centerEntryKey = null;
      if (_scroll.hasClients) _scroll.position.correctPixels(0);
    }
  }

  bool _prepareNextEntry() {
    final viewport = _firstViewport;
    if (viewport == null || !viewport.moveNext()) {
      _firstViewport = null;
      return false;
    }
    final entry = viewport.current;
    _entries.add(entry);
    _entryIndices[entry.key] = _entries.length;
    return true;
  }

  _ThreadReadEntry? _entryAt(int index) {
    while (index > _entries.length && _prepareNextEntry()) {}
    return index <= _entries.length ? _entries[index - 1] : null;
  }

  void _rebuildProgressIndex() {
    _entryProgress.clear();
    final total = _readingTotalPosts;
    if (total == null || total <= 0) return;
    final counts = <int, int>{};
    for (final entry in _entries) {
      if (!entry.nested &&
          entry.kind != _ThreadEntryKind.commentsHeading &&
          entry.kind != _ThreadEntryKind.replies) {
        counts.update(entry.post.pid, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final offsets = <int, int>{};
    var rootFloor = 0;
    for (final entry in _entries) {
      final post = entry.post;
      if (!post.floorIsKnown) continue;
      if (entry.nested || entry.kind == _ThreadEntryKind.replies) {
        // A later quoted floor stays at its root's position in comment mode.
        _entryProgress[entry.key] = (start: rootFloor / total, span: 0);
      } else if (entry.kind == _ThreadEntryKind.commentsHeading) {
        _entryProgress[entry.key] = (
          start: (post.floor - (postIsOpening(post) ? 0 : 1)) / total,
          span: 0,
        );
      } else {
        rootFloor = post.floor;
        final count = counts[post.pid]!;
        final offset = offsets[post.pid] ?? 0;
        offsets[post.pid] = offset + 1;
        _entryProgress[entry.key] = (
          start: (post.floor - 1 + offset / count) / total,
          span: 1 / count / total,
        );
      }
    }
  }

  void _syncReadingProgress(double top) {
    final position = _scroll.position;
    _chrome.progressVisible.value =
        position.extentBefore > position.viewportDimension;
    final total = _readingTotalPosts;
    final last = _orderedPosts.lastOrNull;
    if (_entryProgress.isEmpty) {
      _readingProgress.value = 0;
      return;
    }
    if (total != null &&
        _authorUid == null &&
        !_hasNext &&
        _pages.isNotEmpty &&
        !_pages[_lastPage]!.page.hasNext &&
        position.extentBefore > 0 &&
        position.extentAfter <= 1 &&
        last != null &&
        last.floorIsKnown &&
        last.floor >= total) {
      _readingProgress.value = 1;
      return;
    }
    if (_scroll.position.pixels <= _scroll.position.minScrollExtent &&
        _centerEntryKey == null &&
        _pages.containsKey(1)) {
      _readingProgress.value = 0;
      return;
    }
    for (final row in _mountedReadingRows()) {
      if (row.height <= 0 || row.y + row.height <= top) continue;
      final progress = _entryProgress[row.key];
      if (progress == null) continue;
      final fraction = ((top - row.y) / row.height).clamp(0.0, 1.0);
      // Stale counts or floor gaps cannot claim completion before the real end.
      _readingProgress.value = (progress.start + progress.span * fraction)
          .clamp(0.0, .999);
      return;
    }
  }

  Iterable<_ThreadReadEntry> _projectPostEntries(
    Post post, {
    bool nested = false,
  }) sync* {
    post = projectBlockedPost(
      post,
      tid: widget.tid,
      knownPosts: _index.postsByPid,
      isBlocked: _blocks.isBlocked,
    );
    final reference = _index.directTargetFor(post.pid);
    final referenceTarget = reference == null
        ? null
        : reference.tid == widget.tid
        ? _index.postsByPid[reference.pid]
        : null;
    final blockedReference =
        reference != null &&
        _blocks.isBlocked(_index.postsByPid[reference.pid]?.authorUid);
    final preserveReference =
        reference != null && referenceTarget == null && !blockedReference;
    final hideQuotes = !postIsOpening(post)
        ? _grouped
              ? !preserveReference
              : reference != null &&
                    (referenceTarget != null || blockedReference)
        : false;
    final blocks = post.content;
    final images = blocks
        .whereType<ImageBlock>()
        .map((b) => b.url)
        .toList(growable: false);
    final smallReply =
        !postIsOpening(post) && images.length <= 3 && blocks.length <= 12;
    // Only inspect short candidates here. Long runs are grouped once below.
    final smallSegments = post.lock == null && smallReply && images.length >= 2
        ? groupPostImages(blocks)
        : null;
    final shortImageGroup =
        smallSegments?.any((segment) => segment.imageStack != null) ?? false;
    if (post.lock != null || (smallReply && !shortImageGroup)) {
      yield _ThreadReadEntry(post, _ThreadEntryKind.whole, nested: nested);
      return;
    }
    final gallery = List<String>.unmodifiable(images);
    yield _ThreadReadEntry(post, _ThreadEntryKind.header, nested: nested);
    var firstContent = true;
    for (final segment in smallSegments ?? groupPostImages(blocks)) {
      final block = segment.block;
      if (hideQuotes && block is QuoteBlock && !block.isNotice) continue;
      final group = segment.imageStack;
      yield _ThreadReadEntry(
        post,
        group == null ? _ThreadEntryKind.block : _ThreadEntryKind.imageStack,
        block: block,
        imageStack: group,
        siteLinks: segment.siteLinks,
        linksGrouped: segment.linksGrouped,
        linkGroupStart: segment.linkGroupStart,
        linkGroupEnd: segment.linkGroupEnd,
        firstContent: firstContent,
        blockIndex: segment.blockIndex,
        gallery: gallery,
        imageIndex: segment.galleryIndex,
        nested: nested,
      );
      firstContent = false;
    }
    yield _ThreadReadEntry(post, _ThreadEntryKind.footer, nested: nested);
  }

  int get _firstPage => _pages.keys.reduce((a, b) => a < b ? a : b);
  int get _lastPage => _pages.keys.reduce((a, b) => a > b ? a : b);

  @override
  void initState() {
    super.initState();
    if (widget.exhibit) {
      museumExhibitsOpen++;
      _exhibitRevision = museumStore[widget.tid]?.revision;
      museumStore.addListener(_exhibitChanged);
    }
    // Create tickers while the element is active, including early load failures.
    _commentsFade;
    _commentsOpacity;
    _replyReveal;
    _replyRevealCurve;
    _focusHighlight;
    if (_portalLanding) _landingArrival;
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_handleScroll);
    _sessionLoggedIn = chhSession.loggedIn;
    _sessionUid = chhSession.badges.uid;
    chhSession.addListener(_sessionChanged);
    _blockSourceEpoch = _blocks.epoch;
    _blocks.addListener(_blocksChanged);
  }

  int? _exhibitRevision;

  /// 补存换了清单:原地重读,屏幕顶上那一楼不动。
  void _exhibitChanged() {
    final revision = museumStore[widget.tid]?.revision;
    if (revision == null || revision == _exhibitRevision) return;
    _exhibitRevision = revision;
    unawaited(_reloadExhibit());
  }

  Future<void> _reloadExhibit() async {
    if (_pages.isEmpty) return _loadInitial(refresh: true);
    final generation = ++_generation;
    _beforeLoad = null;
    _updateCheck = null;
    _prefetching = false;
    // 顶上那一行往前的各楼,近的在前:那一楼没了就停在它前面最近的一楼。
    final top = _scroll.hasClients ? _readingAnchor() : null;
    final topIndex = top == null ? null : _entryIndices[top.key];
    final before = [
      if (topIndex != null)
        for (var i = topIndex - 1; i >= 0; i--) _entries[i].post.pid,
    ];
    final lastPage = _lastPage;
    final pages = <ThreadDetail>[];
    var found = before.isEmpty;
    try {
      for (var page = 1; ; page++) {
        final detail = await _read(page);
        if (!mounted || generation != _generation) return;
        pages.add(detail);
        final had = found;
        found = found || detail.posts.any((post) => post.pid == before.first);
        // 读到那一楼再多读一页,下面才有内容垫着。
        if (!detail.page.hasNext || (had && page >= lastPage)) break;
      }
    } catch (error) {
      AppLog.w('MUSEUM', '补存后重读失败 ${error.runtimeType}');
      if (pages.isEmpty || !mounted || generation != _generation) return;
    }
    // 读页的工夫可能又滚过了,位置现取。
    final anchor = _scroll.hasClients ? _readingAnchor() : null;
    final atTop =
        !_scroll.hasClients ||
        _scroll.offset <= _scroll.position.minScrollExtent + 1;
    _update(() {
      _pages.clear();
      _loadedDetail = null;
      _readingTotalPosts = null;
      _replyCountSequence = null;
      _verifiedReplyCount = null;
      _loading = false;
      _tailError = null;
      _beforeError = null;
      _rememberPages(pages);
      _verifyReplyCount();
      _hasNext = pages.last.page.hasNext;
      if (atTop || anchor == null) return;
      if (_entryIndices.containsKey(anchor.key)) {
        _retainReadingAnchor(anchor);
        return;
      }
      // 那一行换了样子(屏蔽的楼恢复了原文之类):停到同一楼或前面最近的一楼。
      for (final pid in before) {
        final entry = _entries.where((e) => e.post.pid == pid).firstOrNull;
        if (entry == null) continue;
        _retainReadingAnchor((
          key: entry.key,
          y: MediaQuery.paddingOf(context).top + NavOverlay.barHeight,
        ));
        return;
      }
    });
  }

  void _sessionChanged() {
    final loggedIn = chhSession.loggedIn;
    final uid = chhSession.badges.uid;
    final changed =
        loggedIn != _sessionLoggedIn ||
        (_sessionUid != null && uid != null && uid != _sessionUid);
    _sessionLoggedIn = loggedIn;
    _sessionUid = loggedIn ? (uid ?? _sessionUid) : null;
    if (!changed || !mounted) return;
    _generation++;
    _beforeLoad = null;
    _updateCheck = null;
    _prefetching = false;
    _authorEpoch++;
    _update(() {
      _clearFirstRead();
      _pages.clear();
      _pinnedRoots = const {};
      _visibleReplies.clear();
      _finishReplyReveal();
      _expandingRoot = null;
      _loadedDetail = null;
      _replyCountSequence = null;
      _verifiedReplyCount = null;
      _readingTotalPosts = null;
      _openingAuthor = null;
      _authorUid = null;
      _pendingMode = null;
      _beforeAuthor = null;
      _commentsFade.value = 1;
      _hasNext = false;
      _error = null;
      _tailError = null;
      _beforeError = null;
      _loading = true;
      _rebuildReadIndex();
    });
    if (_authReloadQueued) return;
    _authReloadQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _authReloadQueued = false;
      if (mounted) _loadInitial(useGoto: _gotoUrl != null, refresh: true);
    });
  }

  void _handleScroll() {
    if (_scroll.hasClients) {
      final collapsed = _scroll.offset >= _titleAt;
      final position = _scroll.position;
      if (_collapsedTitle.value != collapsed) _collapsedTitle.value = collapsed;
      _navOffset.value = position.pixels - position.minScrollExtent;
      _syncInComments();
      _scheduleReadingGeometry();
      if (_searchReturnVisible) _hideSearchReturn();
    }
    _considerAppend();
  }

  void _trackReadingBar(ScrollNotification notification) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (notification is ScrollStartNotification) {
      final details = notification.dragDetails;
      _barReleasedToBallistic = false;
      _barDragVelocity = details == null
          ? null
          : VelocityTracker.withKind(details.kind ?? PointerDeviceKind.touch);
      if (details?.sourceTimeStamp case final time?) {
        _barDragVelocity!.addPosition(time, details!.localPosition);
      }
      _barProgress.stop();
      return;
    }

    final metrics = notification.metrics;
    final atEdge = metrics.extentAfter <= 1 || metrics.extentBefore <= 0;
    if (notification is ScrollUpdateNotification) {
      final details = notification.dragDetails;
      if (details?.sourceTimeStamp case final time?) {
        _barDragVelocity?.addPosition(time, details!.localPosition);
      }
      if (atEdge) {
        _barProgress.show(reduced: reduced);
      } else if (!_springing && details == null && _barDragVelocity != null) {
        // The drag hands off on the first ballistic update. Remaining inertia
        // must not keep dragging the bar after it has started to settle.
        _barReleasedToBallistic = true;
        _barProgress.settle(
          velocity: -_barDragVelocity!.getVelocity().pixelsPerSecond.dy,
          reduced: reduced,
        );
        _barDragVelocity = null;
      } else if (!_springing && !_barReleasedToBallistic) {
        _barProgress.drag(notification.scrollDelta ?? 0, reduced: reduced);
      }
    } else if (notification is ScrollEndNotification) {
      if (atEdge) {
        _barProgress.show(reduced: reduced);
      } else if (!_barReleasedToBallistic) {
        _barProgress.settle(
          velocity: -(notification.dragDetails?.primaryVelocity ?? 0),
          reduced: reduced,
        );
      }
      _barReleasedToBallistic = false;
      _barDragVelocity = null;
    }
  }

  // 评论区标题被滚到顶栏下方即算进入评论区;标题已被回收时保持上一次的判断
  void _syncInComments() {
    final at = _commentsAt;
    if (at == null) return;
    // 内容不够长时标题到不了顶栏;滚到页面底部也算进入评论区
    final position = _scroll.position;
    final atEnd =
        position.extentBefore > 0 &&
        position.pixels >= position.maxScrollExtent - 1;
    final inside =
        _scroll.offset >= at - ThreadPageTokens.commentHeadingGap - 1 || atEnd;
    if (_inComments.value != inside) _inComments.value = inside;
  }

  bool _geometryScheduled = false;
  void _scheduleReadingGeometry() {
    if (_geometryScheduled) return;
    _geometryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _geometryScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final barBottom =
          MediaQuery.paddingOf(context).top + NavOverlay.barHeight;
      final title = _titleKey.currentContext?.findRenderObject() as RenderBox?;
      if (title != null && title.attached && title.hasSize) {
        _titleAt =
            _scroll.offset +
            title.localToGlobal(Offset(0, title.size.height)).dy -
            barBottom;
      }
      final comments =
          _commentsKey.currentContext?.findRenderObject() as RenderBox?;
      if (comments != null && comments.attached && comments.hasSize) {
        _commentsAt =
            _scroll.offset + comments.localToGlobal(Offset.zero).dy - barBottom;
      }
      _collapsedTitle.value = _scroll.offset >= _titleAt;
      _syncReadingProgress(barBottom);
      _syncInComments();
      _rememberReadingPosition();
    });
  }

  void _rememberReadingPosition() {
    if (!_recordsPositions) return;
    if (!_scroll.hasClients ||
        _entries.isEmpty ||
        _pages.isEmpty ||
        _loading ||
        _firstRead != null) {
      return;
    }
    final position = _scroll.position;
    final top = MediaQuery.paddingOf(context).top + NavOverlay.barHeight;
    if (_firstPage <= 1 &&
        position.extentBefore < position.viewportDimension * .75) {
      _schedulePositionSave(pid: null, floor: null, page: 1, ratio: 0);
      return;
    }
    for (final row in _mountedReadingRows()) {
      if (row.height <= 0 || row.y + row.height <= top) continue;
      final index = _entryIndices[row.key];
      if (index == null) continue;
      final entry = _entries[index - 1];
      if (entry.kind == _ThreadEntryKind.commentsHeading ||
          entry.kind == _ThreadEntryKind.replies ||
          entry.kind == _ThreadEntryKind.newReplyDivider ||
          entry.kind == _ThreadEntryKind.newReplyDivider) {
        continue;
      }
      final progress = _entryProgress[row.key];
      if (progress == null) continue;
      final ratio = ((top - row.y) / row.height).clamp(0.0, 1.0);
      final page = _pageForPost(entry.post.pid);
      if (page == null) continue;
      _schedulePositionSave(
        pid: entry.post.pid,
        floor: entry.post.floorIsKnown ? entry.post.floor : null,
        page: page,
        ratio: progress.start + progress.span * ratio,
      );
      return;
    }
  }

  void _schedulePositionSave({
    required int? pid,
    required int? floor,
    required int page,
    required double ratio,
  }) {
    final stream = _authorUid == null
        ? ThreadReadPositionStream.thread
        : ThreadReadPositionStream.author;
    threadReadIndex.markPosition(
      widget.tid,
      stream,
      pid: pid,
      floor: floor,
      page: page,
      ratio: ratio.clamp(0, 1),
    );
  }

  double? _commentsAt;

  int _scrollGeneration = 0;

  Future<void> _springScrollTo(double target) async {
    if (!_scroll.hasClients) return;
    final generation = ++_scrollGeneration;
    _springing = true;
    await AppMotion.scrollTo(
      _scroll.position,
      target,
      reduced: MediaQuery.disableAnimationsOf(context),
    );
    if (mounted && generation == _scrollGeneration) _springing = false;
  }

  void _stopSpring() {
    if (!_springing || !_scroll.hasClients) return;
    _scrollGeneration++;
    _springing = false;
    _scroll.jumpTo(_scroll.offset);
  }

  Future<void> _backToTop() async {
    if (!_scroll.hasClients) return;
    if (_centerEntryKey == null) return _springScrollTo(0);
    _stopSpring();
    final generation = ++_scrollGeneration;
    _springing = true;
    final reduced = MediaQuery.disableAnimationsOf(context);
    _update(() {
      _centerEntryKey = null;
      _titleAt = 140;
      _commentsAt = null;
      // Rebase at the known first row instead of guessing a negative extent.
      _scroll.position.correctPixels(
        reduced ? 0 : _scroll.position.viewportDimension,
      );
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || generation != _scrollGeneration) return;
    await _springScrollTo(0);
  }

  /// 未挂载的评论标题直接成为惰性视口的锚点，只构建目标前一屏。
  Future<void> _showComments() async {
    if (!_scroll.hasClients) return;
    final barBottom = MediaQuery.paddingOf(context).top + NavOverlay.barHeight;
    if (_commentsKey.currentContext == null) {
      if (!_entryIndices.containsKey(_ThreadReadEntry.headingKey)) return;
      _stopSpring();
      _scroll.jumpTo(_scroll.offset);
      final generation = ++_scrollGeneration;
      _springing = true;
      final reduced = MediaQuery.disableAnimationsOf(context);
      final target = -barBottom - ThreadPageTokens.commentHeadingGap;
      _update(() {
        _centerEntryKey = _ThreadReadEntry.headingKey;
        _titleAt = double.negativeInfinity;
        _commentsAt = -barBottom;
        _scroll.position.correctPixels(
          reduced ? target : target - _scroll.position.viewportDimension,
        );
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _scrollGeneration) return;
      await _springScrollTo(target);
      return;
    }
    final box = _commentsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final delta =
        box.localToGlobal(Offset.zero).dy -
        barBottom -
        ThreadPageTokens.commentHeadingGap;
    final position = _scroll.position;
    await _springScrollTo(
      (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  ThreadViewMode get _viewMode => _authorUid != null
      ? ThreadViewMode.author
      : _threaded
      ? ThreadViewMode.threaded
      : ThreadViewMode.floors;

  /// 控件上显示的方式:读取中的目标优先
  ThreadViewMode get _shownMode => _pendingMode ?? _viewMode;

  /// 三种查看方式互斥。切换时评论区标题停在屏幕原处,只替换它下方的评论;
  /// 新的选择会取消尚未完成的读取
  Future<void> _setViewMode(ThreadViewMode mode) async {
    _preferencesApplied = true;
    if (mode == _shownMode) return;
    _preferAuthor = false;
    _finishFirstReadForInteraction();
    final anchor = _headingDy();
    if (_pendingMode != null) {
      _authorEpoch++;
      _update(() => _pendingMode = null);
      if (mode == _viewMode) {
        _fadeComments(to: 1);
        _rememberViewMode(mode);
        return;
      }
    }
    if (mode == ThreadViewMode.author) {
      await _enterAuthorMode(anchor);
    } else if (_authorUid != null) {
      await _leaveAuthorMode(mode == ThreadViewMode.threaded, anchor);
    } else {
      _regroup(mode == ThreadViewMode.threaded);
      _settleAfterSwitch(anchor);
    }
    if (mounted && _pendingMode == null && _viewMode == mode) {
      _rememberViewMode(mode);
    }
  }

  void _rememberViewMode(ThreadViewMode mode) {
    final prefs = ReadingScope.maybeOf(context);
    if (prefs != null) prefs.set(prefs.prefs.copyWith(commentMode: mode));
  }

  /// 评论 ⇄ 原楼层:只对已读楼层重新排列,不读网络
  void _regroup(bool threaded) {
    _update(() {
      _beforeLoad = null;
      _threaded = threaded;
      _pinnedRoots = const {};
      _visibleReplies.clear();
      _finishReplyReveal();
      _expandingRoot = null;
      _pauseHiddenAppend = false;
      _rebuildReadIndex();
    });
  }

  /// 进入只看楼主:控件先选中并淡化当前评论,读到楼主的楼层后再替换;
  /// 失败退回原方式,已读内容原样保留
  Future<void> _enterAuthorMode(double? anchor) async {
    final epoch = ++_authorEpoch;
    // 丢弃进行中的翻页,旧方式的回包不能混进新内容
    _generation++;
    _beforeLoad = null;
    _updateCheck = null;
    _failedUpdatePage = null;
    _prefetching = false;
    _update(() {
      _pendingMode = ThreadViewMode.author;
      _loading = false;
    });
    _fadeComments(to: CommentModeTokens.pendingOpacity);
    try {
      // 通知可能落在中段,只取首屏确认楼主,不把当前回复作者当作楼主
      final owner =
          _openingAuthor ??
          await _lookupOpeningAuthor(() => mounted && epoch == _authorEpoch);
      if (!mounted || epoch != _authorEpoch) return;
      if (owner == null) throw StateError('opening author unknown');
      final detail = await _readAs(
        owner,
        1,
        shouldContinue: () => mounted && epoch == _authorEpoch,
      );
      if (!mounted || epoch != _authorEpoch) return;
      final snapshot = _ReadSnapshot(Map.of(_pages), _hasNext, _loadedDetail);
      _update(() {
        _beforeAuthor = snapshot;
        _authorUid = owner;
        _threaded = false;
        _pendingMode = null;
        _resetPages(detail);
      });
      _settleAfterSwitch(anchor);
    } catch (_) {
      if (!mounted || epoch != _authorEpoch) return;
      _update(() => _pendingMode = null);
      _fadeComments(to: 1);
      AppToast.show(context, '暂时无法读取楼主的楼层，请稍后重试');
    }
  }

  Future<String?> _lookupOpeningAuthor(bool Function() shouldContinue) async {
    final first = await _readAs(null, 1, shouldContinue: shouldContinue);
    return _openingAuthor ??= first.posts
        .where((p) => postIsOpening(p))
        .firstOrNull
        ?.authorUid;
  }

  /// 退出只看楼主:优先还原进入前已读的楼层;没有可还原的内容时重新读第 1 页
  Future<void> _leaveAuthorMode(bool threaded, double? anchor) async {
    final snapshot = _beforeAuthor;
    final epoch = ++_authorEpoch;
    _generation++;
    _beforeLoad = null;
    _updateCheck = null;
    _failedUpdatePage = null;
    _prefetching = false;
    if (snapshot != null) {
      _update(() {
        _authorUid = null;
        _beforeAuthor = null;
        _restorePages(snapshot);
      });
      _regroup(threaded);
      _settleAfterSwitch(anchor);
      return;
    }
    _update(() {
      _pendingMode = threaded ? ThreadViewMode.threaded : ThreadViewMode.floors;
      _loading = false;
    });
    _fadeComments(to: CommentModeTokens.pendingOpacity);
    try {
      final detail = await _readAs(
        null,
        1,
        shouldContinue: () => mounted && epoch == _authorEpoch,
      );
      if (!mounted || epoch != _authorEpoch) return;
      _update(() {
        _authorUid = null;
        _threaded = threaded;
        _pendingMode = null;
        _resetPages(detail);
      });
      _settleAfterSwitch(anchor);
    } catch (_) {
      if (!mounted || epoch != _authorEpoch) return;
      _update(() => _pendingMode = null);
      _fadeComments(to: 1);
      AppToast.show(context, '暂时无法读取全部楼层，请稍后重试');
    }
  }

  /// 评论区标题此刻在屏幕上的纵向位置;未构建时为 null
  double? _headingDy() {
    final box = _commentsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero).dy;
  }

  /// 切换完成:评论区淡入,标题放回切换前的屏幕位置,再按需续读
  void _settleAfterSwitch(double? anchor) {
    _fadeComments(from: 0, to: 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _alignHeading(anchor);
      _considerAppend();
    });
  }

  void _alignHeading(double? anchor, [int attempt = 0]) {
    if (anchor == null || !mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final dy = _headingDy();
    if (dy == null) {
      // 标题前的内容变了(例如补上了首楼)时标题可能尚未构建:从顶部逐屏寻找
      if (attempt >= 40) return;
      _scroll.jumpTo(
        attempt == 0
            ? position.minScrollExtent
            : (position.pixels + position.viewportDimension).clamp(
                position.minScrollExtent,
                position.maxScrollExtent,
              ),
      );
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _alignHeading(anchor, attempt + 1),
      );
      return;
    }
    final target = (position.pixels + dy - anchor).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() > .5) {
      _scroll.jumpTo(target);
    }
  }

  /// 替换到达后只淡入新内容；减少动态效果保留 150ms 透明度过渡。
  void _fadeComments({double? from, required double to}) {
    _commentsFade.duration = MediaQuery.disableAnimationsOf(context)
        ? AppMotion.reducedFade
        : AppMotion.fade;
    if (from != null) _commentsFade.value = from;
    _commentsFade.animateTo(to);
  }

  /// 用一次完整读取替换已读楼层(首次进入、刷新、切换只看楼主)
  void _resetPages(
    ThreadDetail detail, {
    _FirstThreadRead? firstRead,
    List<ThreadDetail> prefixPages = const [],
  }) {
    _generation++;
    _beforeLoad = null;
    _prefetching = false;
    _preloadEndPage = detail.page.current + widget.preloadPages - 1;
    _pages.clear();
    _pinnedRoots = const {};
    _visibleReplies.clear();
    _finishReplyReveal();
    _expandingRoot = null;
    _pauseHiddenAppend = false;
    _sourceMayHaveChanged = false;
    _clearFirstRead();
    _firstRead = firstRead;
    final limit = firstRead?.initialRowLimit;
    _initialViewport.value = (
      rowCount: limit,
      // A quiet resume lays out its covered prefix a slice per frame
      // (_layOutResumeLanding); the route's first frame stays light.
      cacheExtent: _visibleRows,
    );
    _showReadingBar.value = limit == null;
    if (firstRead != null) {
      final reading = firstRead.reading;
      _index = reading.index;
      _singleReadPage = prefixPages.length > 1 ? null : detail.page.current;
      _postPages = const {};
      _openingPost = reading.opening;
      _pinnedRoots = reading.rootPids;
      if (prefixPages.isNotEmpty) {
        for (final page in prefixPages) {
          _storePage(page);
        }
      } else {
        _storePage(detail, reading: reading);
      }
      _restartFirstProjection();
      if (_portalLanding) {
        _chrome.title = detail.title;
        _chrome.sourceUrl = threadSourceUrl(widget.tid, page: _firstPage);
      }
    } else {
      _remember(detail);
    }
    _hasNext = detail.page.hasNext && detail.posts.isNotEmpty;
    _loading = false;
    _error = null;
    _tailError = null;
    _beforeError = null;
  }

  void _restartFirstProjection() {
    final firstRead = _firstRead!;
    final counts = firstRead.reading.visibleCounts(_blocks.blockedUids);
    _shownReplyCount = counts.shown;
    _completeReplyCount = _authorUid == null && counts.complete;
    _entries.clear();
    _entryIndices.clear();
    _entryProgress.clear();
    _visibleReplies.clear();
    // Layout and idle preparation consume this same projection.
    _firstViewport = _projectReadEntries().iterator;
    if (_clearPendingFocusAnchor()) {
      unawaited(_prepareInitialFocus(firstRead, _generation));
    }
  }

  bool _clearPendingFocusAnchor() {
    if (_initialAnchorPixels == null) return false;
    _initialAnchorPixels = null;
    _scroll.fitShortEnd = false;
    _centerEntryKey = null;
    _focusDone = false;
    _highlightPid = null;
    return true;
  }

  Post? _nearestLoadedPost(int pid) {
    final missing = _index.postsByPid[pid];
    final floor = missing != null && missing.floorIsKnown
        ? missing.floor
        : _resumePosition?.floor;
    if (floor == null) return _orderedPosts.lastOrNull;
    return _orderedPosts.where((post) => post.floorIsKnown).fold<Post?>(null, (
      best,
      post,
    ) {
      final distance = (post.floor - floor).abs();
      final bestDistance = best == null ? null : (best.floor - floor).abs();
      return bestDistance == null || distance < bestDistance ? post : best;
    });
  }

  void _restorePages(_ReadSnapshot snapshot) {
    _pages
      ..clear()
      ..addAll(snapshot.pages);
    _preloadEndPage = _firstPage + widget.preloadPages - 1;
    _loadedDetail = snapshot.loadedDetail;
    _hasNext = snapshot.hasNext;
    _loading = false;
    _error = null;
    _tailError = null;
    _beforeError = null;
  }

  Future<ThreadDetail> _read(
    int page, {
    bool refresh = false,
    bool Function()? shouldContinue,
  }) => _readAs(
    _authorUid,
    page,
    refresh: refresh,
    shouldContinue: shouldContinue,
  );

  Future<ThreadDetail> _readAs(
    String? author,
    int page, {
    bool refresh = false,
    bool Function()? shouldContinue,
  }) =>
      widget.loadPage?.call(page, author, refresh) ??
      _repository.thread(
        widget.tid,
        page: page,
        authorUid: author,
        refresh: refresh,
        shouldContinue: shouldContinue,
      );

  ThreadDetail? _takeInitialDetail(int page) {
    final resumed = _resumeLandingDetail;
    if (resumed != null && resumed.page.current == page) {
      _resumeLandingDetail = null;
      return resumed;
    }
    final initial = _initialDetailConsumed ? null : widget.initialDetail;
    _initialDetailConsumed = true;
    // Reuse only this navigation's landing page, never an older session's data.
    if (widget.loadPage == null &&
        _gotoUrl == null &&
        _authorUid == null &&
        initial?.tid == widget.tid &&
        initial?.page.current == page &&
        (widget.initialDetailThreadRevision == null ||
            widget.initialDetailThreadRevision ==
                _repository.client.threadCacheRevision(widget.tid)) &&
        widget.initialDetailCacheGeneration ==
            _repository.client.cacheGeneration) {
      return initial;
    }
    return null;
  }

  bool get _openingIsBlocked => _blocks.isBlocked(_openingPost?.authorUid);

  void _blocksChanged() {
    if (!mounted) return;
    final offset = _scroll.hasClients ? _scroll.offset : null;
    _update(() {
      if (_activeBlockSource == null && widget.blockedSource != null) {
        final sourcePid = widget.blockedSource!.pid;
        if (_focusTargetPid == sourcePid) _focusTargetPid = widget.focusPid;
        if (_highlightPid == sourcePid) _highlightPid = null;
      }
      if (_firstRead case final firstRead? when !firstRead.layoutReported) {
        _restartFirstProjection();
      } else {
        _rebuildReadIndex();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && offset != null && _scroll.hasClients) {
        _scroll.jumpTo(
          offset.clamp(
            _scroll.position.minScrollExtent,
            _scroll.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  Widget _blockedOpening(AppTokens t) {
    final epoch = _blocks.epoch;
    final opening = _openingPost!;
    final note = _blocks.entryFor(opening.authorUid)?.note;
    final source = _blockedSourcePost;
    final sourceIsOpening = source?.pid == opening.pid;
    return Scaffold(
      backgroundColor: _portalLanding ? Colors.transparent : t.bg,
      body: Stack(
        children: [
          Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                24,
                MediaQuery.paddingOf(context).top + NavOverlay.barHeight,
                24,
                24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (sourceIsOpening)
                    _blockedOpeningSource(t, source!)
                  else ...[
                    Icon(AppIcons.forbidden, color: t.text2, size: 32),
                    const SizedBox(height: 16),
                    Text(
                      '已屏蔽该用户的帖子',
                      style: AppType.headline.copyWith(color: t.text),
                    ),
                  ],
                  if (note != null) ...[
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Text(
                        note,
                        textAlign: TextAlign.center,
                        style: AppType.footnote.copyWith(
                          color: t.text2,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  AppButton(
                    label: '解除黑名单',
                    onPressed: () {
                      if (epoch != _blocks.epoch) return;
                      toggleUserBlock(
                        context,
                        uid: opening.authorUid!,
                        name: opening.author,
                        avatarUrl: opening.avatarUrl,
                        index: _blocks,
                      );
                    },
                  ),
                  if (source != null && !sourceIsOpening) ...[
                    const SizedBox(height: 16),
                    _blockedOpeningSource(t, source),
                  ],
                ],
              ),
            ),
          ),
          if (!_portalLanding)
            NavOverlay(
              titleInset: ThreadPageTokens.inlineTitleInset,
              inlineTitleStyle: ThreadPageTokens.inlineTitle,
              leading: ChromeButton(
                flat: true,
                icon: AppIcons.back,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              inlineTitle: '帖子',
              collapseAt: 1,
              scrollOffset: _navOffset,
              background: t.bg,
            ),
        ],
      ),
    );
  }

  Widget _blockedOpeningSource(AppTokens t, Post post) => ConstrainedBox(
    key: _focusKey,
    constraints: const BoxConstraints(maxWidth: 280),
    child: AnimatedBuilder(
      animation: _focusHighlight,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: _blockedSourceRow(t, ReadingMetrics.of(context), post),
      ),
      builder: (context, child) =>
          _sourceHighlight(context, t, post.pid, _focusHighlight.value, child!),
    ),
  );

  Future<void> _refreshPostPage(Post post) async {
    final generation = _generation;
    final page = _pageForPost(post.pid);
    if (page == null) throw StateError('目标楼层尚未加载');
    final detail = await _read(page, refresh: true);
    if (!mounted || generation != _generation) return;
    final updated = detail.posts.where((p) => p.pid == post.pid).firstOrNull;
    if (detail.page.current != page || updated == null) {
      throw StateError('目标楼层未返回，请刷新帖子核对');
    }
    final offset = _scroll.hasClients ? _scroll.offset : null;
    _update(() {
      _remember(detail);
      _beforeAuthor = _beforeAuthor?.withPost(updated);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && offset != null && _scroll.hasClients) {
        _scroll.jumpTo(
          offset.clamp(
            _scroll.position.minScrollExtent,
            _scroll.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  BlockedUserSource _blockSource(Post post) => BlockedUserSource(
    tid: widget.tid,
    pid: post.pid,
    floor: post.floorIsKnown ? post.floor : 0,
    title: _loadedDetail?.title ?? widget.title,
    excerpt: post.content
        .whereType<TextBlock>()
        .expand((block) sync* {
          yield* block.text.characters;
          yield '\n';
        })
        .take(UserBlockIndex.maxExcerptLength)
        .join()
        .trimRight(),
  );

  void _openPostProfile(Post post) {
    showUserDrawer(
      context,
      post.authorUid!,
      blockIndex: _blocks,
      blockSource: _blockSource(post),
      onOpenBlockSource: () => _showOriginalPost(post),
    );
  }

  Future<void> _openPostActions(Post post) async {
    if (_postActionOpen) return;
    if (_searchOpen) _setSearchHeight(_searchSelected >= 0 ? .mini : .half);
    _postActionOpen = true;
    if (widget.exhibit) {
      await showMuseumPostMenu(
        context,
        post,
        tid: widget.tid,
        replies: museumRepliesOf(
          [for (final page in _pages.values) ...page.posts],
          _index,
          post.pid,
        ).length,
      );
      _postActionOpen = false;
      return;
    }
    final generation = _generation;
    final blockEpoch = _blocks.epoch;
    final sessionRevision = chhSession.identityRevision;
    bool isCurrent() =>
        generation == _generation &&
        blockEpoch == _blocks.epoch &&
        sessionRevision == chhSession.identityRevision;
    try {
      if (!_blocks.accountReady) await _blocks.load();
      if (!mounted || !isCurrent()) return;
      PostRateForm? checkedRating;
      final action = await showPostActionMenu(
        context,
        post: post,
        opening: postIsOpening(post),
        loggedIn: chhSession.loggedIn,
        blocked: _blocked(post),
        sessionChanges: chhSession,
        sessionIdentity: () =>
            chhSession.loggedIn ? chhSession.badges.uid : null,
        sessionRevision: () => chhSession.identityRevision,
        checkRating: () async {
          final form = await _interactions.rateForm(
            tid: widget.tid,
            pid: post.pid,
            pageUrl: post.actions.ratingUrl,
          );
          checkedRating = form;
          return form;
        },
        isSelf:
            post.authorUid != null && post.authorUid == chhSession.badges.uid,
      );
      if (!mounted || !isCurrent() || action == null) return;
      if (action == PostMenuAction.ratingPreview) {
        await showRatingPreviewSheet(context, tid: widget.tid, post: post);
        return;
      }
      if (action == PostMenuAction.reply) {
        _postActionOpen = false;
        _openComposer(post);
        return;
      }
      if (action == PostMenuAction.blockUser) {
        final uid = post.authorUid;
        if (uid != null) {
          await toggleUserBlock(
            context,
            uid: uid,
            name: post.author,
            avatarUrl: post.avatarUrl,
            index: _blocks,
            src: _blockSource(post),
            onOpenSource: () => _showOriginalPost(post),
          );
        }
        return;
      }
      if (action == PostMenuAction.login || !chhSession.loggedIn) {
        await Navigator.of(context).pushNamed('/login');
        return;
      }
      if (chhSession.badges.uid == null) {
        AppToast.show(context, '登录信息读取中，请稍后再试');
        return;
      }
      final supplement = action == PostMenuAction.supplement;
      if (supplement &&
          (post.authorUid == null || post.authorUid != chhSession.badges.uid)) {
        return;
      }
      final rating = action == PostMenuAction.rating;
      final result = await showPostInteractionSheet(
        context,
        kind: supplement
            ? PostInteractionKind.supplement
            : rating
            ? PostInteractionKind.rating
            : PostInteractionKind.comment,
        tid: widget.tid,
        post: post,
        repository: _interactions,
        sessionIdentity: () =>
            chhSession.loggedIn ? chhSession.badges.uid : null,
        sessionChanges: chhSession,
        sessionRevision: () => chhSession.identityRevision,
        pageUrl: supplement
            ? post.actions.supplementUrl
            : rating
            ? post.actions.ratingUrl
            : post.actions.commentUrl,
        initialRatingForm: rating ? checkedRating : null,
        onCheckResult: () => _refreshPostPage(post),
      );
      if (!mounted || generation != _generation || result == null) return;
      if (result.isSuccess) {
        try {
          await _refreshPostPage(post);
          if (mounted) {
            AppToast.show(
              context,
              supplement
                  ? '已补充'
                  : rating
                  ? '评分成功'
                  : '点评已发表',
            );
          }
        } catch (_) {
          if (mounted) AppToast.show(context, '已提交，内容刷新失败，请刷新核对');
        }
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        AppToast.show(context, '读取未完成，请重试');
      }
    } finally {
      _postActionOpen = false;
    }
  }

  bool _canCommentReply(Post post) {
    final uid = chhSession.badges.uid;
    final gid = uid == null ? null : accountLevels.forUser(uid)?.gid;
    final permissions = gid == null ? null : userGroupLevels.fresh(gid);
    return canReplyToComment(
      post,
      loggedIn: chhSession.loggedIn,
      permissions: permissions,
    );
  }

  String? _commentHighlight(Post post) => _commentHighlights[post.pid];

  Future<void> _openCommentReply(Post post, PostComment comment) async {
    if (_postActionOpen) return;
    if (_searchOpen) _setSearchHeight(_searchSelected >= 0 ? .mini : .half);
    _postActionOpen = true;
    final generation = _generation;
    final sessionRevision = chhSession.identityRevision;
    try {
      if (!chhSession.loggedIn || post.actions.commentUrl == null) return;
      final uid = chhSession.badges.uid;
      final gid = uid == null ? null : (await accountLevels.load(uid))?.gid;
      final permissions = gid == null
          ? null
          : await userGroupLevels.lookup(gid);
      if (!mounted ||
          generation != _generation ||
          sessionRevision != chhSession.identityRevision ||
          permissions?.canComment == false) {
        return;
      }
      final count = post.comments.length;
      final result = await showPostInteractionSheet(
        context,
        kind: PostInteractionKind.comment,
        tid: widget.tid,
        post: post,
        repository: _interactions,
        sessionIdentity: () =>
            chhSession.loggedIn ? chhSession.badges.uid : null,
        sessionChanges: chhSession,
        sessionRevision: () => chhSession.identityRevision,
        pageUrl: post.actions.commentUrl,
        replyTo: comment,
        onCheckResult: () => _refreshPostPage(post),
      );
      if (!mounted || generation != _generation || result?.isSuccess != true) {
        return;
      }
      await _refreshPostPage(post);
      final updated = _index.postsByPid[post.pid];
      final newComment = updated?.comments.firstOrNull;
      if (updated != null &&
          updated.comments.length > count &&
          newComment?.id != null) {
        setState(() => _commentHighlights[post.pid] = newComment!.id!);
      }
      if (mounted) AppToast.show(context, '点评已发表');
    } catch (_) {
      if (mounted && generation == _generation) {
        AppToast.show(context, '读取未完成，请重试');
      }
    } finally {
      _postActionOpen = false;
    }
  }

  Future<void> _unlockPost(Post post) async {
    if (!_unlocking.add(post.pid)) return;
    final generation = _generation;
    final page = _pageForPost(post.pid);
    try {
      final password = await showPasswordSheet(context, title: '输入帖子密码');
      if (!mounted ||
          password == null ||
          generation != _generation ||
          page == null) {
        return;
      }
      final pagePrefix = _pages[page]?.cookiePrefix;
      final prefix = pagePrefix != null && pagePrefix.isNotEmpty
          ? pagePrefix
          : _repository.cookiePrefix;
      if (prefix == null || prefix.isEmpty) throw StateError('缺少 Cookie 前缀');
      await _repository.unlockPost(
        pid: post.pid,
        password: password,
        cookiePrefix: prefix,
      );
      if (!mounted || generation != _generation) return;
      final detail = await _read(page, refresh: true);
      if (!mounted || generation != _generation) return;
      final unlocked = detail.posts.where((p) => p.pid == post.pid).firstOrNull;
      if (detail.page.current != page || unlocked == null) {
        throw StateError('目标楼层未返回');
      }
      if (unlocked.lock?.needsPassword == true) {
        AppToast.show(context, '密码不正确');
        return;
      }
      final offset = _scroll.hasClients ? _scroll.offset : null;
      _update(() {
        _remember(detail);
        _beforeAuthor = _beforeAuthor?.withPost(unlocked);
      });
      _recordHistoryIfReadable(detail);
      // 局部替换只更新条目；展开数量、查看方式与其他已读页均保留。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && offset != null && _scroll.hasClients) {
          _scroll.jumpTo(
            offset.clamp(
              _scroll.position.minScrollExtent,
              _scroll.position.maxScrollExtent,
            ),
          );
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        AppToast.show(context, '解锁未完成，请重试');
      }
    } finally {
      _unlocking.remove(post.pid);
    }
  }

  Future<void> _unlockForum(int fid) async {
    if (_forumPasswordOpen) return;
    _forumPasswordOpen = true;
    try {
      final success = await showForumPasswordUnlock(
        context,
        fid,
        repository: _repository,
      );
      if (mounted && success) await _loadInitial(useGoto: true, refresh: true);
    } finally {
      _forumPasswordOpen = false;
    }
  }

  void _remember(ThreadDetail detail) => _rememberPages([detail]);

  void _rememberPages(List<ThreadDetail> details) {
    for (final detail in details) {
      _storePage(detail);
    }
    if (_portalLanding) {
      _chrome.title = details.last.title;
      _chrome.sourceUrl = threadSourceUrl(widget.tid, page: _firstPage);
    }
    _rebuildReadIndex();
  }

  void _storePage(ThreadDetail detail, {ThreadPageReading? reading}) {
    // Page appends must not move the denominator while the viewport stays still.
    _readingTotalPosts ??= detail.replyCount == null
        ? null
        : detail.replyCount! + 1;
    if (reading == null) {
      _setFloorTotal(detail);
    } else if (_authorUid == null && reading.index.sourceComplete) {
      _readingTotalPosts ??= reading.floorTotal;
    }
    // 后续页可能省略统计；仅用实际返回的计数更新已经读到的数据。
    final sequence = detail.replyCount == null || widget.loadPage != null
        ? null
        : _repository.cachedPageSequence(detail, authorUid: _authorUid);
    final useCount =
        detail.replyCount != null &&
        (sequence == null || sequence >= (_replyCountSequence ?? 0));
    if (useCount && sequence != null) _replyCountSequence = sequence;
    _loadedDetail = ThreadDetail(
      tid: detail.tid,
      cookiePrefix: detail.cookiePrefix,
      fid: detail.fid,
      forumName: detail.forumName,
      title: detail.title,
      posts: detail.posts,
      viewCount: detail.viewCount ?? _loadedDetail?.viewCount,
      replyCount: useCount ? detail.replyCount : _loadedDetail?.replyCount,
      favoriteCount: detail.favoriteCount ?? _loadedDetail?.favoriteCount,
      poll: detail.poll ?? _loadedDetail?.poll,
      page: detail.page,
    );
    _pages[detail.page.current] = detail;
    // 只有真正的首楼才能确定楼主；提醒落地页的首条回复不是楼主。
    final opening = reading == null
        ? detail.posts.where(postIsOpening).firstOrNull
        : reading.opening;
    _openingAuthor ??= opening?.authorUid;
  }

  void _setFloorTotal(ThreadDetail detail) {
    if (_readingTotalPosts == null &&
        _authorUid == null &&
        detail.page.current == 1 &&
        !detail.page.hasNext &&
        detail.posts.every((post) => post.floorIsKnown)) {
      _readingTotalPosts = detail.posts.fold<int>(
        0,
        (last, post) => post.floor > last ? post.floor : last,
      );
    }
  }

  void _verifyReplyCount() {
    if (widget.loadPage != null || _authorUid != null) return;
    _applyVerifiedReplyCount(_readCoverage());
  }

  void _applyVerifiedReplyCount(_ThreadCoverage? coverage) {
    final replies = coverage?.replyCount;
    final sequence = coverage?.verifiedCountSequence;
    _verifiedReplyCount = replies != null && sequence != null
        ? (replies: replies, sequence: sequence)
        : null;
    if (_replyCount case final total? when _verifiedReplyCount != null) {
      _readingTotalPosts = total + 1;
    }
  }

  void _recordHistoryIfReadable(ThreadDetail detail) {
    if (_historyRecorded ||
        _openingIsBlocked ||
        !detail.posts.any(
          (post) =>
              !_blocked(post) &&
              post.lock == null &&
              (post.content.isNotEmpty ||
                  post.notes.isNotEmpty ||
                  (postIsOpening(post) && detail.poll != null)),
        )) {
      return;
    }
    final cachedOpeningPage = detail.page.current > 1 && widget.loadPage == null
        ? _repository.cachedThreadPage(widget.tid, 1)
        : null;
    final opening =
        detail.posts.where(postIsOpening).firstOrNull ??
        cachedOpeningPage?.posts.where(postIsOpening).firstOrNull;
    final previous = opening == null || detail.forumName == null
        ? historyIndex.all
              .where(
                (entry) =>
                    entry.type == HistoryType.thread && entry.id == widget.tid,
              )
              .firstOrNull
        : null;
    _historyRecorded = true;
    historyIndex.record(
      type: HistoryType.thread,
      id: widget.tid,
      title: detail.title,
      fid: detail.fid ?? widget.fid ?? previous?.fid,
      forumName:
          detail.forumName ??
          cachedOpeningPage?.forumName ??
          previous?.forumName,
      author: opening?.author ?? previous?.author ?? '',
    );
  }

  Future<void> _loadInitial({
    bool useGoto = false,
    int? page,
    bool refresh = false,
    bool resetThread = false,
    bool deferColdStart = false,
  }) async {
    _finishFirstReadForInteraction();
    final generation = ++_generation;
    final firstRead = _pages.isEmpty;
    final targetPage = page ?? widget.initialPage;
    final goto = useGoto ? _gotoUrl : null;
    bool active() => mounted && generation == _generation;
    _beforeLoad = null;
    _updateCheck = null;
    _prefetching = false;
    if (_portalLanding && firstRead && !_landingSkeletonVisible) {
      _landingSkeletonDelay?.cancel();
      _landingSkeletonDelay = Timer(AppMotion.skeletonDelay, () {
        if (mounted) setState(() => _landingSkeletonVisible = true);
      });
    }
    _update(() {
      _loading = true;
      _error = null;
      _tailError = null;
      _beforeError = null;
      _failedUpdatePage = null;
    });
    try {
      final preparedResumePages =
          firstRead &&
              _resumePages.isNotEmpty &&
              _resumePages.first.page.current == 1 &&
              _resumePages.length == targetPage &&
              _resumePages.last.page.current == targetPage
          ? _resumePages
          : const <ThreadDetail>[];
      if (preparedResumePages.isNotEmpty) {
        _resumePages = const [];
        _resumeLandingDetail = null;
      }
      final cached = refresh
          ? null
          : preparedResumePages.isNotEmpty
          ? preparedResumePages.last
          : goto == null
          ? _takeInitialDetail(targetPage) ??
                (widget.loadPage == null && _authorUid == null
                    ? _repository.cachedThreadForEntry(widget.tid, targetPage)
                    : null)
          : (widget.loadGoto == null
                ? _repository.cachedThreadForEntry(
                    widget.tid,
                    targetPage,
                    goto: goto,
                  )
                : null);
      final cacheGeneration = widget.loadPage == null
          ? _repository.client.cacheGeneration
          : null;
      final threadRevision = widget.loadPage == null
          ? _repository.client.threadCacheRevision(widget.tid)
          : null;
      bool cacheIsCurrent() =>
          cacheGeneration == null ||
          (cacheGeneration == _repository.client.cacheGeneration &&
              threadRevision ==
                  _repository.client.threadCacheRevision(widget.tid));

      if (cached == null && deferColdStart) {
        final route = ModalRoute.of(context);
        final binding = WidgetsBinding.instance;
        // Hero may first lay out the destination offstage for its measurements.
        if (route?.offstage == true) {
          await binding.endOfFrame;
          if (!active() || route?.isActive == false) return;
        }
        await binding.endOfFrame;
        if (!active() || route?.isActive == false) return;
        if (!cacheIsCurrent()) throw const ThreadReadCancelled();
      }
      final coverage = !refresh && cached == null && widget.loadPage == null
          ? _readCoverage()
          : null;
      final detail =
          cached ??
          (goto == null
              ? await _read(
                  targetPage,
                  refresh: refresh,
                  shouldContinue: active,
                )
              : await (widget.loadGoto?.call(goto) ??
                    _repository.threadAtUrl(
                      goto,
                      tid: widget.tid,
                      refresh: refresh,
                      shouldContinue: active,
                    )));
      if (!active()) return;
      // 评论方式下，通知/跳楼落在第 2–10 页时先补齐前面的页再落地：
      // 评论归组、主楼和楼主都要从第 1 页读起，否则只剩引用卡片的楼层。
      var prefixPages = preparedResumePages;
      if (firstRead &&
          goto != null &&
          prefixPages.isEmpty &&
          _grouped &&
          (widget.loadGoto == null || widget.loadPage != null)) {
        final landingPage = detail.page.current;
        if (landingPage >= 2 && landingPage <= 10) {
          final earlier = await _readPagesBefore(
            landingPage,
            active,
            afterNetwork: cached == null,
          );
          if (!active()) return;
          if (earlier != null) prefixPages = [...earlier, detail];
        }
      }
      if (!widget.exhibit) {
        _previousRepliesAtOpen ??= threadReadIndex.repliesOf(widget.tid);
      }
      if (cached == null && firstRead) {
        final ready = _entryGate.wait;
        if (ready != null && (!await ready || !active())) return;
      }
      if (!cacheIsCurrent()) throw const ThreadReadCancelled();
      _landingSkeletonDelay?.cancel();
      final landing = _landingPaintPending && firstRead;
      final showCachedLanding =
          landing && cached != null && !_landingSkeletonVisible;
      final initialCoverage = cached == null ? coverage : _readCoverage();
      _FirstThreadRead? initialRead;
      if (firstRead) {
        final reading = prefixPages.isNotEmpty
            ? ThreadPageReading.merged(prefixPages)
            : parsedThreadReading[detail] ?? ThreadPageReading(detail);
        final opening = reading.opening;
        final firstBlock = opening?.content.firstOrNull;
        initialRead = _FirstThreadRead(
          detail,
          reading,
          coverage: initialCoverage,
          cached: cached != null,
          initialRowLimit:
              deferColdStart &&
                  goto == null &&
                  _focusTargetPid == null &&
                  !_focusOpeningFeedback &&
                  opening != null &&
                  opening.lock == null &&
                  (firstBlock is ImageBlock ||
                      (firstBlock is TextBlock &&
                          firstBlock.text.trim().isNotEmpty &&
                          (detail.posts.length > (cached == null ? 4 : 1) ||
                              opening.content.any(
                                (block) => block is ImageBlock,
                              ))))
              ? (cached == null && firstBlock is ImageBlock ? 2 : 3)
              : null,
        );
      }
      _update(() {
        // 主动刷新后,进入只看楼主前的旧楼层不再可信
        if (refresh) _beforeAuthor = null;
        if (resetThread) {
          _loadedDetail = null;
          _replyCountSequence = null;
          _verifiedReplyCount = null;
          _focusDone = true;
          _focusTargetPid = null;
          _highlightPid = null;
          _centerEntryKey = null;
          _titleAt = 140;
          _commentsAt = null;
          if (_scroll.hasClients) _scroll.position.correctPixels(0);
        }
        _readingTotalPosts = null;
        _animateInitialArrival = firstRead && cached == null;
        if (showCachedLanding) {
          _landingArrival.value = 1;
          _landingPaintPending = false;
        }
        _resetPages(detail, firstRead: initialRead, prefixPages: prefixPages);
        if (initialCoverage?.verifiedCountSequence != null) {
          _applyVerifiedReplyCount(initialCoverage);
          if (initialRead == null) _rebuildProgressIndex();
        }
      });
      if (initialRead != null &&
          (_focusTargetPid != null || _focusOpeningFeedback)) {
        final committedGeneration = _generation;
        await _prepareInitialFocus(initialRead, committedGeneration);
        if (!mounted || committedGeneration != _generation) return;
      }
      if (landing && !showCachedLanding) _startLandingArrival();
      if (!firstRead) {
        await _afterInitialRead(detail, initialCoverage);
      }
    } catch (error) {
      if (!active()) return;
      _landingSkeletonDelay?.cancel();
      _update(() {
        _error = error;
        _loading = false;
      });
    }
  }

  // Expand a goto target with the final index before painting the reading list.
  // A far-away target can yield between entry batches while the loader stays up.
  Future<void> _prepareInitialFocus(
    _FirstThreadRead firstRead,
    int generation,
  ) async {
    final budget = Stopwatch()..start();
    while (true) {
      if (_focusOpeningFeedback) {
        _focusTargetPid ??= _openingPost?.pid;
      }
      final pid = _focusTargetPid;
      final target = _index.postsByPid[pid];
      if (_quietResume && target == null) {
        final fallback = _nearestLoadedPost(pid!);
        if (fallback != null) {
          _focusTargetPid = fallback.pid;
          _resumeAnchorPid = fallback.pid;
          continue;
        }
      }
      if (_focusDone ||
          target == null ||
          (_focusOpeningFeedback && !_focusOnFeedback) ||
          _openingIsBlocked ||
          (_blocked(target) && !_isSourcePost(target))) {
        break;
      }
      _expandToFocus(pid!);
      if (_quietResume) {
        while (_prepareNextEntry()) {}
        final index = _entries.indexWhere(_isFocusEntry);
        if (index >= 0) {
          final entry = _entries[index];
          _update(() {
            _resumeTargetKey = entry.key;
            _resumePlaced = false;
            _resumeRowRatio = _resumePosition?.ratio ?? 0;
            _quietLayingOut = true;
          });
          return;
        }
      }
      final projection = _firstViewport;
      for (var i = 0; i < _entries.length || _prepareNextEntry(); i++) {
        final entry = _entries[i];
        if (_isFocusEntry(entry)) {
          _update(() {
            _scroll.fitShortEnd = true;
            _centerEntryKey = entry.key;
            _initialAnchorPixels =
                -(MediaQuery.paddingOf(context).top +
                    NavOverlay.barHeight +
                    12);
            _titleAt = double.negativeInfinity;
            _commentsAt = double.negativeInfinity;
            _focusDone = true;
            if (!_quietResume) _highlightPid = pid;
            firstRead.positioning = false;
          });
          return;
        }
        if (budget.elapsedMicroseconds < 2000) continue;
        firstRead.positioning = true;
        await _afterReadingFrame();
        if (!mounted ||
            generation != _generation ||
            !identical(_firstRead, firstRead)) {
          return;
        }
        budget.reset();
        if (!identical(projection, _firstViewport)) break;
      }
      if (identical(projection, _firstViewport) || _firstViewport == null) {
        break;
      }
    }
    if (firstRead.positioning) _update(() => firstRead.positioning = false);
  }

  /// Lands the quiet resume: jumps until the marker (or the read share of a
  /// long floor) sits under the bar. Returns true once placed. The covered
  /// list is placed while the route enters; [reveal] lifts the cover after.
  bool _applyResumeRatio({bool reveal = true}) {
    final key = _resumeTargetKey;
    final ratio = _resumeRowRatio;
    if (key == null || ratio == null || !_entryIndices.containsKey(key)) {
      return false;
    }
    if (!_resumePlaced) {
      final markerBox =
          _resumeMarkerKey.currentContext?.findRenderObject() as RenderBox?;
      if (markerBox == null || !markerBox.attached || !markerBox.hasSize) {
        return false;
      }
      final position = _scroll.position;
      final top = MediaQuery.paddingOf(context).top + NavOverlay.barHeight;
      final targetPid = _focusTargetPid;
      final extent = targetPid == null ? null : _mountedPostExtent(targetPid);
      final offset = ratio * (extent ?? 0);
      // Marker flush under the bar; a long floor read past half a screen lands
      // by its read share instead, leaving the marker above.
      final alignMarker = offset <= position.viewportDimension / 2;
      final desired = alignMarker ? top : top - markerBox.size.height - offset;
      final markerTop = markerBox.localToGlobal(Offset.zero).dy;
      final target = (_scroll.offset + markerTop - desired).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((target - _scroll.offset).abs() > .5) {
        position.jumpTo(target);
        return false;
      }
      // Settled (or clamped at an end of the list).
      _resumePlaced = true;
    }
    if (!reveal) return true;
    // Finish the quiet landing. The landing is the focus: no later reveal
    // animation, no highlight.
    _resumePlaced = false;
    _focusDone = true;
    _highlightPid = null;
    _resumeTargetKey = null;
    _resumeRowRatio = null;
    _quietLayingOut = false;
    _initialViewport.value = (
      rowCount: _entries.length + 2,
      cacheExtent: _visibleRows,
    );
    // Progress, title and chrome follow the corrected offset on the next frame.
    _scheduleReadingGeometry();
    return true;
  }

  double? _mountedPostExtent(int pid) {
    final rowsByPid = <int, ({double top, double bottom})>{};
    for (final row in _mountedReadingRows()) {
      final index = _entryIndices[row.key];
      if (index == null) continue;
      final entry = _entries[index - 1];
      if (entry.post.pid != pid) continue;
      final previous = rowsByPid[pid];
      rowsByPid[pid] = (
        top: previous == null ? row.y : math.min(previous.top, row.y),
        bottom: math.max(
          previous?.bottom ?? row.y + row.height,
          row.y + row.height,
        ),
      );
    }
    final extent = rowsByPid[pid];
    return extent == null ? null : extent.bottom - extent.top;
  }

  void _firstContentLaidOut() {
    final firstRead = _firstRead;
    if (firstRead == null ||
        firstRead.layoutReported ||
        firstRead.positioning) {
      return;
    }
    firstRead.layoutReported = true;
    unawaited(_prepareReadingAfterLayout(firstRead, _generation));
  }

  Future<void> _prepareReadingAfterLayout(
    _FirstThreadRead firstRead,
    int generation,
  ) async {
    bool active() =>
        mounted &&
        generation == _generation &&
        identical(_firstRead, firstRead);
    final limit = firstRead.initialRowLimit;
    if (limit != null) {
      await _afterReadingFrame();
      if (!active()) return;
      final blocks = firstRead.reading.opening!.content;
      final nextBlock = limit - 2;
      if (nextBlock < blocks.length && blocks[nextBlock] is ImageBlock) {
        // Add the first gallery before mounting the rows below it. The
        // heading and any preceding text already painted on the prior frame.
        _initialViewport.value = (
          rowCount: limit + 1,
          cacheExtent: _visibleRows,
        );
        await _afterReadingFrame();
        if (!active()) return;
      }
      _initialViewport.value = (rowCount: null, cacheExtent: _visibleRows);
      await _afterReadingFrame();
      if (!active()) return;
      _showReadingBar.value = true;
    }
    if (limit == null && _resumeTargetKey != null) {
      await _layOutResumeLanding(active, generation);
      if (!active()) return;
    }
    final ready = _entryGate.wait;
    if (ready != null && (!await ready || !active())) return;
    await _afterReadingFrame();
    if (!active()) return;
    if (limit == null && !firstRead.cached && !_portalLanding) {
      await _afterReadingFrame();
      if (!active()) return;
    }
    if (_navigationBusy) await _waitForNavigationIdle(generation);
    if (!active()) return;
    final budget = Stopwatch()..start();
    while (_prepareNextEntry()) {
      if (budget.elapsedMicroseconds < 2000) continue;
      await _afterReadingFrame();
      if (!active()) return;
      if (_navigationBusy) await _waitForNavigationIdle(generation);
      if (!active()) return;
      budget.reset();
    }
    if (limit == null) {
      if (_resumeTargetKey == null) {
        _update(() {
          _rebuildProgressIndex();
          _clearFirstRead();
        });
      } else {
        _update(_rebuildProgressIndex);
        await _settleResumeProjection(active);
        if (!active()) return;
        _update(_clearFirstRead);
      }
    } else {
      // Mount nearby offscreen rows in two steps after visible content settles.
      _initialViewport.value = (
        rowCount: _entries.length + 2,
        cacheExtent: const ScrollCacheExtent.pixels(
          RenderAbstractViewport.defaultCacheExtent / 2,
        ),
      );
      await _afterReadingFrame();
      if (!active()) return;
      _rebuildProgressIndex();
      // Only a quiet resume waits for its anchor; a normal open finishes
      // the first read without another rebuild of the rows on screen.
      if (_resumeTargetKey != null) {
        await _settleResumeProjection(active);
        if (!active()) return;
      }
      _clearFirstRead();
      _finishInitialViewport();
    }
    await _afterInitialRead(firstRead.detail, firstRead.coverage);
  }

  bool get _resumeMarkerMounted {
    final box = _resumeMarkerKey.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize;
  }

  /// Lays out the covered resume prefix from the top of the list down to the
  /// anchor, a slice per frame. While the route is entering, the slices ride
  /// along with the transition frames; laying out the whole prefix at once had
  /// delayed the route's first frame by tens of milliseconds.
  Future<void> _layOutResumeLanding(
    bool Function() active,
    int generation,
  ) async {
    var extent = 0.0;
    // One more slice once the marker mounts, so the anchor floor's own rows
    // below it are measured before the jump.
    var extra = 1;
    while (active() && _resumeTargetKey != null) {
      if (_resumeMarkerMounted && extra-- <= 0) break;
      final viewport = _scroll.hasClients
          ? _scroll.position.viewportDimension
          : 800.0;
      extent += viewport * (_entryGate.wait == null ? 3 : 1.5);
      _initialViewport.value = (
        rowCount: _entries.length + 2,
        cacheExtent: ScrollCacheExtent.pixels(extent),
      );
      await _afterReadingFrame();
      if (_navigationBusy) await _waitForNavigationIdle(generation);
      if (_scroll.hasClients &&
          extent > _scroll.position.maxScrollExtent + viewport * 3) {
        break;
      }
    }
    // Place the covered (unpainted) list, then let go of the rows off screen
    // so the reveal's rebuild touches only the rows the reader sees. The rows
    // above keep their measured offsets; a full-height cache at the landing
    // would build every floor after the anchor in the jump's frame.
    if (!active() || _resumeTargetKey == null) return;
    _initialViewport.value = (
      rowCount: _entries.length + 2,
      cacheExtent: ScrollCacheExtent.pixels(
        _scroll.hasClients ? _scroll.position.viewportDimension : 800,
      ),
    );
    for (var attempt = 0; attempt < 30; attempt++) {
      if (!active() || _resumeTargetKey == null) return;
      if (_applyResumeRatio(reveal: false)) break;
      if (!_resumeMarkerMounted) return;
      await _afterReadingFrame();
    }
    if (!active() || !_resumePlaced) return;
    _initialViewport.value = (
      rowCount: _entries.length + 2,
      cacheExtent: _visibleRows,
    );
    await _afterReadingFrame();
  }

  Future<void> _settleResumeProjection(bool Function() active) async {
    for (var attempt = 0; attempt < 30; attempt++) {
      if (!active() || _resumeTargetKey == null) return;
      if (!_resumeMarkerMounted) {
        _update(() {
          _initialViewport.value = (
            rowCount: _entries.length + 2,
            cacheExtent: const ScrollCacheExtent.pixels(100000),
          );
        });
        await _afterReadingFrame();
        if (!mounted || !active()) return;
      }
      _applyResumeRatio();
      _update(() {});
      if (!active() || _resumeTargetKey == null) return;
      await _afterReadingFrame();
    }
    if (active()) {
      _update(() {
        _quietLayingOut = false;
        _focusDone = true;
      });
    }
  }

  void _clearFirstRead() {
    _clearPendingFocusAnchor();
    _firstRead?.prepared.complete();
    _firstRead = null;
  }

  void _finishFirstReadForInteraction() {
    final firstRead = _firstRead;
    if (firstRead == null) return;
    // A refresh or mode change takes a snapshot of the complete current view.
    _update(() {
      while (_prepareNextEntry()) {}
      _rebuildProgressIndex();
      _clearFirstRead();
    });
    if (firstRead.initialRowLimit != null) _finishInitialViewport();
    _markFirstRead(firstRead.detail);
  }

  void _finishInitialViewport() {
    _showReadingBar.value = true;
    _initialViewport.value = (rowCount: _entries.length + 2, cacheExtent: null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _handleScroll();
    });
  }

  Future<void> _afterReadingFrame() {
    // Resume at a new frame boundary, outside the sliver's build and layout.
    final frame = Completer<void>();
    SchedulerBinding.instance.scheduleFrame();
    SchedulerBinding.instance.scheduleFrameCallback((_) => frame.complete());
    return frame.future;
  }

  _ThreadCoverage? _readCoverage() => _repository.cachedThreadCoverage(
    widget.tid,
    observedReplies: widget.observedReplies,
  );

  void _markFirstRead(ThreadDetail detail) {
    if (widget.exhibit) return;
    // 等首次有效加载成功后再通知列表；刷新和分页不推进本次打开的已看计数。
    if (!_markedRead && widget.seenReplies != null) {
      _markedRead = true;
      threadReadIndex.markRead(widget.tid, widget.seenReplies!);
    }
    _recordHistoryIfReadable(detail);
  }

  Future<void> _afterInitialRead(
    ThreadDetail detail,
    _ThreadCoverage? coverage,
  ) async {
    if (_preferAuthor) {
      _preferAuthor = false;
      await _enterAuthorMode(null);
      if (!mounted) return;
    }
    _markFirstRead(detail);
    final observed = widget.observedReplies;
    final previous = coverage?.replyCount;
    if (coverage != null &&
        _authorUid == null &&
        (!coverage.recent ||
            observed == null ||
            previous == null ||
            observed != previous)) {
      final checkDecrease =
          observed != null && previous != null && observed < previous;
      final boundary = math.max(coverage.lastPage, detail.page.current);
      unawaited(
        _refreshFrom(
          checkDecrease ? 1 : boundary,
          previousReplies: previous,
          checkDecrease: checkDecrease,
          boundary: boundary,
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_portalLanding || _scroll.hasClients || _openingIsBlocked) {
        _locateFocusedPost();
      }
      _considerAppend();
    });
  }

  Future<void> _refreshEntireThread() {
    if (widget.loadPage == null) _repository.invalidateThread(widget.tid);
    return _loadInitial(page: 1, refresh: true, resetThread: true);
  }

  int _visibleTailPage() {
    final top = MediaQuery.paddingOf(context).top + NavOverlay.barHeight;
    final bottom =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).bottom;
    for (final row in _mountedReadingRows().reversed) {
      if (row.y >= bottom || row.y + row.height <= top) continue;
      final index = _entryIndices[row.key];
      if (index == null || row.key == _ThreadReadEntry.headingKey) continue;
      final page = _pageForPost(_entries[index - 1].post.pid);
      if (page != null) return page;
    }
    return _lastPage;
  }

  Future<void> _checkTailForUpdates({({String key, double y})? anchor}) async {
    if (_pages.isEmpty || !_routeCurrent) return;
    await _refreshFrom(
      _failedUpdatePage ?? _visibleTailPage(),
      previousReplies: _authorUid == null ? _replyCount : null,
      fromTail: true,
      tailAnchor: anchor,
    );
  }

  Future<void> _refreshVisibleEnd() {
    final anchor = _endPullAnchor;
    _endPullAnchor = null;
    return _checkTailForUpdates(anchor: anchor);
  }

  Future<void> _refreshFrom(
    int start, {
    required int? previousReplies,
    bool fromTail = false,
    ({String key, double y})? tailAnchor,
    bool checkDecrease = false,
    int? boundary,
  }) async {
    if (_updateCheck != null ||
        _loading ||
        _loadingBefore ||
        _prefetching ||
        _navigationBusy ||
        _pendingMode != null ||
        _expandingRoot != null ||
        _composerOpen ||
        _postActionOpen ||
        _unlocking.isNotEmpty ||
        _pages.isEmpty) {
      return;
    }
    final generation = _generation;
    final check = Object();
    bool active() =>
        mounted && generation == _generation && identical(_updateCheck, check);
    void invalidate(int page) {
      if (widget.loadPage == null) {
        _repository.invalidateThread(widget.tid, fromPage: page);
      }
    }

    Future<ThreadDetail> read(int page) =>
        _read(page, refresh: true, shouldContinue: active);
    final lastShown = _lastPage;
    final dragRevision = _dragRevision;
    final initialAnchor =
        tailAnchor ?? (_scroll.hasClients ? _readingAnchor() : null);
    _update(() {
      _updateCheck = check;
      _failedUpdatePage = null;
      _tailError = null;
      _sourceMayHaveChanged = true;
      _keepingReadingAnchor(initialAnchor, _rebuildReadIndex);
    });
    try {
      var page = start;
      final preceding =
          _pages[page - 1] ??
          (_authorUid == null && widget.loadPage == null && page > 1
              ? _repository.cachedThreadPage(widget.tid, page - 1)
              : null);
      if (!checkDecrease) invalidate(page);
      var detail = await read(page);
      if (!active()) return;
      final decreased =
          _authorUid == null &&
          previousReplies != null &&
          detail.replyCount != null &&
          detail.replyCount! < previousReplies;
      final precedingPids = preceding?.posts
          .where((post) => !postIsOpening(post))
          .map((post) => post.pid)
          .toSet();
      final shifted =
          page > 1 &&
          (detail.page.current != page ||
              detail.posts.any(
                (post) => precedingPids?.contains(post.pid) ?? false,
              ));
      final rebuild = decreased || shifted;
      if (rebuild) {
        if (page != 1) {
          page = 1;
          invalidate(page);
          detail = await read(page);
        } else if (checkDecrease) {
          invalidate(2);
        }
      } else if (checkDecrease &&
          boundary != null &&
          boundary > 1 &&
          detail.replyCount != null &&
          detail.replyCount! > previousReplies!) {
        // A stale, lower list count prompted this check, but the source grew.
        page = boundary;
        invalidate(page);
        detail = await read(page);
      }
      if (!active()) return;
      if (detail.page.current != page || detail.posts.isEmpty) {
        throw StateError('未能核对帖子分页');
      }

      final refreshed = [detail];
      if (fromTail && !rebuild) {
        final known = {
          for (final entry in _pages.entries)
            if (entry.key < page)
              for (final post in entry.value.posts) post.pid,
          for (final post in detail.posts) post.pid,
        };
        // Refresh any loaded suffix, then read at most one newly available page
        // immediately. Regular pagination takes over beyond that page.
        for (
          var next = page + 1;
          next <= lastShown + 1 && refreshed.last.page.hasNext;
          next++
        ) {
          final later = await read(next);
          if (!active()) return;
          if (later.page.current != next ||
              !later.posts.any((post) => !known.contains(post.pid))) {
            throw StateError('未能核对帖子分页');
          }
          known.addAll(later.posts.map((post) => post.pid));
          refreshed.add(later);
        }
      }
      await _waitForNavigationIdle(generation);
      if (!active()) return;
      // A pull at the end keeps the row it started from; a background check
      // keeps whatever the reader sees now. Either way rows the refresh adds
      // above (a floor's new reply group, say) must not push the page down.
      final anchor = !_scroll.hasClients
          ? null
          : fromTail && dragRevision == _dragRevision
          ? initialAnchor
          : _readingAnchor();
      final anchorIndex = anchor == null ? null : _entryIndices[anchor.key];
      _update(() {
        _sourceMayHaveChanged = false;
        if (rebuild || (page >= _firstPage && page <= lastShown + 1)) {
          if (rebuild) _pages.clear();
          final last = refreshed.last;
          if (!last.page.hasNext) {
            _pages.removeWhere((number, _) => number > last.page.current);
          }
          final count = refreshed.reversed
              .map((item) => item.replyCount)
              .whereType<int>()
              .firstOrNull;
          if (_authorUid == null && count != null) {
            _readingTotalPosts = count + 1;
          }
          _verifyReplyCount();
          _rememberPages(refreshed);
          _hasNext = _pages[_lastPage]!.page.hasNext;
          _beforeAuthor = null;
          if (anchor != null && anchorIndex != _entryIndices[anchor.key]) {
            _retainReadingAnchor(anchor);
          }
        } else {
          // Reuse cached prefix pages in order before inserting this page.
          _verifyReplyCount();
          _keepingReadingAnchor(anchor, _rebuildReadIndex);
        }
      });
    } on ThreadReadCancelled {
      return;
    } catch (error) {
      if (!active()) return;
      if (fromTail) {
        _update(() {
          _failedUpdatePage = start;
          _tailError = error;
        });
      }
    } finally {
      if (mounted && identical(_updateCheck, check)) {
        _update(() => _updateCheck = null);
        WidgetsBinding.instance.addPostFrameCallback((_) => _considerAppend());
      }
    }
  }

  void _startLandingArrival() {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (_openingIsBlocked || MediaQuery.disableAnimationsOf(context)) {
        _landingArrival.value = 1;
      } else {
        // Paint the first viewport before starting the paint-only transition.
        await _landingArrival.forward().orCancel.catchError((Object error) {
          if (error is! TickerCanceled) throw error;
        });
      }
      if (!mounted) return;
      // Wait for the final fade frame to paint before scheduling cache layout.
      binding.ensureVisualUpdate();
      await binding.endOfFrame;
      if (!mounted) return;
      setState(() {
        _landingPaintPending = false;
        _landingSkeletonVisible = false;
      });
      binding.addPostFrameCallback((_) {
        if (!mounted) return;
        _considerAppend();
      });
    });
  }

  void _considerAppend() {
    if (!mounted) return;
    _schedulePreload();
    if (_firstRead != null ||
        _landingPaintPending ||
        !_routeCurrent ||
        _navigationBusy ||
        !_scroll.hasClients ||
        _expandingRoot != null ||
        _pendingMode != null ||
        _composerOpen ||
        _unlocking.isNotEmpty ||
        _loading ||
        _loadingBefore ||
        _updateCheck != null ||
        _tailError != null ||
        !_hasNext ||
        _pages.isEmpty ||
        _error != null ||
        _pauseHiddenAppend) {
      return;
    }
    if (_scroll.position.extentAfter < 650) _append();
  }

  Future<void> _append({
    bool retry = false,
    bool fromExpansion = false,
    bool background = false,
  }) async {
    if (_loading ||
        _loadingBefore ||
        _updateCheck != null ||
        _prefetching ||
        _navigationBusy ||
        !_hasNext ||
        _pages.isEmpty ||
        (_tailError != null && !retry)) {
      return;
    }
    final generation = _generation;
    final target = _lastPage + 1;
    final previousRoots = _index.roots.length;
    final completion = Completer<void>();
    _appendCompletion = completion;
    _prefetching = background;
    if (!background) {
      _update(() {
        _loading = true;
        _tailError = null;
      });
    }
    try {
      final detail = await _read(
        target,
        refresh: retry,
        shouldContinue: () =>
            mounted &&
            generation == _generation &&
            (!background || _canPreload),
      );
      if (_firstRead case final firstRead?) await firstRead.prepared.future;
      await _waitForNavigationIdle(generation);
      if (!mounted || generation != _generation) return;
      if (background && !_canPreload) return;
      final advanced =
          detail.page.current == target &&
          detail.posts.any((p) => !_index.postsByPid.containsKey(p.pid));
      // A later page can bring replies to a floor above the one being read.
      final anchor = _scroll.hasClients ? _readingAnchor() : null;
      _update(() {
        // 越界静默回第一页时不重复追加，也不进入无限请求循环。
        if (advanced) _keepingReadingAnchor(anchor, () => _remember(detail));
        _hasNext = advanced && detail.page.hasNext;
        if (!background) {
          _pauseHiddenAppend =
              fromExpansion ||
              (_grouped && _index.roots.length <= previousRoots);
        }
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _considerAppend());
    } on ThreadReadCancelled {
      if (!background && mounted && generation == _generation) {
        _update(() => _loading = false);
      }
    } catch (error) {
      await _waitForNavigationIdle(generation);
      if (!mounted || generation != _generation) return;
      _update(() {
        _loading = false;
        _tailError = error;
      });
    } finally {
      completion.complete();
      if (identical(_appendCompletion, completion)) _appendCompletion = null;
      if (mounted && generation == _generation) {
        _prefetching = false;
        _schedulePreload();
      }
    }
  }

  // Read only mounted lazy rows. Source counts and estimated scroll extents
  // cannot tell us the height of newly inserted paragraphs or images.
  List<({String key, double y, double height})> _mountedReadingRows() {
    final rows = <({String key, double y, double height})>[];
    void visit(Element element) {
      final key = element.widget.key;
      if (key is _ThreadRowKey) {
        RenderObject? box;
        void content(Element child) {
          if (child.widget.key == ValueKey(key.value) ||
              child.widget.key == _focusKey) {
            box = child.findRenderObject();
          } else {
            child.visitChildElements(content);
          }
        }

        element.visitChildElements(content);
        final measured = box ?? element.findRenderObject();
        if (measured is RenderBox && measured.attached && measured.hasSize) {
          rows.add((
            key: key.value,
            y: measured.localToGlobal(Offset.zero).dy,
            height: measured.size.height,
          ));
        }
        return;
      }
      element.visitChildElements(visit);
    }

    _readListKey.currentContext?.visitChildElements(visit);
    // The sliver before the retained center grows in reverse child order.
    rows.sort((a, b) => a.y.compareTo(b.y));
    return rows;
  }

  ({String key, double y})? _readingAnchor() {
    final top = MediaQuery.paddingOf(context).top + NavOverlay.barHeight;
    for (final row in _mountedReadingRows()) {
      if (row.key == _ThreadReadEntry.headingKey) continue;
      if (row.y + row.height > top && row.height > 0) {
        return (key: row.key, y: row.y);
      }
    }
    return null;
  }

  void _retainReadingAnchor(({String key, double y})? anchor) {
    if (anchor == null || !_entryIndices.containsKey(anchor.key)) return;
    _centerEntryKey = anchor.key;
    // Rebase the sliver at the same row and pixel before the next paint.
    _scroll.position.correctPixels(-anchor.y);
    _titleAt = double.negativeInfinity;
    _commentsAt = double.negativeInfinity;
  }

  Future<void> _loadBefore() async {
    if (_loading ||
        _loadingBefore ||
        _updateCheck != null ||
        _pendingMode != null ||
        !_routeCurrent ||
        _pages.isEmpty ||
        _firstPage <= 1) {
      return;
    }
    final firstPage = _firstPage;
    final lastTarget = math.max(
      1,
      firstPage - ThreadPageTokens.loadBeforePages,
    );
    final generation = _generation;
    final load = Object();
    bool active() =>
        mounted && generation == _generation && identical(_beforeLoad, load);
    final retry = _beforeError != null;
    _update(() {
      _beforeLoad = load;
      _beforeError = null;
    });
    final pages = <ThreadDetail>[];
    Object? failure;
    try {
      // Finish any existing forward prefetch before issuing backward reads.
      await _appendCompletion?.future;
      for (var page = firstPage - 1; page >= lastTarget; page--) {
        if (!active()) return;
        final detail = await _read(
          page,
          refresh: retry && page == firstPage - 1,
          shouldContinue: active,
        );
        if (!active()) return;
        if (detail.page.current != page) {
          throw StateError('Expected page $page, got ${detail.page.current}');
        }
        pages.add(detail);
      }
    } catch (error) {
      failure = error;
    }
    if (!active()) return;
    final anchor = pages.isEmpty ? null : _readingAnchor();
    _update(() {
      if (pages.isNotEmpty) _rememberPages(pages);
      _retainReadingAnchor(anchor);
      _beforeLoad = null;
      _beforeError = failure;
    });
  }

  ThreadPoll? _pollSource;
  ThreadPoll? _updatedPoll;
  int? _pollRevision;

  Widget? _pollFor(Post post) {
    if (!postIsOpening(post) || post.lock != null) return null;
    final poll = _pages[1]?.poll;
    if (poll == null) return null;
    final revision = chhSession.identityRevision;
    if (!identical(_pollSource, poll) || _pollRevision != revision) {
      _pollSource = poll;
      _updatedPoll = null;
      _pollRevision = revision;
    }
    if (widget.exhibit) return ThreadPollCard(poll: museumPoll(poll));
    return ConnectedThreadPoll(
      key: ValueKey('poll-${widget.tid}'),
      poll: _updatedPoll ?? poll,
      onUpdated: (fresh) {
        if (identical(_pollSource, poll) && _pollRevision == revision) {
          _updatedPoll = fresh;
        }
      },
    );
  }

  bool get _focusOnFeedback {
    final post = _index.postsByPid[_focusTargetPid];
    return _focusOpeningFeedback &&
        post != null &&
        postIsOpening(post) &&
        post.lock == null &&
        (post.rating?.isEmpty == false || post.comments.isNotEmpty);
  }

  bool _isFocusEntry(_ThreadReadEntry entry) =>
      entry.post.pid == _focusTargetPid &&
      (_focusOnFeedback
          ? entry.kind == _ThreadEntryKind.footer
          : entry.isStart);

  bool _expandToFocus(int pid) {
    final root = _index.rootPidFor(pid);
    if (!_grouped || root == null || root == pid) return false;
    final replies = _conversationReplies(root);
    final position = replies.indexWhere((post) => post.pid == pid);
    if (position < 0) return false;
    _visibleReplies[root] = position + 1;
    return true;
  }

  void _animateFocus(int? pid) {
    if (pid == _activeBlockSource?.pid &&
        MediaQuery.disableAnimationsOf(context)) {
      _focusHighlight.value = 0;
      _focusHighlight.animateTo(1, duration: AppMotion.reducedFade);
    } else {
      _focusHighlight.forward(from: 0);
    }
  }

  Future<void> _locateFocusedPost() async {
    if (_focusDone || _firstRead != null) return;
    if (_focusTargetPid == null && _focusOpeningFeedback) {
      _focusTargetPid = _orderedPosts.where(postIsOpening).firstOrNull?.pid;
    }
    if (_focusTargetPid == null) return;
    final generation = _generation;
    final targetPid = _focusTargetPid;
    final fromBlockSource = targetPid == _activeBlockSource?.pid;
    final sourceInBlockedOpening = fromBlockSource && _openingIsBlocked;
    if (sourceInBlockedOpening && _blockedSourcePost == null) {
      _focusDone = true;
      return;
    }
    if (!sourceInBlockedOpening && _expandToFocus(targetPid!)) {
      _update(_rebuildReadEntries);
    }
    final index = sourceInBlockedOpening
        ? -1
        : _entries.indexWhere(_isFocusEntry);
    if (index < 0 && !sourceInBlockedOpening) {
      _focusDone = true;
      if (_blocks.isBlocked(_index.postsByPid[_focusTargetPid]?.authorUid)) {
        if (mounted) AppToast.show(context, '该楼层已被黑名单隐藏');
        return;
      }
      AppLog.w('FOCUS', 'pid=$_focusTargetPid 不在提醒落地页');
      if (mounted) {
        AppToast.show(context, '暂时无法定位该楼层，已显示可阅读的内容');
      }
      return;
    }
    _focusDone = true;
    if (index >= 0 &&
        fromBlockSource &&
        _scroll.hasClients &&
        _focusKey.currentContext == null) {
      _update(
        () => _retainReadingAnchor((
          key: _entries[index].key,
          y: MediaQuery.paddingOf(context).top + NavOverlay.barHeight + 12,
        )),
      );
    }
    for (var attempt = 0; attempt < 12; attempt++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          generation != _generation ||
          targetPid != _focusTargetPid ||
          (!sourceInBlockedOpening && !_scroll.hasClients)) {
        return;
      }
      final context =
          (_focusOnFeedback ? _feedbackKey : _focusKey).currentContext;
      if (context != null && context.mounted) {
        // Land the post's top just under the floating bar: an alignment
        // fraction put tall posts' headers (and author hits) under it.
        await AppMotion.revealInScroll(
          context,
          inset:
              MediaQuery.paddingOf(this.context).top +
              NavOverlay.barHeight +
              12,
        );
        if (!mounted ||
            generation != _generation ||
            targetPid != _focusTargetPid) {
          return;
        }
        _update(() => _highlightPid = targetPid);
        _animateFocus(targetPid);
        return;
      }
      if (sourceInBlockedOpening) return;
      final position = _scroll.position;
      // 逐步靠近目标，懒列表构建后再精确定位。
      final estimate =
          position.minScrollExtent +
          (position.maxScrollExtent - position.minScrollExtent) *
              (index + 1) /
              (_entries.length + 1);
      _scroll.jumpTo(
        estimate.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    }
    AppLog.w('FOCUS', 'pid=$_focusTargetPid 无法精确定位');
  }

  Widget? _referenceContext(Post post) {
    final reference = _index.directTargetFor(post.pid);
    if (_grouped || reference == null || postIsOpening(post)) return null;
    final target = reference.tid == widget.tid
        ? _index.postsByPid[reference.pid]
        : null;
    if (target == null &&
        !(reference.tid == widget.tid &&
            _blocks.isBlocked(_index.postsByPid[reference.pid]?.authorUid))) {
      return null;
    }
    if (reference.tid == widget.tid &&
        _blocks.isBlocked(_index.postsByPid[reference.pid]?.authorUid)) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          '引用已屏蔽楼层',
          style: AppType.footnote.copyWith(color: AppTokens.of(context).text2),
        ),
      );
    }
    return ThreadReplyContext(
      reference: reference,
      target: target,
      onOpen: () => _openReference(reference),
    );
  }

  bool _shouldHideQuotes(Post post) {
    final reference = _index.directTargetFor(post.pid);
    if (postIsOpening(post) || reference == null) return false;
    if (_grouped) return !_preserveQuotes(post);
    final target = reference.tid == widget.tid
        ? _index.postsByPid[reference.pid]
        : null;
    return target != null ||
        (reference.tid == widget.tid &&
            _blocks.isBlocked(_index.postsByPid[reference.pid]?.authorUid));
  }

  bool _preserveQuotes(Post post) {
    final reference = _index.directTargetFor(post.pid);
    if (postIsOpening(post) || reference == null) return false;
    if (_grouped) {
      final target = reference.tid == widget.tid
          ? _index.postsByPid[reference.pid]
          : null;
      final blockedReference = reference.tid == widget.tid
          ? _blocks.isBlocked(_index.postsByPid[reference.pid]?.authorUid)
          : false;
      return target == null && !blockedReference;
    }
    final target = reference.tid == widget.tid
        ? _index.postsByPid[reference.pid]
        : null;
    final blockedReference = reference.tid == widget.tid
        ? _blocks.isBlocked(_index.postsByPid[reference.pid]?.authorUid)
        : false;
    return target == null && !blockedReference;
  }

  Future<void> _expandReplies(int rootPid) async {
    if (_loading ||
        _loadingBefore ||
        _pendingMode != null ||
        _expandingRoot != null ||
        _replyReveal.isAnimating) {
      return;
    }
    final generation = _generation;
    final visible = _visibleReplies[rootPid] ?? 0;
    final target = visible + 10;
    _update(() => _expandingRoot = rootPid);
    // Read at most one source page per click. Cache surplus replies for the
    // next click; sparse pages must not trigger an unbounded whole-thread scan.
    if (_conversationReplies(rootPid).length < target && _hasNext) {
      final pending = _prefetching ? _appendCompletion : null;
      if (pending != null) {
        // An explicit expansion adopts the page already being prefetched.
        // Do not drop the tap or fetch a second page for the same click.
        await pending.future;
      } else {
        await _append(retry: _tailError != null, fromExpansion: true);
      }
    }
    if (!mounted ||
        generation != _generation ||
        !_grouped ||
        _expandingRoot != rootPid) {
      return;
    }
    final previous = _entries.map((entry) => entry.key).toSet();
    _update(() {
      _visibleReplies[rootPid] = _tailError == null
          ? target.clamp(0, _conversationReplies(rootPid).length)
          : visible;
      _expandingRoot = null;
      _pauseHiddenAppend = true;
      _rebuildReadEntries();
      if (!MediaQuery.disableAnimationsOf(context)) {
        // Bound zero-height animated entries so a very long reply cannot force
        // the lazy viewport to lay out every paragraph on the first frame.
        _revealingEntries.addAll(
          _entries
              .where((entry) => entry.nested && !previous.contains(entry.key))
              .take(24)
              .map((entry) => entry.key),
        );
        if (_revealingEntries.isNotEmpty) _replyReveal.forward(from: 0);
      }
    });
  }

  bool _hasReplyExpansion(int remaining) =>
      remaining > 0 || _hasNext || _tailError != null;

  int _remainingReplies(Post post) =>
      _conversationReplies(post.pid).length - (_visibleReplies[post.pid] ?? 0);

  String _replyExpansionLabel(Post post, int remaining) =>
      _expandingRoot == post.pid
      ? '正在加载回复…'
      : _tailError != null
      ? '回复加载失败，点击重试'
      : remaining > 0
      ? '展开 $remaining 条回复'
      : '继续加载回复';

  bool _expansionShowsCount(Post post, int remaining) =>
      _expandingRoot != post.pid && _tailError == null && remaining > 0;

  /// 新回复数写进按钮那句话：「展开 5 条回复 · 2 条新」，全是新回复时
  /// 「展开 2 条新回复」。新的部分用墨色加粗，不另挂主题色数字。
  TextSpan _expansionLabelSpan(
    Post post,
    int remaining,
    String label,
    int newCount,
    AppTokens t,
  ) {
    if (newCount <= 0) return TextSpan(text: label);
    final emphasis = TextStyle(color: t.text, fontWeight: FontWeight.w600);
    if (newCount >= remaining) {
      return TextSpan(
        children: [
          const TextSpan(text: '展开 '),
          TextSpan(text: '$remaining 条新回复', style: emphasis),
        ],
      );
    }
    return TextSpan(
      children: [
        TextSpan(text: '$label · '),
        TextSpan(text: '$newCount 条新', style: emphasis),
      ],
    );
  }

  Widget _replyExpansion(BuildContext context, Post post) {
    final metrics = ReadingMetrics.of(context);
    final t = AppTokens.of(context);
    final remaining = _remainingReplies(post);
    final finished = !_hasReplyExpansion(remaining);
    final label = _replyExpansionLabel(post, remaining);
    final newCount = _expansionShowsCount(post, remaining)
        ? _hiddenNewReplies(post)
        : 0;
    final content = finished
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.fromLTRB(
              metrics.threadBodyInset,
              0,
              metrics.commentGutter,
              0,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: PressScale(
                key: ValueKey('thread-expand-replies-${post.pid}'),
                semanticLabel: newCount <= 0
                    ? label
                    : newCount >= remaining
                    ? '展开 $remaining 条新回复'
                    : '$label，其中 $newCount 条新回复',
                onTap:
                    _loading ||
                        _expandingRoot != null ||
                        _replyReveal.isAnimating
                    ? null
                    : () => _expandReplies(post.pid),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: ThreadPageTokens.expansionPadding,
                  ),
                  child: SizedBox(
                    height: ThreadPageTokens.expansionHeight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text.rich(
                            _expansionLabelSpan(
                              post,
                              remaining,
                              label,
                              newCount,
                              t,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ThreadPageTokens.expansionLabel.copyWith(
                              color: t.text2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          AppIcons.down,
                          size: ThreadMetrics.metaSize,
                          color: t.text2,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
    if (MediaQuery.disableAnimationsOf(context)) return content;
    return AnimatedSize(
      duration: AppMotion.revealDuration,
      curve: AppMotion.revealCurve,
      alignment: Alignment.topLeft,
      child: content,
    );
  }

  Future<void> _showOriginalPost(Post post) async {
    if (!mounted) return;
    _update(() {
      _threaded = false;
      _focusTargetPid = post.pid;
      _highlightPid = null;
      _focusHighlight.value = 1;
      _focusOpeningFeedback = false;
      _focusDone = false;
      _pinnedRoots = const {};
      _visibleReplies.clear();
      _finishReplyReveal();
      _expandingRoot = null;
      _rebuildReadIndex();
    });
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _locateFocusedPost();
  }

  Future<void> _openReference(PostReference reference) async {
    if (!mounted || reference.pid <= 0 || reference.tid <= 0) return;
    final target = reference.tid == widget.tid
        ? _index.postsByPid[reference.pid]
        : null;
    if (target != null) {
      await _showOriginalPost(target);
      return;
    }
    // Offline callers must inject this read too; never escape into live traffic.
    if (widget.loadPage != null && widget.loadGoto == null) {
      AppToast.show(context, '暂时无法读取引用楼层');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ThreadDetailPage(
          tid: reference.tid,
          title: '引用楼层',
          gotoUrl: _postLocationUrl(reference.tid, reference.pid),
          focusPid: reference.pid,
          initialThreaded: false,
          exhibit: widget.exhibit && reference.tid == widget.tid,
          // 藏品里引用别的帖子,照常去论坛读。
          loadGoto: widget.exhibit && reference.tid != widget.tid
              ? null
              : widget.loadGoto,
          loadPage: reference.tid == widget.tid
              ? widget.loadPage
              : !widget.exhibit &&
                    (widget.loadPage != null || widget.loadGoto != null)
              ? (_, _, _) => Future.error(StateError('未提供该帖的离线加载器'))
              : null,
          submitReply: widget.submitReply,
        ),
      ),
    );
  }

  Future<void> _openComposer(Post? quoted) async {
    if (widget.exhibit || _composerOpen) return;
    if (_searchOpen) _setSearchHeight(_searchSelected >= 0 ? .mini : .half);
    final fid = widget.fid ?? _loadedDetail?.fid;
    if (fid == null) {
      AppToast.show(context, '暂时无法读取版块信息，请刷新后重试');
      return;
    }
    _composerOpen = true;
    final replyPage = quoted == null
        ? _lastPage
        : (_pageForPost(quoted.pid) ?? _lastPage);
    final draftKey = 'thread:${widget.tid}:${quoted?.pid ?? 0}';
    final uid = currentPostUid();
    String? draftOwner() => currentPostUid() == uid ? uid : null;
    final result = await ComposerSheet.show(
      context,
      draftKey: draftKey,
      createAttachments: () => AttachmentController(
        currentUid: draftOwner,
        loadContext: () =>
            postRepo.replyUploadContext(tid: widget.tid, fid: fid),
        upload: uploaderFor(postRepo, currentUid: draftOwner),
        longEdgeLimit: postRepo.imageLongEdgeLimit,
        loadGroupPermissions: loadUploadGroupPermissions,
      ),
      threadTitle: normalizeDisplayText(_loadedDetail?.title ?? widget.title),
      quoteOf: quoted?.author,
      quoteText:
          quoted != null &&
              quoted.content.whereType<TextBlock>().any(
                (block) => block.text.trim().isNotEmpty,
              )
          ? threadReplySummary(quoted)
          : null,
      onRichSubmit: (message, images) =>
          widget.submitReply?.call(
            tid: widget.tid,
            fid: fid,
            message: message,
            quotePid: quoted?.pid,
            page: replyPage,
          ) ??
          postRepo.reply(
            tid: widget.tid,
            fid: fid,
            message: message,
            quotePid: quoted?.pid,
            page: replyPage,
            images: images,
            imagesInMessage: true,
          ),
    );
    _composerOpen = false;
    if (!mounted || result == null) return;
    showPostResult(context, result);
    if (result.isSuccess || result.kind == PostResultKind.unknown) {
      // Revalidate the write context AND the last loaded source page. A reply to
      // an early comment may create a new page at the end of the thread.
      if (_pages.isEmpty) return;
      final generation = _generation;
      final lastLoadedPage = _lastPage;
      _update(() {
        _sourceMayHaveChanged = true;
        _readingTotalPosts = null;
        // 新回复不在进入只看楼主前的旧楼层里,退出时改为重新读取
        _beforeAuthor = null;
        _rebuildReadIndex();
      });
      for (final page in <int>{replyPage, lastLoadedPage}) {
        try {
          final detail = await _read(page, refresh: true);
          if (!mounted || generation != _generation) return;
          if (detail.page.current != page || detail.tid != widget.tid) continue;
          _update(() {
            _remember(detail);
            if (page == lastLoadedPage) _hasNext = detail.page.hasNext;
          });
        } catch (_) {
          // Preserve the confirmed send result and loaded-only counts.
        }
      }
    }
  }

  @override
  void dispose() {
    if (_pages.isNotEmpty) {
      _rememberReadingPosition();
      threadReadIndex.flush();
    }
    if (widget.exhibit) {
      museumExhibitsOpen--;
      museumStore.removeListener(_exhibitChanged);
    }
    _entryGate.dispose();
    _clearFirstRead();
    _initialViewport.dispose();
    _showReadingBar.dispose();
    _preloadTimer?.cancel();
    _navigationGesture?.removeListener(_navigationGestureChanged);
    _navigationIdle?.complete();
    _navigationIdle = null;
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _authorEpoch++;
    chhSession.removeListener(_sessionChanged);
    _blocks.removeListener(_blocksChanged);
    for (final hold in _heldReplies.values) {
      hold.dispose();
    }
    _barProgress.dispose();
    _landingSkeletonDelay?.cancel();
    if (_portalLanding) {
      _landingArrival.dispose();
    } else {
      _chrome.dispose();
    }
    _scroll.dispose();
    _inComments.dispose();
    _commentsOpacity.dispose();
    _commentsFade.dispose();
    _replyRevealCurve.dispose();
    _replyReveal.dispose();
    _searchHighlightFade.dispose();
    _focusHighlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reader = Builder(builder: _buildReader);
    final keyboardStableReader = Builder(
      builder: (context) {
        final media = MediaQuery.of(context);
        // The reply editor is a separate route and owns the keyboard insets.
        // Keep the reader and its list anchored while the IME opens or closes.
        return SearchKeyboardInset(
          bottom: media.viewInsets.bottom,
          child: MediaQuery(
            data: media.viewInsets.bottom == 0
                ? media
                : media.copyWith(
                    viewInsets: media.viewInsets.copyWith(bottom: 0),
                    padding: media.padding.copyWith(
                      bottom: media.viewPadding.bottom,
                    ),
                  ),
            child: reader,
          ),
        );
      },
    );
    final content = widget.exhibit
        ? MuseumExhibitScope(tid: widget.tid, child: keyboardStableReader)
        : keyboardStableReader;
    return ImageViewerChromeScope(
      child: Builder(
        builder: (context) => ValueListenableBuilder<bool>(
          valueListenable: ImageViewerChromeController.maybeOf(
            context,
          )!.covered,
          child: content,
          builder: (context, covered, child) {
            _entryGate.update(ModalRoute.of(context));
            // Back makes this route current before the viewer's Hero lands.
            _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
            if (!_routeCurrent) _beforeLoad = null;
            _viewerCovered = covered;
            _navigationGestureChanged();
            return child!;
          },
        ),
      ),
    );
  }

  Widget _buildReader(BuildContext context) {
    final t = AppTokens.of(context);
    final metrics = ReadingMetrics.of(context);
    final top = MediaQuery.paddingOf(context).top;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _firstContentLaidOut();
      if (_scroll.hasClients) _handleScroll();
      if (widget.initialSearch != null) unawaited(_openInitialSearch());
    });
    if (_openingIsBlocked) return _blockedOpening(t);
    final staging = _quietLayingOut || _firstRead?.initialRowLimit != null;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final page = PopScope(
      canPop: !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searchOpen) _closeThreadSearch();
      },
      child: Scaffold(
        extendBody: true,
        backgroundColor: _portalLanding ? Colors.transparent : t.bg,
        body: Builder(
          builder: (bodyContext) {
            // Capture the actual bar height for the tail and image viewport sizing.
            final readerInsets = MediaQuery.paddingOf(bodyContext);
            return Stack(
              children: [
                _initialArrival(
                  _pages.isEmpty || _firstRead?.positioning == true
                      ? ((_loading || _firstRead?.positioning == true) &&
                                !_portalLanding
                            ? null
                            : _initialState())
                      : ChhersRefreshIndicator(
                          edgeOffset: top + NavOverlay.barHeight,
                          endEdgeOffset: readerInsets.bottom,
                          onRefresh: _refreshEntireThread,
                          onRefreshAtEnd:
                              !widget.exhibit &&
                                  !_loading &&
                                  _updateCheck == null &&
                                  (!_hasNext || _failedUpdatePage != null)
                              ? _refreshVisibleEnd
                              : null,
                          child: NotificationListener<ScrollNotification>(
                            onNotification: (notification) {
                              if (notification.depth == 0 &&
                                  notification.metrics.axis == Axis.vertical) {
                                _trackReadingBar(notification);
                              }
                              if (notification.depth == 0 &&
                                  notification is ScrollStartNotification &&
                                  notification.dragDetails != null) {
                                _stopSpring();
                                _dragRevision++;
                                _endPullAnchor =
                                    notification.metrics.extentAfter <= 1
                                    ? _readingAnchor()
                                    : null;
                              }
                              if (notification.depth == 0 &&
                                  notification is ScrollStartNotification &&
                                  notification.dragDetails != null &&
                                  _pauseHiddenAppend) {
                                _pauseHiddenAppend = false;
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted) _considerAppend();
                                });
                              }
                              return false;
                            },
                            child: MediaQuery(
                              data: MediaQuery.of(context).copyWith(
                                textScaler: metrics.textScaler(
                                  MediaQuery.textScalerOf(context),
                                ),
                              ),
                              // A covered quiet resume lays out and places
                              // its rows without painting them.
                              child: Opacity(
                                opacity: _quietLayingOut ? 0 : 1,
                                child: AnchoredReadingList(
                                  key: _readListKey,
                                  controller: _scroll,
                                  centerIndex:
                                      _entryIndices[_centerEntryKey] ?? 0,
                                  scrollCacheExtent:
                                      _firstRead != null || _landingPaintPending
                                      ? const ScrollCacheExtent.pixels(0)
                                      : null,
                                  itemCount: _entries.length + 2,
                                  unknownItemCount: _firstViewport != null,
                                  initialLayout: staging
                                      ? _initialViewport
                                      : null,
                                  findChildIndexCallback: (key) {
                                    if (key == _focusKey) {
                                      final index = _entries.indexWhere(
                                        _isFocusEntry,
                                      );
                                      return index < 0 ? null : index + 1;
                                    }
                                    return key is ValueKey<String>
                                        ? _entryIndices[key.value]
                                        : null;
                                  },
                                  itemBuilder: (context, index) {
                                    if (index == 0) {
                                      return Padding(
                                        padding: EdgeInsets.only(
                                          top: top + NavOverlay.barHeight,
                                        ),
                                        child: _heading(t),
                                      );
                                    }
                                    final entry = _entryAt(index);
                                    if (entry == null) {
                                      if (index != _entries.length + 1) {
                                        return null;
                                      }
                                      return _landingFade(
                                        t,
                                        ContentFade(
                                          background: t.bg,
                                          opacity: _commentsOpacity,
                                          child: _tail(
                                            context,
                                            t,
                                            readerInsets.bottom,
                                          ),
                                        ),
                                      );
                                    }
                                    // 标题之后的内容随查看方式切换淡化/淡入
                                    final heading =
                                        _entryIndices[_ThreadReadEntry
                                            .headingKey] ??
                                        _entries.length + 1;
                                    // 主楼直接铺在页面上，评论区才是卡片。
                                    final openingRow = index < heading;
                                    if (entry.kind ==
                                        _ThreadEntryKind.newReplyDivider) {
                                      return Padding(
                                        key: ValueKey(entry.key),
                                        padding: EdgeInsets.only(
                                          bottom: ThreadPageTokens.cardInset,
                                        ),
                                        child: const ReadingListEnd(
                                          label: '以下是新回复',
                                        ),
                                      );
                                    }
                                    final originalPost = entry.post;
                                    final post = originalPost;
                                    final focused =
                                        post.pid == _highlightPid &&
                                        entry.kind !=
                                            _ThreadEntryKind.commentsHeading &&
                                        entry.kind !=
                                            _ThreadEntryKind.replies &&
                                        (!_focusOnFeedback ||
                                            _isFocusEntry(entry));
                                    final author =
                                        post.authorUid != null &&
                                        post.authorUid == _openingAuthor;
                                    final onReply = widget.exhibit
                                        ? null
                                        : () {
                                            _openComposer(post);
                                          };

                                    final baseCard = switch (entry.kind) {
                                      _ThreadEntryKind.blocked => Padding(
                                        padding: EdgeInsets.fromLTRB(
                                          entry.nested ? 0 : metrics.gutter,
                                          12,
                                          entry.nested ? 0 : metrics.gutter,
                                          _isSourcePost(post)
                                              ? 12
                                              : ThreadPageTokens.cardInset,
                                        ),
                                        child: _isSourcePost(post)
                                            ? _blockedSourceRow(
                                                t,
                                                metrics,
                                                post,
                                              )
                                            : Text(
                                                '已屏蔽用户的发言',
                                                style: AppType.footnote
                                                    .copyWith(color: t.text2),
                                              ),
                                      ),
                                      _ThreadEntryKind.whole => PostCard(
                                        pollCard: _pollFor(post),
                                        post: post,
                                        isOpening: postIsOpening(post),
                                        commentStyle:
                                            _grouped && !postIsOpening(post),
                                        hideQuotes: _shouldHideQuotes(post),
                                        preserveQuotes: _preserveQuotes(post),
                                        nested: entry.nested,
                                        replyToAuthor: _replyToAuthor(post),
                                        isAuthor: author,
                                        onReply: onReply,
                                        canCommentReply:
                                            !widget.exhibit &&
                                            _canCommentReply(post),
                                        onCommentReply: (comment) =>
                                            _openCommentReply(post, comment),
                                        highlightedCommentId: _commentHighlight(
                                          post,
                                        ),
                                        onMore: () =>
                                            _openPostActions(originalPost),
                                        onOpenProfile: () =>
                                            _openPostProfile(originalPost),
                                        onUnlock: widget.exhibit
                                            ? null
                                            : () => _unlockPost(post),
                                        replyContext: _referenceContext(post),
                                        onOpenReference: _openReference,
                                      ),
                                      _ThreadEntryKind.header =>
                                        PostCard.header(
                                          post: post,
                                          isOpening: postIsOpening(post),
                                          commentStyle:
                                              _grouped && !postIsOpening(post),
                                          hideQuotes: _shouldHideQuotes(post),
                                          preserveQuotes: _preserveQuotes(post),
                                          nested: entry.nested,
                                          isAuthor: author,
                                          onReply: onReply,
                                          canCommentReply:
                                              !widget.exhibit &&
                                              _canCommentReply(post),
                                          onCommentReply: (comment) =>
                                              _openCommentReply(post, comment),
                                          highlightedCommentId:
                                              _commentHighlight(post),
                                          onMore: () =>
                                              _openPostActions(originalPost),
                                          onOpenProfile: () =>
                                              _openPostProfile(originalPost),
                                          onUnlock: widget.exhibit
                                              ? null
                                              : () => _unlockPost(post),
                                          replyContext: _referenceContext(post),
                                          onOpenReference: _openReference,
                                        ),
                                      _ThreadEntryKind.block ||
                                      _ThreadEntryKind.imageStack =>
                                        PostCard.block(
                                          post: post,
                                          onReply: onReply,
                                          isOpening: postIsOpening(post),
                                          commentStyle:
                                              _grouped && !postIsOpening(post),
                                          hideQuotes: _shouldHideQuotes(post),
                                          preserveQuotes: _preserveQuotes(post),
                                          nested: entry.nested,
                                          replyToAuthor: entry.firstContent
                                              ? _replyToAuthor(post)
                                              : null,
                                          isAuthor: author,
                                          contentBlock: entry.block,
                                          contentIndex: entry.blockIndex,
                                          imageStack: entry.imageStack,
                                          siteLinks: entry.siteLinks,
                                          linksGrouped: entry.linksGrouped,
                                          linkGroupStart: entry.linkGroupStart,
                                          linkGroupEnd: entry.linkGroupEnd,
                                          onOpenReference: _openReference,
                                          paragraphGapBefore:
                                              !entry.firstContent &&
                                              entry.imageStack == null &&
                                              entry.linkGroupStart,
                                          gallery: entry.gallery,
                                          galleryIndex: entry.imageIndex,
                                        ),
                                      _ThreadEntryKind.footer =>
                                        PostCard.footer(
                                          pollCard: _pollFor(post),
                                          feedbackKey:
                                              _isFocusEntry(entry) &&
                                                  _focusOnFeedback
                                              ? _feedbackKey
                                              : null,
                                          post: post,
                                          isOpening: postIsOpening(post),
                                          commentStyle:
                                              _grouped && !postIsOpening(post),
                                          nested: entry.nested,
                                          isAuthor: author,
                                          onReply: onReply,
                                          canCommentReply:
                                              !widget.exhibit &&
                                              _canCommentReply(post),
                                          onCommentReply: (comment) =>
                                              _openCommentReply(post, comment),
                                          highlightedCommentId:
                                              _commentHighlight(post),
                                          onMore: () =>
                                              _openPostActions(originalPost),
                                          onUnlock: widget.exhibit
                                              ? null
                                              : () => _unlockPost(post),
                                        ),
                                      _ThreadEntryKind.commentsHeading =>
                                        Padding(
                                          key: _commentsKey,
                                          padding: EdgeInsets.fromLTRB(
                                            metrics.gutter,
                                            ThreadPageTokens.openingCommentsGap,
                                            metrics.gutter,
                                            ThreadPageTokens
                                                .commentHeadingBottom,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              if (_firstPage > 1)
                                                Builder(
                                                  builder: (context) =>
                                                      _loadBeforeControl(
                                                        context,
                                                        t,
                                                      ),
                                                ),
                                              ThreadCommentHeading(
                                                loadedCount: _shownReplyCount,
                                                totalCount: _replyCount,
                                                complete: _completeReplyCount,
                                                mode: _shownMode,
                                                // 落在中段时楼主还没读到，点选时再从第 1 页确认
                                                showAuthor:
                                                    _openingAuthor != null ||
                                                    !_pages.containsKey(1),
                                                busy: _pendingMode != null,
                                                onModeChanged: _setViewMode,
                                              ),
                                            ],
                                          ),
                                        ),
                                      _ThreadEntryKind.replies =>
                                        _replyExpansion(context, post),
                                      _ThreadEntryKind.newReplyDivider =>
                                        const SizedBox.shrink(),
                                    };
                                    final card = _withResumeMarker(
                                      entry,
                                      baseCard,
                                    );
                                    final wideImageRow =
                                        entry.imageStack != null;
                                    final imageCard = wideImageRow
                                        ? MediaQuery(
                                            data: MediaQuery.of(
                                              context,
                                            ).copyWith(padding: readerInsets),
                                            child: card,
                                          )
                                        : card;
                                    final cardContent =
                                        entry.nested && !wideImageRow
                                        ? Container(
                                            // Keep the visible gutter unchanged while
                                            // letting reply hit slop reach this inset.
                                            padding: EdgeInsets.only(
                                              left: metrics.threadBodyInset,
                                              right: metrics.commentGutter,
                                            ),
                                            child: card,
                                          )
                                        : imageCard;
                                    final content = !focused
                                        ? cardContent
                                        : AnimatedBuilder(
                                            animation: _focusHighlight,
                                            child: cardContent,
                                            builder: (context, child) {
                                              final progress =
                                                  _focusHighlight.value;
                                              if (_isSourcePost(post) &&
                                                  entry.kind ==
                                                      _ThreadEntryKind
                                                          .blocked) {
                                                return _sourceHighlight(
                                                  context,
                                                  t,
                                                  post.pid,
                                                  progress,
                                                  child!,
                                                );
                                              }
                                              final strength = 1 - progress;
                                              return PostFeedbackHighlight(
                                                strength: strength,
                                                child: ColoredBox(
                                                  color: _focusOnFeedback
                                                      ? t.bg
                                                      : Color.lerp(
                                                          t.bg,
                                                          Color.alphaBlend(
                                                            t.accentFill,
                                                            t.bg,
                                                          ),
                                                          strength,
                                                        )!,
                                                  child: child,
                                                ),
                                              );
                                            },
                                          );
                                    final reveal =
                                        _revealingEntries.contains(entry.key)
                                        ? _replyRevealCurve
                                        : const AlwaysStoppedAnimation<double>(
                                            1,
                                          );
                                    final row = Column(
                                      key: _isFocusEntry(entry)
                                          ? _focusKey
                                          : ValueKey(entry.key),
                                      // 默认居中会给子项宽松约束,不足一行的段落随之居中
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (entry.nested)
                                          SizeTransition(
                                            sizeFactor: reveal,
                                            alignment: Alignment.topCenter,
                                            child: ContentFade(
                                              background: t.bg,
                                              opacity: reveal,
                                              child: content,
                                            ),
                                          )
                                        else
                                          content,
                                      ],
                                    );
                                    if (index == heading) {
                                      return KeyedSubtree(
                                        key: _ThreadRowKey(entry.key),
                                        child: _landingFade(t, row),
                                      );
                                    }
                                    if (openingRow) {
                                      return KeyedSubtree(
                                        key: _ThreadRowKey(entry.key),
                                        child: _landingFade(t, row),
                                      );
                                    }
                                    return KeyedSubtree(
                                      key: _ThreadRowKey(entry.key),
                                      child: _landingFade(
                                        t,
                                        _commentTail(
                                          entry.key,
                                          ContentFade(
                                            background: t.bg,
                                            opacity: _commentsOpacity,
                                            child: CommentRowInteraction(
                                              highlight: _heldReplies
                                                  .putIfAbsent(
                                                    post.pid,
                                                    () => ValueNotifier(false),
                                                  ),
                                              onLongPress: () =>
                                                  _openPostActions(
                                                    originalPost,
                                                  ),
                                              child: HitSlopRegion(child: row),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                if (_portalLanding &&
                    _pages.isNotEmpty &&
                    _landingSkeletonVisible &&
                    _landingPaintPending)
                  Positioned(
                    top: top + NavOverlay.barHeight,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: FadeTransition(
                        opacity: _skeletonOpacity,
                        child: RepaintBoundary(
                          child: ThreadLandingSkeleton(
                            title: widget.landingTitle ?? widget.title,
                            bars: true,
                            showTitle: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                // 滚动后居中显示标题。
                if (!_portalLanding)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ImageViewerReaderChrome(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _collapsedTitle,
                        builder: (context, collapsed, _) => NavOverlay(
                          titleInset: ThreadPageTokens.inlineTitleInset,
                          inlineTitleStyle: ThreadPageTokens.inlineTitle,
                          leading: ChromeButton(
                            flat: true,
                            icon: AppIcons.back,
                            tooltip: '返回',
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          actions: [
                            ChromeGroup(
                              flat: true,
                              key: const ValueKey('thread-reading-settings'),
                              items: [
                                if (_exhibitHasImages)
                                  ChromeGroupItem(
                                    icon: SolarIconsOutline.galleryWide,
                                    tooltip: '图集',
                                    onPressed: _openGallery,
                                  ),
                                if (_exhibitEntry?.job == MuseumJobState.done)
                                  ChromeGroupItem(
                                    icon: SolarIconsOutline.upload,
                                    tooltip: '分享和导出',
                                    onPressed: () => showMuseumShareSheet(
                                      context,
                                      widget.tid,
                                    ),
                                  ),
                                if (widget.exhibit)
                                  ChromeGroupItem(
                                    icon: SolarIconsBold.archiveCheck,
                                    tooltip: '展签',
                                    selected: true,
                                    onPressed: () => showMuseumSheet(
                                      context,
                                      widget.tid,
                                      inExhibit: true,
                                    ),
                                  )
                                else ...[
                                  ChromeGroupItem(
                                    icon: AppIcons.search,
                                    tooltip: '帖内搜索',
                                    onPressed: _openThreadSearch,
                                  ),
                                  if (museumStore.available)
                                    ChromeGroupItem(
                                      icon: SolarIconsOutline.archiveDown,
                                      tooltip: '入藏',
                                      child: MuseumArchiveIcon(tid: widget.tid),
                                      onPressed: () =>
                                          onMuseumButton(context, widget.tid),
                                    ),
                                  ChromeGroupItem(
                                    icon: AppIcons.webPage,
                                    tooltip: '查看原页面',
                                    onPressed: () => showSourcePage(
                                      context,
                                      threadSourceUrl(
                                        widget.tid,
                                        page: _firstPage,
                                      ),
                                    ),
                                  ),
                                ],
                                ChromeGroupItem(
                                  icon: CupertinoIcons.textformat_size,
                                  tooltip: '阅读设置',
                                  onPressed: () =>
                                      showReadingSettingsSheet(context),
                                ),
                              ],
                            ),
                          ],
                          inlineTitle: _pages.isEmpty
                              ? ''
                              : normalizeDisplayText(
                                  _loadedDetail?.title ?? widget.title,
                                ),
                          scrollOffset: _navOffset,
                          collapseAt: _titleAt,
                          titleVisible: _collapsedTitle,
                          readingProgress: _readingProgress,
                          readingProgressVisible: _chrome.progressVisible,
                          background: t.bg,
                        ),
                      ),
                    ),
                  ),
                if (_quietLayingOut)
                  Positioned.fill(child: ColoredBox(color: t.bg)),
              ],
            );
          },
        ),
        bottomNavigationBar: _pages.isEmpty
            ? null
            : ValueListenableBuilder<bool>(
                valueListenable: _showReadingBar,
                builder: (context, visible, child) => visible
                    ? child!
                    : SizedBox(
                        height: ReadingBar.heightFor(
                          bottomPadding: bottom,
                          threadStyle: true,
                        ),
                      ),
                child: ImageViewerReaderChrome(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _barProgress,
                    child: _toolbar(),
                    builder: (context, progress, child) {
                      final reduced = MediaQuery.disableAnimationsOf(context);
                      return IgnorePointer(
                        ignoring: progress >= 1,
                        child: ExcludeSemantics(
                          excluding: progress >= 1,
                          child: FractionalTranslation(
                            key: const ValueKey('thread-reading-bar-position'),
                            translation: Offset(0, reduced ? 0 : progress),
                            child: Opacity(opacity: 1 - progress, child: child),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
      ),
    );
    final highlightVisible = _searchOpen || _searchHighlightClosing;
    final opacity = _searchOpen
        ? 1.0
        : (1 - _searchHighlightFade.value).clamp(0.0, 1.0);
    final scopedPage = highlightVisible
        ? SearchHighlightScope(
            highlight: SearchHighlight(
              terms: searchTerms(_searchQuery),
              currentSource:
                  _searchSelected >= 0 && _searchSelected < _searchHits.length
                  ? _searchHits[_searchSelected].source
                  : null,
              opacity: opacity,
            ),
            child: page,
          )
        : page;
    return Stack(
      children: [
        ReadingBarAnchor(
          hiddenProgress: _barProgress,
          bottomPadding: bottom,
          reducedMotion: MediaQuery.disableAnimationsOf(context),
          child: scopedPage,
        ),
        if (_searchOpen || _searchSheetLeaving)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ThreadSearchSheet(
              open: _searchOpen,
              onClosed: () {
                if (mounted && _searchSheetLeaving) {
                  _update(() => _searchSheetLeaving = false);
                }
              },
              lastFloor: _searchLastFloor,
              floorsPerPage: _searchFloorsPerPage,
              query: _searchQuery,
              onChanged: (value) {
                _searchQuery = value;
                _scheduleThreadSearch();
              },
              onSubmit: _scheduleThreadSearch,
              onDismiss: _closeThreadSearch,
              progress:
                  _searchScanner?.progress ??
                  ThreadSearchProgress(
                    // 还没读齐时别说「整帖都没有」。
                    _wholeExhibit != null ? .scanning : .idle,
                  ),
              hits: _searchHits,
              selected: _searchSelected,
              height: _searchHeight,
              onHeightChanged: _setSearchHeight,
              positionFloor: _searchPositionFloor,
              onSelect: (index) {
                if (index >= 0 && index < _searchHits.length) {
                  _selectThreadSearchHit(_searchHits[index]);
                }
              },
              onPrevious: () => _moveThreadSearchSelection(-1),
              onNext: () => _moveThreadSearchSelection(1),
              onRetry: _retryThreadSearch,
            ),
          ),
        if (_searchReturnVisible && _searchReturn != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 126 + bottom,
            child: Center(
              child: PressScale(
                onTap: _returnToSearchOrigin,
                pressedColor: t.fill3,
                pressedRadius: AppRadii.md,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    boxShadow: t.shadowE1,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.undo, size: 18, color: t.accent),
                        const SizedBox(width: 7),
                        Text('回到刚才的位置', style: AppType.body),
                        const SizedBox(width: 5),
                        Text(
                          '#${_searchReturn!.floor}',
                          style: AppType.body.copyWith(color: t.text3),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _blockedSourceRow(AppTokens t, ReadingMetrics metrics, Post post) =>
      Row(
        children: [
          AvatarImage(
            url: post.avatarUrl,
            name: post.author,
            size: metrics.avatar,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '已屏蔽 · ${post.author}',
              style: AppType.footnote.copyWith(
                color: t.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (post.floorIsKnown)
            Text(
              '#${post.floor}',
              semanticsLabel: '第 ${post.floor} 楼',
              style: AppType.footnote.copyWith(color: t.text2),
            ),
        ],
      );

  Widget _sourceHighlight(
    BuildContext context,
    AppTokens t,
    int pid,
    double progress,
    Widget child,
  ) {
    final curve = MediaQuery.disableAnimationsOf(context)
        ? Curves.easeOut
        : const Interval(.35, 1, curve: Curves.easeOut);
    final strength = 1 - curve.transform(progress);
    return DecoratedBox(
      key: ValueKey('blocked-source-highlight-$pid'),
      decoration: BoxDecoration(
        color: t.accentFill.withValues(alpha: t.accentFill.a * strength),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: child,
    );
  }

  // The first read retains row widgets built while entries are still being
  // prepared, so a row's place in the card must be read when it paints, not
  // when the row was first built. Every handoff step notifies
  // [_initialViewport]; ordinary updates rebuild the rows anyway.
  // Comments sit on the canvas like the opening post. Only the last one keeps
  // the closing inset, measured again after each staged layout step.
  Widget _commentTail(String key, Widget child) =>
      ValueListenableBuilder<ReadingViewportLayout>(
        valueListenable: _initialViewport,
        child: child,
        builder: (context, _, child) {
          final index = _entryIndices[key] ?? -1;
          final heading =
              _entryIndices[_ThreadReadEntry.headingKey] ?? _entries.length + 1;
          final last = index > heading && _entryAt(index + 1) == null;
          return Padding(
            padding: EdgeInsets.only(
              bottom: last ? ThreadPageTokens.commentsBottom : 0,
            ),
            child: child,
          );
        },
      );

  Widget _initialArrival(Widget? child) => _portalLanding
      ? child!
      : ChhersLoadingTransition(
          overlapExit: true,
          animateOnMount: _animateInitialArrival,
          child: child,
        );

  Widget _landingFade(AppTokens tokens, Widget child) => !_portalLanding
      ? child
      : ContentFade(
          background: tokens.bg,
          opacity: _landingOpacity,
          child: RepaintBoundary(child: child),
        );

  Widget _initialState() {
    if (_loading) {
      return SingleChildScrollView(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top + NavOverlay.barHeight,
        ),
        child: ThreadLandingSkeleton(
          title: widget.landingTitle ?? widget.title,
          bars: _landingSkeletonVisible,
        ),
      );
    }
    final error = _error;
    if (error is PageMessage) {
      return StateView.forMessage(
        error,
        onLogin: () => Navigator.of(context).pushNamed('/login'),
        onPassword: error.fid == null ? null : () => _unlockForum(error.fid!),
        below: _rescue(error),
      );
    }
    if (error != null) {
      return StateView.error(
        error,
        onRetry: () => _loadInitial(useGoto: true, refresh: true),
      );
    }
    return const StateView(icon: AppIcons.comments, message: '这里还没有回复');
  }

  /// 论坛说看不到了,馆藏里正好有一份。
  Widget? _rescue(PageMessage error) =>
      !widget.exhibit &&
          museumGoneReason(error) != null &&
          (museumStore[widget.tid]?.pages ?? 0) > 0
      ? MuseumRescueCard(tid: widget.tid)
      : null;

  /// 眉题:帖子所在版块;只看楼主时一并标出
  String get _eyebrow => [
    if (_exhibitEntry case final entry?)
      museumStore.hallName(entry.hallId)
    else if (_loadedDetail?.forumName case final name?)
      formatForumName(name),
    if (_authorUid != null) '只看楼主',
  ].where((label) => label.isNotEmpty).join('，');

  MuseumEntry? get _exhibitEntry =>
      widget.exhibit ? museumStore[widget.tid] : null;

  /// 上次查过图集的版本;存过新楼再查一次。
  (int, int)? _galleryChecked;
  var _hasGalleryImages = false;

  bool get _exhibitHasImages {
    final entry = _exhibitEntry;
    if (entry == null || entry.images + entry.missingImages == 0) return false;
    final version = (entry.revision, entry.floors);
    if (version != _galleryChecked) {
      _galleryChecked = version;
      unawaited(_checkGallery());
    }
    return _hasGalleryImages;
  }

  Future<void> _checkGallery() async {
    var found = false;
    try {
      found = await museumHasGalleryImages(
        MuseumReader(
          store: museumStore,
          tid: widget.tid,
          dispatch: museumDispatch,
        ),
      );
    } catch (_) {
      // 页面读坏了就不给入口。
    }
    if (mounted && found != _hasGalleryImages) {
      setState(() => _hasGalleryImages = found);
    }
  }

  Widget _heading(AppTokens t) {
    final metrics = ReadingMetrics.of(context);
    final eyebrow = _eyebrow;
    final exhibit = _exhibitEntry;
    final stats = exhibit != null
        ? museumByline(exhibit)
        : [
            if (_loadedDetail?.viewCount case final count? when count > 0)
              '$count 查看',
            if (_replyCount case final count? when count > 0) '$count 回复',
          ].join(' · ');
    return Padding(
      padding: EdgeInsets.fromLTRB(
        metrics.gutter,
        ThreadPageTokens.headingTop,
        metrics.gutter,
        ThreadPageTokens.headingBottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (eyebrow.isNotEmpty) ...[
            _eyebrowTap(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      eyebrow,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: threadEyebrowStyle(t),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    AppIcons.forward,
                    size: ThreadMetrics.metaSize,
                    color: t.accent,
                  ),
                ],
              ),
            ),
            const SizedBox(height: ThreadPageTokens.eyebrowGap),
          ] else if (_portalLanding) ...[
            ThreadHeadingSpace(style: threadEyebrowStyle(t)),
            const SizedBox(height: ThreadPageTokens.eyebrowGap),
          ],
          BalancedTitle(
            _loadedDetail?.title ?? widget.title,
            key: _titleKey,
            style: threadTitleStyle(t, ReadingMetrics.of(context)),
          ),
          if (stats.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: ThreadPageTokens.statsGap),
              child: Text(
                stats,
                style: AppType.footnote.copyWith(
                  color: t.text3,
                  fontFeatures: FeedbackMetrics.tabular,
                ),
              ),
            )
          else if (_portalLanding) ...[
            const SizedBox(height: ThreadPageTokens.statsGap),
            const ThreadHeadingSpace(style: AppType.footnote),
          ],
          if (exhibit != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: MuseumPlaque(tid: widget.tid),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '刷新未完成，已保留当前内容',
                      style: TextStyle(
                        fontSize: AppType.sizeFootnote,
                        color: t.text2,
                      ),
                    ),
                  ),
                  AppButton(
                    label: '重试',
                    variant: AppButtonVariant.plain,
                    onPressed: _loading ? null : _refreshEntireThread,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 藏品页的版块位置是展厅,点了去馆藏首页。
  Widget _eyebrowTap(Widget row) => !widget.exhibit
      ? row
      : PressScale(
          key: const ValueKey('museum-hall'),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const MuseumPage())),
          child: row,
        );

  Widget _loadBeforeControl(BuildContext context, AppTokens t) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    // Only the control needs to rebuild when another route interrupts loading.
    final loading = (ModalRoute.isCurrentOf(context) ?? true) && _loadingBefore;
    return Padding(
      padding: const EdgeInsets.only(bottom: ThreadPageTokens.loadBeforeGap),
      child: SizedBox(
        height: AppSizes.buttonHeight,
        child: Semantics(
          container: loading,
          label: loading ? '正在加载' : null,
          liveRegion: loading,
          excludeSemantics: loading,
          child: AnimatedSwitcher(
            duration: reduced ? AppMotion.reducedFade : AppMotion.loadingIn,
            reverseDuration: reduced
                ? AppMotion.reducedFade
                : AppMotion.loadingOut,
            switchInCurve: AppMotion.contentFadeCurve,
            layoutBuilder: (current, previous) {
              return Stack(
                alignment: Alignment.center,
                children: [
                  for (final child in [...previous, ?current])
                    IgnorePointer(
                      key: child.key,
                      ignoring: child != current,
                      child: ExcludeSemantics(
                        excluding: child != current,
                        child: child,
                      ),
                    ),
                ],
              );
            },
            child: loading
                ? const ChhersLoader(
                    size: ChhersLoaderSize.list,
                    delayed: false,
                  )
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.surface,
                      borderRadius: BorderRadius.circular(AppRadii.full),
                    ),
                    child: AppButton(
                      label: _beforeError == null ? '查看前面的回复' : '加载失败，重试',
                      variant: AppButtonVariant.plain,
                      icon: AppIcons.up,
                      onPressed: _loading || _pendingMode != null
                          ? null
                          : _loadBefore,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  double _endMarkerGap(BuildContext context) {
    var index = _entries.length - 1;
    if (index < 0) return ListEndTokens.markerGap;
    var entry = _entries[index];
    if (index > 0 &&
        entry.kind == _ThreadEntryKind.replies &&
        !_hasReplyExpansion(_remainingReplies(entry.post))) {
      entry = _entries[--index];
    }
    if (entry.kind == _ThreadEntryKind.commentsHeading) {
      return ListEndTokens.markerPadding(ThreadPageTokens.commentHeadingBottom);
    }
    final rowPadding = switch (entry.kind) {
      _ThreadEntryKind.replies =>
        ThreadPageTokens.expansionPadding +
            _expansionTextInset(context, entry.post),
      _ThreadEntryKind.whole ||
      _ThreadEntryKind.footer => ReadingMetrics.threadFooterInset,
      _ThreadEntryKind.blocked => ThreadPageTokens.cardInset,
      _ThreadEntryKind.newReplyDivider => ThreadPageTokens.cardInset,
      _ => 0.0,
    };
    return ListEndTokens.markerPadding(
      ThreadPageTokens.commentsBottom + rowPadding,
    );
  }

  double _expansionTextInset(BuildContext context, Post post) =>
      centeredLabelBottomInset(
        context,
        _replyExpansionLabel(post, _remainingReplies(post)),
        ThreadPageTokens.expansionLabel,
        ThreadPageTokens.expansionHeight,
      );

  Widget _tail(BuildContext context, AppTokens t, double barHeight) => Padding(
    padding: EdgeInsets.fromLTRB(
      ListEndTokens.markerGap,
      _endMarkerGap(context),
      ListEndTokens.markerGap,
      barHeight,
    ),
    child: Center(
      child: !_loading && _tailError != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _failedUpdatePage == null ? '后面的讨论暂时没有加载出来' : '暂时无法检查新回复',
                  style: TextStyle(
                    fontSize: AppType.sizeFootnote,
                    color: t.text2,
                  ),
                ),
                AppButton(
                  label: '重试',
                  variant: AppButtonVariant.plain,
                  onPressed: _failedUpdatePage == null
                      ? () => _append(retry: true)
                      : _checkTailForUpdates,
                ),
              ],
            )
          : _exhibitEntry != null && !_hasNext && !_loading
          ? Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                museumEndLabel(
                  _exhibitEntry!.savedAt ?? _exhibitEntry!.archivedAt,
                ),
                textAlign: TextAlign.center,
                style: AppType.footnote.copyWith(color: t.text3),
              ),
            )
          : ReadingListEnd(loading: _loading, exhausted: !_hasNext),
    ),
  );

  Widget _withResumeMarker(_ThreadReadEntry entry, Widget card) {
    if (!_quietResume || !entry.isStart || entry.post.pid != _resumeAnchorPid) {
      return card;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // In the list, so it scrolls away with the content.
        SizedBox(
          key: _resumeMarkerKey,
          height: 58,
          width: double.infinity,
          child: const Center(child: ReadingListEnd(label: '上次读到这里')),
        ),
        card,
      ],
    );
  }

  Future<void> _refreshFavoriteCount() async {
    final generation = _generation;
    try {
      final fresh = await _readAs(null, 1, refresh: true);
      if (!mounted ||
          generation != _generation ||
          fresh.tid != widget.tid ||
          fresh.favoriteCount == null) {
        return;
      }
      final detail = _loadedDetail;
      if (detail == null) return;
      _update(
        () => _loadedDetail = ThreadDetail(
          tid: detail.tid,
          cookiePrefix: detail.cookiePrefix,
          fid: detail.fid,
          forumName: detail.forumName,
          title: detail.title,
          posts: detail.posts,
          viewCount: detail.viewCount,
          replyCount: detail.replyCount,
          favoriteCount: fresh.favoriteCount,
          poll: detail.poll,
          page: detail.page,
        ),
      );
    } catch (_) {
      // A count refresh must not turn a confirmed favorite into a failed action.
    }
  }

  /// 底部阅读工具栏:"写回复…"输入胶囊 + 评论数 / 回到顶部圆钮
  Widget _toolbar() => ValueListenableBuilder<bool>(
    valueListenable: _inComments,
    builder: (context, inComments, _) => widget.exhibit
        ? MuseumExhibitBar(
            gone:
                museumStore[widget.tid]?.status.state == MuseumStatusState.gone,
            onOriginal: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    ThreadDetailPage(tid: widget.tid, title: widget.title),
              ),
            ),
            onSearch: _openThreadSearch,
            count: _replyCount,
            inComments: inComments,
            onShowComments: _showComments,
            onBackToTop: _backToTop,
          )
        : FavoriteActionBuilder(
            target: FavoriteTarget(
              type: FavoriteType.thread,
              targetId: widget.tid,
              title: _loadedDetail?.title ?? widget.title,
            ),
            onChanged: _refreshFavoriteCount,
            builder: (context, favorited, busy, toggle) => ReadingBar(
              placeholder: '写回复…',
              threadStyle: true,
              onCompose: () => _openComposer(null),
              count: _replyCount,
              inComments: inComments,
              onShowComments: _showComments,
              onBackToTop: _backToTop,
              favorited: favorited,
              favoriteCount: _loadedDetail?.favoriteCount,
              favoriteBusy: busy,
              onToggleFavorite: toggle,
            ),
          ),
  );
}

String _postLocationUrl(int tid, int pid) => ChhUrls.forumIndex()
    .replace(
      queryParameters: {
        'mod': 'redirect',
        'goto': 'findpost',
        'ptid': '$tid',
        'pid': '$pid',
      },
    )
    .toString();

enum _ThreadEntryKind {
  whole,
  header,
  block,
  imageStack,
  footer,
  blocked,
  newReplyDivider,
  commentsHeading,
  replies,
}

class _FirstThreadRead {
  _FirstThreadRead(
    this.detail,
    this.reading, {
    required this.coverage,
    required this.cached,
    required this.initialRowLimit,
  });

  final ThreadDetail detail;
  final ThreadPageReading reading;
  final _ThreadCoverage? coverage;
  final bool cached;
  final int? initialRowLimit;
  final prepared = Completer<void>();
  bool layoutReported = false;
  bool positioning = false;
}

class _ThreadReadEntry {
  final Post post;
  final _ThreadEntryKind kind;
  final ContentBlock? block;
  final ImageStackGroup? imageStack;
  final List<SiteLinkBlock>? siteLinks;
  final bool linksGrouped;
  final bool linkGroupStart;
  final bool linkGroupEnd;
  final int blockIndex;
  final List<String> gallery;
  final int imageIndex;
  final bool nested;
  final bool firstContent;
  const _ThreadReadEntry(
    this.post,
    this.kind, {
    this.block,
    this.imageStack,
    this.siteLinks,
    this.linksGrouped = false,
    this.linkGroupStart = true,
    this.linkGroupEnd = true,
    this.blockIndex = -1,
    this.gallery = const [],
    this.imageIndex = 0,
    this.nested = false,
    this.firstContent = false,
  });
  const _ThreadReadEntry.divider(this.post)
    : kind = _ThreadEntryKind.newReplyDivider,
      block = null,
      imageStack = null,
      siteLinks = null,
      linksGrouped = false,
      linkGroupStart = true,
      linkGroupEnd = true,
      blockIndex = -1,
      gallery = const [],
      imageIndex = 0,
      nested = false,
      firstContent = false;
  bool get isStart =>
      kind == _ThreadEntryKind.whole ||
      kind == _ThreadEntryKind.header ||
      kind == _ThreadEntryKind.blocked;

  /// 评论区标题的键与首条评论无关,切换查看方式时标题保持同一个元素
  static const headingKey = 'comments-heading';

  String get key => switch (kind) {
    _ThreadEntryKind.newReplyDivider => 'new-reply-divider',
    _ThreadEntryKind.whole => 'post-${post.pid}',
    _ThreadEntryKind.commentsHeading => headingKey,
    _ => 'post-${post.pid}-${kind.name}-$blockIndex',
  };
}

/// 进入只看楼主前的已读楼层
class _ReadSnapshot {
  final Map<int, ThreadDetail> pages;
  final bool hasNext;
  final ThreadDetail? loadedDetail;
  const _ReadSnapshot(this.pages, this.hasNext, this.loadedDetail);

  /// 作者视图页码与普通页不同，只按 PID 更新快照中已解锁的楼层。
  _ReadSnapshot withPost(Post post) {
    ThreadDetail replace(ThreadDetail detail) {
      if (!detail.posts.any((p) => p.pid == post.pid)) return detail;
      return ThreadDetail(
        tid: detail.tid,
        cookiePrefix: detail.cookiePrefix,
        fid: detail.fid,
        forumName: detail.forumName,
        title: detail.title,
        viewCount: detail.viewCount,
        replyCount: detail.replyCount,
        favoriteCount: detail.favoriteCount,
        poll: detail.poll,
        posts: [for (final p in detail.posts) p.pid == post.pid ? post : p],
        page: detail.page,
      );
    }

    return _ReadSnapshot(
      pages.map((page, detail) => MapEntry(page, replace(detail))),
      hasNext,
      loadedDetail == null ? null : replace(loadedDetail!),
    );
  }
}

// Keep the list child's identity distinct from the inner focus/inspection key.
class _ThreadRowKey extends ValueKey<String> {
  const _ThreadRowKey(super.value);
}
