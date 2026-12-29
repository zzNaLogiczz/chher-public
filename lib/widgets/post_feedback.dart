import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/display_time.dart';
import '../data/rating_repository.dart';
import '../di.dart' show ratingRepo;
import '../pages/source_page_drawer.dart';
import 'package:motor/motor.dart';
import '../ui/hit_slop.dart';

import '../design/loading_tokens.dart';
import '../design/feedback.dart';
import '../design/surfaces.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/thread_tokens.dart';
import '../models/models.dart';
import '../parser/space_parser.dart' show UserGroupPermissions;
import '../search/thread_search_highlight.dart';
import '../ui/press.dart';
import 'avatar_image.dart';
import 'print_scope.dart';
import 'chhers_loader.dart';

/// Keeps notification feedback in the panel’s own palette.
class PostFeedbackHighlight extends InheritedWidget {
  final double strength;
  const PostFeedbackHighlight({
    super.key,
    required this.strength,
    required super.child,
  });

  static Color backgroundOf(
    BuildContext context,
    Color original, {
    Color? emphasis,
  }) {
    final highlight = context
        .dependOnInheritedWidgetOfExactType<PostFeedbackHighlight>();
    if (highlight == null || highlight.strength == 0) return original;
    final t = AppTokens.of(context);
    final base = Color.alphaBlend(original, t.bg);
    final target = Color.alphaBlend(emphasis ?? t.fill3, base);
    return Color.lerp(base, target, highlight.strength)!;
  }

  @override
  bool updateShouldNotify(PostFeedbackHighlight oldWidget) =>
      strength != oldWidget.strength;
}

// Participation is metadata, not a score type. Unknown summaries stay intact.
List<RatingSummaryItem> _scores(PostRating rating) =>
    rating.items.where((item) => item.label != '参与人数').toList();
bool _hasRating(PostRating? rating) => rating != null && !rating.isEmpty;
bool _negative(String score) => RegExp(r'^\s*[-−]').hasMatch(score);

bool canReplyToComment(
  Post post, {
  required bool loggedIn,
  UserGroupPermissions? permissions,
}) =>
    loggedIn &&
    post.actions.commentUrl != null &&
    permissions?.canComment != false;

final _scoreSignSpacing = RegExp(r'^(\s*[+−-])\s+(?=\d)');
String _displayScore(String score) =>
    score.replaceFirstMapped(_scoreSignSpacing, (match) => match[1]!);

TextStyle _effectiveRatingTextStyle(BuildContext context, TextStyle style) =>
    DefaultTextStyle.of(context).style
        .merge(style)
        .merge(
          TextStyle(
            fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
            height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
            letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
            wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
          ),
        );

class OpeningFeedback extends StatelessWidget {
  final PostRating? rating;
  final List<PostComment> comments;
  final RatingRepository? repository;
  final bool canReply;
  final Future<void> Function(PostComment comment)? onReply;
  final String? highlightedCommentId;
  const OpeningFeedback({
    super.key,
    this.rating,
    this.comments = const [],
    this.repository,
    this.canReply = false,
    this.onReply,
    this.highlightedCommentId,
  });

  @override
  Widget build(BuildContext context) => _FeedbackCards(
    rating: rating,
    comments: comments,
    opening: true,
    repository: repository,
    canReply: canReply,
    onReply: onReply,
    highlightedCommentId: highlightedCommentId,
  );
}

class FloorFeedback extends StatelessWidget {
  final PostRating? rating;
  final List<PostComment> comments;
  final bool canReply;
  final Future<void> Function(PostComment comment)? onReply;
  final String? highlightedCommentId;
  const FloorFeedback({
    super.key,
    this.rating,
    this.comments = const [],
    this.canReply = false,
    this.onReply,
    this.highlightedCommentId,
  });

  @override
  Widget build(BuildContext context) => _FeedbackCards(
    rating: rating,
    comments: comments,
    opening: false,
    canReply: canReply,
    onReply: onReply,
    highlightedCommentId: highlightedCommentId,
  );
}

class _FeedbackCards extends StatelessWidget {
  final RatingRepository? repository;
  final PostRating? rating;
  final List<PostComment> comments;
  final bool opening;
  final bool canReply;
  final Future<void> Function(PostComment comment)? onReply;
  final String? highlightedCommentId;
  const _FeedbackCards({
    required this.rating,
    required this.comments,
    required this.opening,
    this.repository,
    this.canReply = false,
    this.onReply,
    this.highlightedCommentId,
  });

  @override
  Widget build(BuildContext context) {
    final hasRating = _hasRating(rating);
    if (!hasRating && comments.isEmpty) return const SizedBox.shrink();
    return HitSlopRegion(
      child: Padding(
        padding: EdgeInsets.only(
          top: hasRating
              ? FeedbackMetrics.ratingTop
              : opening
              ? FeedbackMetrics.openingTop
              : FeedbackMetrics.floorTop,
          bottom: FeedbackMetrics.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasRating)
              _RatingFeedback(
                rating: rating!,
                opening: opening,
                repository: repository,
              ),
            if (hasRating && comments.isNotEmpty)
              SizedBox(
                height: opening
                    ? FeedbackMetrics.cardGap
                    : FeedbackMetrics.floorCardGap,
              ),
            if (comments.isNotEmpty)
              _CommentsCard(
                comments: comments,
                opening: opening,
                canReply: canReply,
                onReply: onReply,
                highlightedCommentId: highlightedCommentId,
              ),
          ],
        ),
      ),
    );
  }
}

class _RatingFeedback extends StatelessWidget {
  final PostRating rating;
  final bool opening;
  final RatingRepository? repository;
  const _RatingFeedback({
    required this.rating,
    this.opening = false,
    this.repository,
  });

  @override
  Widget build(BuildContext context) {
    final participants = rating.participants;
    if (!opening &&
        rating.entries.length == 1 &&
        (participants == null || participants == 1)) {
      final score = _scores(rating).singleOrNull;
      if (score?.value != null) {
        return _SingleRatingCapsule(
          entry: rating.entries.single,
          label: score!.label,
        );
      }
    }
    return _RatingCard(
      key: const PageStorageKey('rating-card'),
      rating: rating,
      opening: opening,
      repository: repository,
    );
  }
}

class _RatingCard extends StatefulWidget {
  final PostRating rating;
  final bool opening;
  final RatingRepository? repository;
  const _RatingCard({
    super.key,
    required this.rating,
    required this.opening,
    this.repository,
  });
  @override
  State<_RatingCard> createState() => _RatingCardState();
}

class _RatingCardState extends State<_RatingCard> {
  bool _expanded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _expanded =
        PageStorage.maybeOf(context)?.readState(context) as bool? ?? false;
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    PageStorage.maybeOf(context)?.writeState(context, _expanded);
  }

  Widget _row(RatingEntry entry, int index) => _RatingRow(
    key: PageStorageKey((index, entry.user, entry.score, entry.reason)),
    entry: entry,
    rating: widget.rating,
    repository: widget.repository,
    opening: widget.opening,
  );

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final opening = widget.opening;
    final entries = widget.rating.entries;
    final fold = opening
        ? FeedbackMetrics.openingFold
        : FeedbackMetrics.compactFold;
    final inset = opening
        ? FeedbackMetrics.inset
        : FeedbackMetrics.compactInset;
    return Container(
      decoration: AppFaces.well(
        t,
        color: PostFeedbackHighlight.backgroundOf(
          context,
          AppFaces.canvasWell(t),
          emphasis: opening ? t.accentFill : t.green.withValues(alpha: .10),
        ),
      ),
      padding: opening
          ? const EdgeInsets.symmetric(vertical: FeedbackMetrics.smallGap)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: inset,
              vertical: opening ? 0 : FeedbackMetrics.floorHeaderVPad,
            ),
            child: _RatingHeader(rating: widget.rating, opening: opening),
          ),
          if (entries.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: inset,
                vertical: opening ? 0 : FeedbackMetrics.tinyGap,
              ),
              child: Column(
                children: [
                  for (var i = 0; i < entries.length && i < fold; i++)
                    _row(entries[i], i),
                  _Reveal(
                    open: _expanded || PrintScope.of(context),
                    child: Column(
                      children: [
                        for (var i = fold; i < entries.length; i++)
                          _row(entries[i], i),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (entries.length > fold && !PrintScope.of(context))
            _ExpandButton(
              expanded: _expanded,
              label: _expanded
                  ? '收起'
                  : opening
                  ? '其余 ${entries.length - fold} 人'
                  : '展开全部 ${entries.length} 条评分',
              color: ThreadTokens.score(t),
              onTap: _toggle,
            ),
        ],
      ),
    );
  }
}

class _RatingHeader extends StatelessWidget {
  final PostRating rating;
  final bool opening;
  const _RatingHeader({required this.rating, required this.opening});
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final items = _scores(rating);
    final participants = rating.participants;
    final summaries = [
      for (final item in items)
        if (item.value != null)
          _SummaryNumber(
            value: item.value!,
            label: item.label,
            opening: opening,
          )
        else
          Text(
            item.label,
            style: TextStyle(
              fontSize: opening
                  ? FeedbackMetrics.summaryLabelSize
                  : FeedbackMetrics.floorSummaryLabelSize,
              color: opening ? t.text3 : ThreadTokens.score(t),
            ),
          ),
      if (participants != null)
        _SummaryNumber(
          value: '$participants',
          label: '人评分',
          opening: opening,
          separated: opening && items.isNotEmpty,
        ),
    ];
    final avatars = _AvatarStack(rating: rating, opening: opening);
    if (!opening) {
      return Wrap(
        spacing: FeedbackMetrics.headerGap,
        runSpacing: FeedbackMetrics.tinyGap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [...summaries, avatars],
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: FeedbackMetrics.headerHeight,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runAlignment: WrapAlignment.center,
        spacing: FeedbackMetrics.gap,
        runSpacing: FeedbackMetrics.tinyGap,
        children: [
          Wrap(
            spacing: FeedbackMetrics.gap,
            runSpacing: FeedbackMetrics.tinyGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: summaries,
          ),
          avatars,
        ],
      ),
    );
  }
}

class _SummaryNumber extends StatelessWidget {
  final String value;
  final String label;
  final bool opening;
  final bool separated;
  const _SummaryNumber({
    this.separated = false,
    required this.value,
    required this.label,
    required this.opening,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final participants = label == '人评分';
    final labelColor = opening
        ? t.text3
        : participants
        ? ThreadTokens.participants(t)
        : t.text2;
    final scoreColor = opening ? t.green : ThreadTokens.score(t);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: separated ? '· $value' : value,
            style: TextStyle(
              letterSpacing: opening ? 0 : null,
              fontSize: opening
                  ? FeedbackMetrics.summarySize
                  : FeedbackMetrics.floorSummarySize,
              fontWeight: opening && participants
                  ? FontWeight.w400
                  : FontWeight.w600,
              color: participants
                  ? labelColor
                  : _negative(value)
                  ? t.red
                  : scoreColor,
              fontFeatures: FeedbackMetrics.tabular,
            ),
          ),
          TextSpan(
            text: ' $label',
            style: TextStyle(
              letterSpacing: opening ? 0 : null,
              fontSize: opening
                  ? FeedbackMetrics.summaryLabelSize
                  : FeedbackMetrics.floorSummaryLabelSize,
              color: labelColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _RatingRow extends StatefulWidget {
  final RatingEntry entry;
  final bool opening;
  final PostRating rating;
  final RatingRepository? repository;
  const _RatingRow({
    super.key,
    required this.entry,
    required this.rating,
    this.repository,
    this.opening = false,
  });

  @override
  State<_RatingRow> createState() => _RatingRowState();
}

class _RatingRowState extends State<_RatingRow> {
  bool _expanded = false;
  Object? _measurementKey;
  bool _truncated = false;
  bool _loading = false;
  bool _failed = false;
  String? _fullReason;
  bool _fadeArrival = false;
  int _requestGeneration = 0;
  RatingRepository get _repo => widget.repository ?? ratingRepo;

  void _restoreDetails() {
    if (!isRatingReasonTruncated(widget.entry.reason)) return;
    _fullReason = _repo.cached(widget.rating)?.reasonFor(widget.entry);
    _failed =
        _repo.hasAttempted(widget.rating) &&
        !_repo.isLoading(widget.rating) &&
        _fullReason == null;
    // Reattach only to an already-started read after lazy scroll disposal.
    if (_expanded && _repo.isLoading(widget.rating) && !_loading) {
      _loadDetails();
    }
  }

  Future<void> _loadDetails() async {
    if (_loading || _fullReason != null || _failed) return;
    final cached = _repo.cached(widget.rating);
    if (cached != null ||
        (_repo.hasAttempted(widget.rating) &&
            !_repo.isLoading(widget.rating))) {
      _fullReason = cached?.reasonFor(widget.entry);
      _failed = _fullReason == null;
      return;
    }
    _loading = true;
    final generation = _requestGeneration;
    final result = await _repo.load(widget.rating);
    if (!mounted || generation != _requestGeneration) return;
    setState(() {
      _loading = false;
      _fullReason = result?.reasonFor(widget.entry);
      _failed = _fullReason == null;
      _fadeArrival = _expanded && _fullReason != null;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.key is PageStorageKey) {
      _expanded =
          PageStorage.maybeOf(context)?.readState(context) as bool? ?? false;
    }
    _restoreDetails();
  }

  @override
  void didUpdateWidget(covariant _RatingRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((
          oldWidget.rating.tid,
          oldWidget.rating.pid,
          oldWidget.entry.user,
          oldWidget.entry.score,
          oldWidget.entry.reason,
          oldWidget.repository,
        ) !=
        (
          widget.rating.tid,
          widget.rating.pid,
          widget.entry.user,
          widget.entry.score,
          widget.entry.reason,
          widget.repository,
        )) {
      _requestGeneration++;
      _loading = false;
      _failed = false;
      _fullReason = null;
      _fadeArrival = false;
      _restoreDetails();
    }
  }

  bool _isTruncated(String reason, TextStyle style, double width) {
    final effectiveStyle = _effectiveRatingTextStyle(context, style);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final key = (reason, effectiveStyle, width, scaler, direction, locale);
    if (_measurementKey != key) {
      final painter = TextPainter(
        text: TextSpan(text: reason, style: effectiveStyle),
        textDirection: direction,
        textScaler: scaler,
        locale: locale,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: width);
      _truncated = reason.isNotEmpty && painter.didExceedMaxLines;
      painter.dispose();
      _measurementKey = key;
    }
    return _truncated;
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
      _fadeArrival = false;
      if (_expanded && isRatingReasonTruncated(widget.entry.reason)) {
        _loadDetails();
      }
    });
    if (widget.key is PageStorageKey) {
      PageStorage.maybeOf(context)?.writeState(context, _expanded);
    }
  }

  Widget _reasonBody(AppTokens t, String original) {
    final serverTruncated = isRatingReasonTruncated(original);
    final uri = _repo.detailsUrl(widget.rating);
    return _RatingReasonResize(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              Padding(
                // The indicator owns a fixed gutter, never another text line.
                padding: EdgeInsets.only(
                  right: serverTruncated
                      ? FeedbackMetrics.reasonLoadingGutter
                      : 0,
                ),
                child: ExcludeSemantics(
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_fullReason),
                    tween: Tween(begin: _fadeArrival ? 0 : 1, end: 1),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? AppMotion.reducedFade
                        : AppMotion.fade,
                    builder: (context, opacity, _) => Text(
                      _fullReason ?? original,
                      style: TextStyle(
                        fontSize: FeedbackMetrics.reasonSize,
                        height: FeedbackMetrics.reasonHeight,
                        color: t.text2.withValues(alpha: opacity),
                      ),
                    ),
                  ),
                ),
              ),
              if (serverTruncated)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: ChhersSpinner(
                    active: _loading,
                    size: LoadingTokens.input,
                  ),
                ),
            ],
          ),
          if (_failed && uri != null)
            Align(
              alignment: Alignment.centerLeft,
              child: PressHighlight(
                onTap: () => showSourcePage(context, uri),
                color: t.pressed,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: FeedbackMetrics.touchTarget,
                  ),
                  child: Align(
                    widthFactor: 1,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '在网页中查看',
                      style: TextStyle(
                        fontSize: FeedbackMetrics.labelSize,
                        color: t.text3,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final entry = widget.entry;
    final opening = widget.opening;
    final score = _displayScore(entry.score);
    final reason = entry.reason?.trim() ?? '';
    final size = opening
        ? FeedbackMetrics.rowSize
        : FeedbackMetrics.capsuleSize;
    final avatarSize = opening
        ? FeedbackMetrics.rowAvatar
        : FeedbackMetrics.smallAvatar;
    final gap = opening ? FeedbackMetrics.rowGap : FeedbackMetrics.gap;
    final scoreWidth = opening
        ? FeedbackMetrics.scoreWidth
        : FeedbackMetrics.compactScoreWidth;
    final reasonStyle = TextStyle(
      fontSize: size,
      height: opening ? FeedbackMetrics.metaHeight : null,
      color: t.text2,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final userWidth = (constraints.maxWidth * FeedbackMetrics.userFraction)
            .clamp(
              0.0,
              opening
                  ? FeedbackMetrics.userWidth
                  : FeedbackMetrics.compactUserWidth,
            );
        final reasonWidth =
            (constraints.maxWidth -
                    avatarSize -
                    userWidth -
                    scoreWidth -
                    gap * 3)
                .clamp(0.0, double.infinity);
        final truncated =
            isRatingReasonTruncated(reason) ||
            _isTruncated(reason, reasonStyle, reasonWidth);
        final print = PrintScope.of(context);
        final open = truncated && (_expanded || print);
        final body = Padding(
          padding: EdgeInsets.symmetric(
            vertical: opening
                ? FeedbackMetrics.rowPadding
                : FeedbackMetrics.compactRowPadding,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExcludeSemantics(
                excluding: _failed,
                child: Row(
                  children: [
                    _Avatar(
                      url: entry.avatarUrl,
                      name: entry.user,
                      size: avatarSize,
                    ),
                    SizedBox(width: gap),
                    SizedBox(
                      width: userWidth,
                      child: Text(
                        entry.user,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: size,
                          height: opening ? FeedbackMetrics.metaHeight : null,
                          fontWeight: FontWeight.w600,
                          color: t.text,
                        ),
                      ),
                    ),
                    SizedBox(width: gap),
                    SizedBox(
                      width: scoreWidth,
                      child: Text(
                        score,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: size,
                          height: opening ? FeedbackMetrics.metaHeight : null,
                          fontWeight: opening
                              ? FontWeight.w600
                              : FontWeight.w700,
                          fontFeatures: FeedbackMetrics.tabular,
                          color: _negative(score)
                              ? t.red
                              : opening
                              ? t.green
                              : ThreadTokens.score(t),
                        ),
                      ),
                    ),
                    SizedBox(width: gap),
                    Expanded(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: open ? 0 : 1, end: open ? 0 : 1),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? AppMotion.reducedFade
                            : AppMotion.fade,
                        builder: (context, opacity, _) => Text(
                          reason,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: reasonStyle.copyWith(
                            color: t.text2.withValues(alpha: opacity),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _Reveal(
                open: open,
                child: SizedBox(
                  width: double.infinity,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: avatarSize + gap,
                      top: FeedbackMetrics.reasonTop,
                    ),
                    child: _reasonBody(t, reason),
                  ),
                ),
              ),
            ],
          ),
        );
        if (!truncated || print) return body;
        return HitSlopTarget(
          enabled: true,
          slop: EdgeInsets.symmetric(
            vertical:
                (FeedbackMetrics.touchTarget -
                    (opening
                        ? FeedbackMetrics.stripHeight
                        : FeedbackMetrics.compactRowHeight)) /
                2,
          ),
          child: Semantics(
            container: true,
            button: true,
            expanded: open,
            label: '${entry.user} $score ${_fullReason ?? reason}',
            hint: open ? '收起附言' : '展开附言',
            value: _loading ? '正在读取完整附言' : null,
            liveRegion: _loading,
            onTap: _toggle,
            explicitChildNodes: _failed,
            child: PressHighlight(
              onTap: _toggle,
              color: t.pressed,
              borderRadius: BorderRadius.circular(
                opening
                    ? FeedbackMetrics.ratingRowRadius
                    : FeedbackMetrics.compactRatingRowRadius,
              ),
              child: ExcludeSemantics(excluding: !_failed, child: body),
            ),
          ),
        );
      },
    );
  }
}

class _SingleRatingCapsule extends StatelessWidget {
  final RatingEntry entry;
  final String label;
  const _SingleRatingCapsule({required this.entry, required this.label});

  double _textWidth(BuildContext context, String text, TextStyle style) =>
      TextPainter.computeWidth(
        text: TextSpan(
          text: text,
          style: _effectiveRatingTextStyle(context, style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        maxLines: 1,
      );

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final reason = entry.reason?.trim();
    final score = '${_displayScore(entry.score)} $label';
    final scoreStyle = TextStyle(
      fontSize: FeedbackMetrics.rowSize,
      fontWeight: FontWeight.w600,
      color: _negative(score) ? t.red : ThreadTokens.score(t),
      fontFeatures: FeedbackMetrics.tabular,
    );
    final nameStyle = TextStyle(
      fontSize: FeedbackMetrics.rowSize,
      fontWeight: FontWeight.w600,
      color: t.text,
    );
    final avatar = _Avatar(
      url: entry.avatarUrl,
      name: entry.user,
      size: FeedbackMetrics.floorAvatar,
    );
    final scoreText = Text(
      score,
      maxLines: 1,
      softWrap: false,
      style: scoreStyle,
    );
    const gap = SizedBox(width: FeedbackMetrics.gap);
    return Container(
      key: const ValueKey('single-rating-capsule'),
      constraints: const BoxConstraints(minHeight: FeedbackMetrics.stripHeight),
      padding: const EdgeInsets.symmetric(horizontal: FeedbackMetrics.gap),
      decoration: AppFaces.well(
        t,
        color: PostFeedbackHighlight.backgroundOf(
          context,
          AppFaces.canvasWell(t),
          emphasis: t.green.withValues(alpha: .10),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final requiredWidth =
              FeedbackMetrics.floorAvatar +
              FeedbackMetrics.gap +
              _textWidth(context, score, scoreStyle);
          final availableWidth = width - requiredWidth;
          final nameWidth = _textWidth(context, entry.user, nameStyle).clamp(
            0.0,
            (availableWidth - FeedbackMetrics.gap).clamp(
              0.0,
              width * FeedbackMetrics.stripUserFraction,
            ),
          );
          final nameSpace = nameWidth > 0 ? nameWidth + FeedbackMetrics.gap : 0;
          final reasonWidth = availableWidth - nameSpace - FeedbackMetrics.gap;
          final hasReason = reason != null && reason.isNotEmpty;
          final reasonStyle = TextStyle(
            fontSize: FeedbackMetrics.rowSize,
            color: t.text2,
          );
          // Large type and narrow nested columns must not drop a scorer or reason.
          if (nameWidth == 0 ||
              (hasReason &&
                  reasonWidth < FeedbackMetrics.stripMinReasonWidth)) {
            return Padding(
              padding: const EdgeInsets.symmetric(
                vertical: FeedbackMetrics.smallGap,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: FeedbackMetrics.gap,
                    runSpacing: FeedbackMetrics.tinyGap,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      avatar,
                      Text(entry.user, style: nameStyle),
                      FittedBox(fit: BoxFit.scaleDown, child: scoreText),
                    ],
                  ),
                  if (hasReason) Text(reason, style: reasonStyle),
                ],
              ),
            );
          }
          return Row(
            children: [
              avatar,
              gap,
              SizedBox(
                width: nameWidth,
                child: Text(
                  entry.user,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: nameStyle,
                ),
              ),
              gap,
              scoreText,
              if (hasReason) ...[
                gap,
                Expanded(
                  child: Text(
                    reason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: reasonStyle,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _CommentsCard extends StatefulWidget {
  final List<PostComment> comments;
  final bool opening;
  final bool canReply;
  final Future<void> Function(PostComment comment)? onReply;
  final String? highlightedCommentId;
  const _CommentsCard({
    required this.comments,
    required this.opening,
    this.canReply = false,
    this.onReply,
    this.highlightedCommentId,
  });
  @override
  State<_CommentsCard> createState() => _CommentsCardState();
}

class _CommentsCardState extends State<_CommentsCard> {
  bool _expanded = false;
  String? _focusedId;
  Timer? _focusFade;
  int _highlightEpoch = 0;
  final _rowKeys = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _focusedId = widget.highlightedCommentId;
    _expanded = widget.highlightedCommentId != null;
  }

  @override
  void didUpdateWidget(_CommentsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final highlighted = widget.highlightedCommentId;
    if (highlighted != null && highlighted != oldWidget.highlightedCommentId) {
      _focus(highlighted);
    }
  }

  @override
  void dispose() {
    _focusFade?.cancel();
    super.dispose();
  }

  String _keyOf(PostComment comment, {bool forLookup = false}) {
    final index = widget.comments.indexOf(comment);
    return comment.id ?? (forLookup ? 'index-$index' : 'index-$index');
  }

  PostComment? _targetFor(PostComment comment) {
    if (comment.replyToUid == null) return null;
    final index = widget.comments.indexOf(comment);
    return widget.comments.indexed
        .where((entry) => entry.$1 > index)
        .where((entry) => entry.$2.uid == comment.replyToUid)
        .map((entry) => entry.$2)
        .firstOrNull;
  }

  void _focus(String? id) {
    if (id == null || _indexOf(id) < 0) return;
    final index = _indexOf(id);
    if (index >= FeedbackMetrics.compactFold) _expanded = true;
    final epoch = ++_highlightEpoch;
    _focusFade?.cancel();
    _focusFade = Timer(AppMotion.noticeHighlightDuration, () {
      if (mounted && epoch == _highlightEpoch) {
        setState(() => _focusedId = null);
      }
    });
    setState(() => _focusedId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final target = _rowKeys[id]?.currentContext;
      if (target == null || !target.mounted) return;
      await Scrollable.ensureVisible(
        target,
        alignment: .2,
        duration: MediaQuery.disableAnimationsOf(target)
            ? Duration.zero
            : AppMotion.revealDuration,
        curve: AppMotion.revealCurve,
      );
    });
  }

  int _indexOf(String id) => widget.comments.indexWhere(
    (comment) => _keyOf(comment, forLookup: true) == id,
  );

  Widget _row(PostComment comment) {
    final keyId = _keyOf(comment);
    final target = _targetFor(comment);
    return _CommentRow(
      key: _rowKeys.putIfAbsent(keyId, GlobalKey.new),
      comment: comment,
      highlighted: _focusedId == keyId,
      canReply: widget.canReply && widget.onReply != null,
      onReply: widget.onReply == null
          ? null
          : () async {
              await widget.onReply!(comment);
              if (!mounted) return;
              final first = widget.comments.firstOrNull;
              if (first != null) _focus(_keyOf(first, forLookup: true));
            },
      target: target,
      onTarget: target == null ? null : () => _focus(target.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        widget.opening ? FeedbackMetrics.inset : FeedbackMetrics.compactInset,
        FeedbackMetrics.compactInset,
        widget.opening ? FeedbackMetrics.inset : FeedbackMetrics.compactInset,
        FeedbackMetrics.tinyGap,
      ),
      decoration: AppFaces.well(
        t,
        color: PostFeedbackHighlight.backgroundOf(
          context,
          AppFaces.canvasWell(t),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '点评 ${widget.comments.length}',
            style: TextStyle(
              height: widget.opening ? FeedbackMetrics.metaHeight : null,
              fontSize: widget.opening
                  ? FeedbackMetrics.rowSize
                  : FeedbackMetrics.labelSize,
              fontWeight: FontWeight.w600,
              color: t.text3,
            ),
          ),
          if (widget.opening) const SizedBox(height: FeedbackMetrics.smallGap),
          for (final comment in widget.comments.take(
            FeedbackMetrics.compactFold,
          ))
            _row(comment),
          _Reveal(
            open: _expanded || PrintScope.of(context),
            child: Column(
              children: [
                for (final comment in widget.comments.skip(
                  FeedbackMetrics.compactFold,
                ))
                  _row(comment),
              ],
            ),
          ),
          if (widget.comments.length > FeedbackMetrics.compactFold &&
              !PrintScope.of(context)) ...[
            if (widget.opening) const SizedBox(height: FeedbackMetrics.tinyGap),
            _ExpandButton(
              quiet: widget.opening,
              expanded: _expanded,
              label: _expanded ? '收起' : '展开全部 ${widget.comments.length} 条点评',
              color: widget.opening ? t.text2 : t.accent,
              onTap: () => setState(() => _expanded = !_expanded),
            ),
          ],
        ],
      ),
    );
  }
}

class _CommentRow extends StatelessWidget {
  final PostComment comment;
  final bool highlighted;
  final bool canReply;
  final Future<void> Function()? onReply;
  final PostComment? target;
  final VoidCallback? onTarget;
  const _CommentRow({
    super.key,
    required this.comment,
    this.highlighted = false,
    this.canReply = false,
    this.onReply,
    this.target,
    this.onTarget,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final highlight = SearchHighlightScope.maybeOf(context);
    final textStyle = TextStyle(
      fontSize: FeedbackMetrics.commentSize,
      height: FeedbackMetrics.lineHeight,
      color: t.text,
    );
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Avatar(
          name: comment.author,
          url: comment.avatarUrl,
          size: FeedbackMetrics.rowAvatar,
        ),
        const SizedBox(width: FeedbackMetrics.gap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      comment.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: FeedbackMetrics.rowSize,
                        height: FeedbackMetrics.metaHeight,
                        fontWeight: FontWeight.w600,
                        color: t.text2,
                      ),
                    ),
                  ),
                  if (comment.timeRaw?.isNotEmpty == true) ...[
                    const SizedBox(width: FeedbackMetrics.gap),
                    Flexible(
                      child: Text(
                        formatDisplayTime(raw: comment.timeRaw),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: FeedbackMetrics.labelSize,
                          height: FeedbackMetrics.metaHeight,
                          color: t.text3,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: FeedbackMetrics.bottom),
              Text.rich(
                TextSpan(
                  style: textStyle,
                  children: [
                    if (comment.replyToAuthor?.isNotEmpty == true)
                      target == null
                          ? TextSpan(
                              text: '回复 ${comment.replyToAuthor}：',
                              style: TextStyle(color: t.text3),
                            )
                          : WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: HitSlopTarget(
                                enabled: onTarget != null,
                                slop: const EdgeInsets.symmetric(
                                  vertical: FeedbackMetrics.compactInset,
                                ),
                                child: GestureDetector(
                                  onTap: onTarget,
                                  child: Text(
                                    '回复 ${comment.replyToAuthor}：',
                                    style: textStyle.copyWith(color: t.text3),
                                  ),
                                ),
                              ),
                            ),
                    highlightedTextSpan(
                      comment.text,
                      textStyle,
                      highlight,
                      highlightStyle: textStyle.copyWith(
                        backgroundColor: t.accent.withValues(alpha: .15),
                      ),
                      currentStyle: textStyle.copyWith(
                        backgroundColor: t.accent.withValues(alpha: .30),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (canReply && onReply != null) ...[
          const SizedBox(width: FeedbackMetrics.gap),
          HitSlopTarget(
            enabled: true,
            slop: const EdgeInsets.symmetric(
              horizontal: FeedbackMetrics.compactInset,
              vertical: FeedbackMetrics.touchTarget / 2,
            ),
            child: GestureDetector(
              onTap: onReply,
              child: Text(
                '回复',
                style: TextStyle(
                  fontSize: FeedbackMetrics.rowSize,
                  fontWeight: FontWeight.w400,
                  color: t.text2,
                ),
              ),
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FeedbackMetrics.smallGap),
      child: _HighlightBackground(
        active: highlighted,
        color: t.fill,
        child: content,
      ),
    );
  }
}

class _HighlightBackground extends StatelessWidget {
  final bool active;
  final Color color;
  final Widget child;

  const _HighlightBackground({
    required this.active,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: active ? 1.0 : 0.0),
      duration: reduced ? Duration.zero : AppMotion.fade,
      curve: Curves.easeOut,
      builder: (context, value, child) => CustomPaint(
        painter: _HighlightPainter(color: color, opacity: value),
        child: child,
      ),
      child: child,
    );
  }
}

class _HighlightPainter extends CustomPainter {
  final Color color;
  final double opacity;

  const _HighlightPainter({required this.color, required this.opacity});

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0) return;
    final rect = Rect.fromLTWH(-6, -3, size.width + 12, size.height + 6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect,
        Radius.circular(FeedbackMetrics.floorRadius),
      ),
      Paint()..color = color.withValues(alpha: color.a * opacity),
    );
  }

  @override
  bool shouldRepaint(_HighlightPainter oldDelegate) =>
      color != oldDelegate.color || opacity != oldDelegate.opacity;
}

class CommentFeedback extends StatefulWidget {
  final PostRating? rating;
  final List<PostComment> comments;
  final bool canReply;
  final Future<void> Function(PostComment comment)? onReply;
  final String? highlightedCommentId;
  const CommentFeedback({
    super.key,
    this.rating,
    this.comments = const [],
    this.canReply = false,
    this.onReply,
    this.highlightedCommentId,
  });
  @override
  State<CommentFeedback> createState() => _CommentFeedbackState();
}

class _CommentFeedbackState extends State<CommentFeedback> {
  bool _commentsOpen = false;
  String? _focusedId;
  Timer? _focusFade;
  int _highlightEpoch = 0;

  PostComment? _targetFor(PostComment comment) {
    if (comment.replyToUid == null) return null;
    final index = widget.comments.indexOf(comment);
    return widget.comments.indexed
        .where((entry) => entry.$1 > index)
        .where((entry) => entry.$2.uid == comment.replyToUid)
        .map((entry) => entry.$2)
        .firstOrNull;
  }

  void _focus(String? id) {
    if (id == null) return;
    setState(() {
      _commentsOpen = true;
      _focusedId = id;
    });
    final epoch = ++_highlightEpoch;
    _focusFade?.cancel();
    _focusFade = Timer(AppMotion.noticeHighlightDuration, () {
      if (mounted && epoch == _highlightEpoch) {
        setState(() => _focusedId = null);
      }
    });
  }

  Widget _row(PostComment comment) {
    final target = _targetFor(comment);
    return _CommentRow(
      comment: comment,
      highlighted: _focusedId == comment.id,
      canReply: widget.canReply && widget.onReply != null,
      onReply: widget.onReply == null
          ? null
          : () async {
              await widget.onReply!(comment);
              if (mounted) {
                setState(() => _focusedId = widget.comments.firstOrNull?.id);
              }
            },
      target: target,
      onTarget: target == null ? null : () => _focus(target.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final rating = widget.rating;
    final hasRating = _hasRating(rating);
    if (!hasRating && widget.comments.isEmpty) return const SizedBox.shrink();
    return HitSlopRegion(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasRating) _RatingFeedback(rating: rating!),
          if (widget.comments.isNotEmpty) ...[
            if (hasRating) const SizedBox(height: FeedbackMetrics.smallGap),
            Align(
              alignment: Alignment.centerLeft,
              child: _ExpandButton(
                quiet: true,
                expanded: _commentsOpen,
                label: '点评 ${widget.comments.length}',
                preview: _commentsOpen
                    ? null
                    : '${widget.comments.first.author}：${widget.comments.first.text}',
                semanticLabel:
                    '点评 ${widget.comments.length} 条，${_commentsOpen ? '收起' : '展开'}',
                color: t.text2,
                onTap: () => setState(() => _commentsOpen = !_commentsOpen),
              ),
            ),
            _Reveal(
              open: _commentsOpen,
              child: _Panel(
                child: Column(
                  children: [
                    for (final comment in widget.comments) _row(comment),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(
      top: FeedbackMetrics.tinyGap,
      bottom: FeedbackMetrics.tinyGap,
    ),
    padding: const EdgeInsets.symmetric(
      horizontal: FeedbackMetrics.compactInset,
      vertical: FeedbackMetrics.gap,
    ),
    decoration: AppFaces.well(AppTokens.of(context), solid: true),
    child: child,
  );
}

class _Avatar extends StatelessWidget {
  final String? url;
  final String name;
  final double size;
  const _Avatar({required this.url, required this.name, required this.size});
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AvatarImage(name: name, url: url, size: size),
  );
}

class _AvatarStack extends StatelessWidget {
  final PostRating rating;
  final bool opening;
  const _AvatarStack({required this.rating, required this.opening});
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final limit = opening
        ? FeedbackMetrics.headerAvatars
        : FeedbackMetrics.floorHeaderAvatars;
    final size = opening
        ? FeedbackMetrics.summaryAvatar
        : FeedbackMetrics.floorSummaryAvatar;
    const overlap = FeedbackMetrics.compactOverlap;
    const border = FeedbackMetrics.compactAvatarBorder;
    final background = AppFaces.canvasWell(t);
    final entries = rating.entries.take(limit).toList();
    final remaining = (rating.participants ?? 0) - limit;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (entries.isNotEmpty)
          SizedBox(
            width: size + (entries.length - 1) * (size - overlap),
            height: size,
            child: Stack(
              children: [
                for (var i = 0; i < entries.length; i++)
                  Positioned(
                    left: i * (size - overlap),
                    child: Container(
                      width: size,
                      height: size,
                      padding: const EdgeInsets.all(border),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: background,
                      ),
                      child: _Avatar(
                        url: entries[i].avatarUrl,
                        name: entries[i].user,
                        size: size - border * 2,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (remaining > 0)
          Padding(
            padding: const EdgeInsets.only(left: FeedbackMetrics.tinyGap),
            child: Text(
              '+$remaining',
              style: TextStyle(
                fontSize: FeedbackMetrics.labelSize,
                letterSpacing: opening ? 0 : null,
                fontWeight: opening ? FontWeight.w400 : FontWeight.w600,
                color: opening ? t.text3 : t.green,
              ),
            ),
          ),
      ],
    );
  }
}

class _ExpandButton extends StatelessWidget {
  final bool expanded;
  final String label;
  final String? semanticLabel;
  final String? preview;
  final Color color;
  final VoidCallback onTap;
  final bool quiet;
  const _ExpandButton({
    required this.expanded,
    required this.label,
    required this.color,
    required this.onTap,
    this.semanticLabel,
    this.preview,
    this.quiet = false,
  });
  @override
  Widget build(BuildContext context) => HitSlopTarget(
    enabled: quiet,
    slop: const EdgeInsets.symmetric(vertical: FeedbackMetrics.disclosureSlop),
    child: Semantics(
      expanded: expanded,
      child: PressScale(
        onTap: onTap,
        semanticLabel: semanticLabel ?? label,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: quiet
                ? FeedbackMetrics.disclosureHeight
                : FeedbackMetrics.touchTarget,
            minWidth: FeedbackMetrics.touchTarget,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: quiet
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              if (preview == null)
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: FeedbackMetrics.rowSize,
                      fontWeight: quiet ? FontWeight.w400 : FontWeight.w600,
                      fontFeatures: FeedbackMetrics.tabular,
                      color: color,
                    ),
                  ),
                )
              else ...[
                Text(
                  label,
                  style: TextStyle(
                    fontSize: FeedbackMetrics.rowSize,
                    color: color,
                    fontWeight: FontWeight.w400,
                    fontFeatures: FeedbackMetrics.tabular,
                  ),
                ),
                Expanded(
                  child: Text(
                    ' · $preview',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: FeedbackMetrics.rowSize,
                      color: AppTokens.of(context).text3,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: FeedbackMetrics.tinyGap),
              _Arrow(open: expanded, color: color),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Arrow extends StatelessWidget {
  final bool open;
  final Color color;
  const _Arrow({required this.open, required this.color});
  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      AppIcons.down,
      size: FeedbackMetrics.arrowSize,
      color: color,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      return RotatedBox(quarterTurns: open ? 2 : 0, child: icon);
    }
    return SingleMotionBuilder(
      motion: AppMotion.select,
      value: open ? FeedbackMetrics.halfTurn : 0.0,
      builder: (context, value, child) =>
          Transform.rotate(angle: value * 6.283185307179586, child: child),
      child: icon,
    );
  }
}

/// Lay out only the added panel once; the spring changes its visible height.
class _Reveal extends StatefulWidget {
  final bool open;
  final Widget child;
  const _Reveal({required this.open, required this.child});
  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    value: widget.open ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.open ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(covariant _Reveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open) {
      AppMotion.settle(
        _controller,
        target: widget.open ? 1 : 0,
        motion: AppMotion.reveal,
        reduced: MediaQuery.disableAnimationsOf(context),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: RepaintBoundary(child: widget.child),
    builder: (context, child) => _controller.value == 0 && !widget.open
        ? const SizedBox.shrink()
        : ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: _controller.value.clamp(0.0, 1.0),
              child: child,
            ),
          ),
  );
}

/// Only this reason changes height when its full text arrives. The paragraph
/// keeps unconstrained height, so spring ticks reuse its completed layout.
class _RatingReasonResize extends StatefulWidget {
  final Widget child;
  const _RatingReasonResize({required this.child});
  @override
  State<_RatingReasonResize> createState() => _RatingReasonResizeState();
}

class _RatingReasonResizeState extends State<_RatingReasonResize>
    with SingleTickerProviderStateMixin {
  late final _height = AnimationController.unbounded(vsync: this);
  @override
  void dispose() {
    _height.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ReasonSizeBox(
    height: _height,
    reduced: MediaQuery.disableAnimationsOf(context),
    child: RepaintBoundary(child: widget.child),
  );
}

class _ReasonSizeBox extends SingleChildRenderObjectWidget {
  final AnimationController height;
  final bool reduced;
  const _ReasonSizeBox({
    required this.height,
    required this.reduced,
    required super.child,
  });
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReasonSize(height, reduced);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReasonSize renderObject,
  ) {
    renderObject.reduced = reduced;
    renderObject.markNeedsLayout();
  }
}

class _RenderReasonSize extends RenderProxyBox {
  final AnimationController height;
  bool reduced;
  double? _target;
  double? _width;
  bool _layingOut = false;
  void _tick() {
    if (!_layingOut) markNeedsLayout();
  }

  _RenderReasonSize(this.height, this.reduced);
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    height.addListener(_tick);
  }

  @override
  void detach() {
    height.removeListener(_tick);
    super.detach();
  }

  @override
  void performLayout() {
    _layingOut = true;
    child!.layout(
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity),
      parentUsesSize: true,
    );
    final target = child!.size.height;
    if (_target == null || _width != constraints.maxWidth || reduced) {
      if (height.value != target || height.isAnimating) height.value = target;
    } else if (_target != target) {
      AppMotion.settle(height, target: target, motion: AppMotion.reveal);
    }
    _target = target;
    _width = constraints.maxWidth;
    size = constraints.constrain(
      Size(child!.size.width, height.value.clamp(0, double.infinity)),
    );
    _layingOut = false;
  }

  @override
  Rect? describeApproximatePaintClip(RenderObject child) => Offset.zero & size;
  @override
  void paint(PaintingContext context, Offset offset) {
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => super.paint(context, offset),
      clipBehavior: Clip.hardEdge,
    );
  }
}
