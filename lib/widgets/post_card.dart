/// 楼层卡片:楼主楼与回复楼分级
///
/// 晒单与评测帖本质是「一篇文章 + 评论」,所以楼主楼正文与原比例图片连续排版，
/// 回复楼通过作者、时间和轻量引用建立层级。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../parser/post_note_parser.dart';
import 'museum_exhibit.dart';
import '../design/content_element_tokens.dart';
import '../design/feedback.dart';
import '../design/icons.dart';
import '../design/quote_tokens.dart';
import '../design/avatar_tokens.dart';
import 'site_link_card.dart';
import 'level_badge.dart';
import '../design/level_tokens.dart';

import '../design/tokens.dart';
import '../design/reading.dart';
import '../design/thread_tokens.dart';
import '../design/surfaces.dart';
import '../design/image_tokens.dart';
import '../design/thread_interaction_tokens.dart';
import 'comment_row_interaction.dart';
import '../core/display_time.dart';
import '../ui/press.dart';
import '../ui/hit_slop.dart';
import '../ui/quote.dart';
import '../design/typography.dart';
import 'expressive_controls.dart';
import '../models/models.dart';
import '../models/quote_presentation.dart';
import '../models/image_stack_group.dart';
import 'image_stack_gallery.dart';
import '../pages/user_drawer.dart';
import 'image_grid.dart';
import 'avatar_image.dart';
import 'rich_content_text.dart';
import 'content_link_block.dart';
import 'post_feedback.dart';

enum _PostPart { whole, header, block, footer }

class PostCard extends StatelessWidget {
  final Post post;

  /// 第一楼按文章排版,其余按回复排版
  final bool isOpening;
  final bool isAuthor;

  /// Comment mode displays the author’s own content without historical quotes.
  final bool commentStyle;
  final bool hideQuotes;
  final bool preserveQuotes;
  final bool nested;

  /// Only a nested reply's direct, loaded recipient; root replies omit this.
  final String? replyToAuthor;

  /// 点击评论回复这一楼；正文中的链接、图片等单独响应。
  final VoidCallback? onReply;
  final bool canCommentReply;
  final Future<void> Function(PostComment comment)? onCommentReply;
  final String? highlightedCommentId;
  final VoidCallback? onMore;
  final VoidCallback? onUnlock;
  final VoidCallback? onOpenProfile;
  final Widget? replyContext;
  final Widget? discussionAction;
  final Widget? pollCard;
  final Key? feedbackKey;
  final _PostPart _part;
  final ContentBlock? contentBlock;
  final int? contentIndex;
  final List<String> gallery;
  final int galleryIndex;
  final bool paragraphGapBefore;
  final ImageStackGroup? imageStack;
  final List<SiteLinkBlock>? siteLinks;
  final bool linksGrouped;
  final bool linkGroupStart;
  final bool linkGroupEnd;
  final ValueChanged<PostReference>? onOpenReference;

  const PostCard({
    super.key,
    this.feedbackKey,
    this.imageStack,
    this.siteLinks,
    this.linksGrouped = false,
    this.linkGroupStart = true,
    this.linkGroupEnd = true,
    this.onOpenReference,
    required this.post,
    required this.isOpening,
    this.isAuthor = false,
    this.commentStyle = false,
    this.hideQuotes = false,
    this.preserveQuotes = false,
    this.nested = false,
    this.replyToAuthor,
    this.onReply,
    this.canCommentReply = false,
    this.onCommentReply,
    this.highlightedCommentId,
    this.onMore,
    this.onUnlock,
    this.onOpenProfile,
    this.replyContext,
    this.discussionAction,
    this.pollCard,
  }) : _part = _PostPart.whole,
       contentBlock = null,
       contentIndex = null,
       gallery = const [],
       galleryIndex = 0,
       paragraphGapBefore = false;

  /// Long opening posts are separate lazy list entries, not one huge Column.
  const PostCard.header({
    super.key,
    this.feedbackKey,
    this.imageStack,
    this.siteLinks,
    this.linksGrouped = false,
    this.linkGroupStart = true,
    this.linkGroupEnd = true,
    this.onOpenReference,
    required this.post,
    required this.isOpening,
    this.isAuthor = false,
    this.commentStyle = false,
    this.hideQuotes = false,
    this.preserveQuotes = false,
    this.nested = false,
    this.replyToAuthor,
    this.onReply,
    this.canCommentReply = false,
    this.onCommentReply,
    this.highlightedCommentId,
    this.onMore,
    this.onUnlock,
    this.onOpenProfile,
    this.replyContext,
    this.discussionAction,
    this.pollCard,
  }) : _part = _PostPart.header,
       contentBlock = null,
       contentIndex = null,
       gallery = const [],
       galleryIndex = 0,
       paragraphGapBefore = false;

  const PostCard.block({
    super.key,
    this.feedbackKey,
    this.imageStack,
    this.siteLinks,
    this.linksGrouped = false,
    this.linkGroupStart = true,
    this.linkGroupEnd = true,
    this.onOpenReference,
    required this.post,
    required this.isOpening,
    required this.contentBlock,
    this.contentIndex,
    this.gallery = const [],
    this.galleryIndex = 0,
    this.paragraphGapBefore = false,
    this.isAuthor = false,
    this.commentStyle = false,
    this.hideQuotes = false,
    this.preserveQuotes = false,
    this.nested = false,
    this.replyToAuthor,
    this.onUnlock,
    this.onReply,
  }) : _part = _PostPart.block,
       canCommentReply = false,
       onCommentReply = null,
       highlightedCommentId = null,
       onMore = null,
       onOpenProfile = null,
       replyContext = null,
       discussionAction = null,
       pollCard = null;

  const PostCard.footer({
    super.key,
    this.feedbackKey,
    this.imageStack,
    this.siteLinks,
    this.linksGrouped = false,
    this.linkGroupStart = true,
    this.linkGroupEnd = true,
    this.onOpenReference,
    required this.post,
    required this.isOpening,
    this.isAuthor = false,
    this.commentStyle = false,
    this.nested = false,
    this.replyToAuthor,
    this.onReply,
    this.canCommentReply = false,
    this.onCommentReply,
    this.highlightedCommentId,
    this.onMore,
    this.onUnlock,
    this.replyContext,
    this.discussionAction,
    this.pollCard,
  }) : _part = _PostPart.footer,
       onOpenProfile = null,
       hideQuotes = false,
       preserveQuotes = false,
       contentBlock = null,
       contentIndex = null,
       gallery = const [],
       galleryIndex = 0,
       paragraphGapBefore = false;

  @override
  Widget build(BuildContext context) => HitSlopRegion(child: _build(context));

  Widget _replyBody(Widget child) => CommentBody(
    key: onReply == null || (contentIndex ?? 0) != 0
        ? null
        : ValueKey('comment-reply-${post.pid}'),
    author: post.author,
    onTap: onReply,
    child: child,
  );

  Widget _build(BuildContext context) {
    final t = AppTokens.of(context);
    final metrics = ReadingMetrics.of(context);
    if (_part != _PostPart.whole) return _buildPart(context, t);
    if (!isOpening) return _comment(context, t);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        metrics.gutter - ThreadTokens.imageBleed,
        ThreadTokens.openingTop,
        metrics.gutter - ThreadTokens.imageBleed,
        ThreadTokens.openingBottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _authorRow(context, t),
          ?replyContext,
          Padding(
            padding: const EdgeInsets.only(top: ThreadTokens.bodyTop),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ..._blocks(context, t),
                ..._notes(context, t, PostNoteKind.supplement),
                ..._notes(context, t, PostNoteKind.edited),
                ?pollCard,
                _feedback(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _comment(BuildContext context, AppTokens t) {
    final metrics = ReadingMetrics.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        nested ? 0 : metrics.commentGutter,
        metrics.threadTop(nested),
        nested ? 0 : metrics.commentGutter,
        ReadingMetrics.threadFooterInset,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _commentAvatar(context, t),
          SizedBox(
            width: nested ? metrics.threadNestedGap : metrics.threadAvatarGap,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _commentMetadata(context, t),
                ?replyContext,
                const SizedBox(height: ThreadTokens.commentBodyGap),
                _replyBody(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _blocks(context, t),
                  ),
                ),
                ..._notes(context, t, PostNoteKind.supplement),
                ..._notes(context, t, PostNoteKind.edited),
                ..._commentFeedback(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 藏品页里,管理员、版主屏蔽的楼也按屏蔽楼显示;帖子页不认。
  bool _isSuppressed(BuildContext context) =>
      isSuppressedPost(post) ||
      (MuseumExhibitScope.of(context) != null && postSuppression(post) != null);

  /// 藏品页在名字下面插一行屏蔽说明。
  Widget _withExhibitNote(BuildContext context, Widget identity) {
    final scope = MuseumExhibitScope.of(context);
    if (scope == null) return identity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        identity,
        MuseumPostNote(tid: scope.tid, pid: post.pid, opening: isOpening),
      ],
    );
  }

  Widget _commentMetadata(BuildContext context, AppTokens t) =>
      _withExhibitNote(context, _commentNameRow(context, t));

  Widget _commentNameRow(BuildContext context, AppTokens t) => Row(
    children: [
      Expanded(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: ThreadTokens.nameHeight),
          child: _identityLine(
            context,
            t,
            name: HitSlopTarget(
              enabled: post.authorUid != null,
              slop: ThreadTokens.nameHitSlop,
              child: _profileLink(
                context,
                key: ValueKey('post-author-${post.pid}'),
                child: Text(
                  post.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.subhead.copyWith(
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: _isSuppressed(context) ? t.text3 : t.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      if (onMore != null)
        HitSlopTarget(
          enabled: true,
          slop: const EdgeInsets.symmetric(
            horizontal: (44 - ThreadInteractionTokens.moreWidth) / 2,
            vertical: (44 - ThreadInteractionTokens.moreHeight) / 2,
          ),
          child: CommentMoreButton(
            key: ValueKey('post-more-${post.pid}'),
            onPressed: onMore!,
          ),
        ),
    ],
  );

  Widget _identityLine(BuildContext context, AppTokens t, {Widget? name}) {
    final level = _isSuppressed(context)
        ? null
        : LevelDefinition.lookup(post.authorGroupId);
    final style = AppType.footnote.copyWith(
      color: t.text3,
      fontFeatures: FeedbackMetrics.tabular,
    );
    final time = _commentTime;
    final labels = [
      if (level != null) _levelBadge(context),
      if (isAuthor || isOpening)
        Text(
          LevelTokens.ownerText,
          key: ValueKey('post-owner-${post.pid}'),
          style: LevelTokens.ownerLabelStyle.copyWith(color: t.accent),
        ),
      if (!isOpening && !commentStyle && post.floorIsKnown)
        Text('#${post.floor}', style: style),
    ];
    final date = time.isEmpty
        ? null
        : Text(
            time,
            semanticsLabel: post.timeRaw,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        // The time keeps its own width so the name gets the rest of the line.
        var dateWidth = 0.0;
        if (date != null) {
          final painter = TextPainter(
            text: TextSpan(
              text: time,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          // An unusually long label shrinks with an ellipsis instead.
          dateWidth = math.min(
            painter.width.ceilToDouble(),
            constraints.maxWidth * .45,
          );
          painter.dispose();
        }
        // Keep the plate intact when the scaled name and time no longer fit.
        final minWidth =
            (level == null ? 0 : LevelBadge.widthOf(context, level)) +
            scaler.scale(13) *
                ((isAuthor || isOpening ? 2 : 0) +
                    (!isOpening && !commentStyle && post.floorIsKnown
                        ? 4
                        : 0)) +
            dateWidth +
            (name == null ? 0 : LevelTokens.authorNameMinWidth) +
            LevelTokens.authorGap * (labels.length + 1);
        if (minWidth > constraints.maxWidth) {
          return Wrap(
            spacing: LevelTokens.authorGap,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [?name, ...labels, ?date],
          );
        }
        return Row(
          spacing: LevelTokens.authorGap,
          children: [
            if (name != null) Flexible(child: name),
            ...labels,
            if (date != null) SizedBox(width: dateWidth, child: date),
          ],
        );
      },
    );
  }

  String get _commentTime =>
      formatDisplayTime(raw: post.timeRaw, at: post.time);

  Widget _commentAvatar(BuildContext context, AppTokens t) {
    final metrics = ReadingMetrics.of(context);
    final size = nested ? metrics.threadAvatarNested : metrics.avatar;
    return Padding(
      padding: const EdgeInsets.only(top: ThreadTokens.avatarTop),
      child: HitSlopTarget(
        enabled: post.authorUid != null,
        slop: EdgeInsets.all((AppSizes.singleLineHeight - size) / 2),
        child: _profileLink(
          context,
          key: ValueKey('post-avatar-${post.pid}'),
          child: _avatar(context, t, size),
        ),
      ),
    );
  }

  Widget _levelBadge(BuildContext context) => LevelBadge(
    key: ValueKey('post-level-${post.pid}'),
    gid: post.authorGroupId,
    onTap: post.authorUid == null
        ? null
        : onOpenProfile ?? () => showUserDrawer(context, post.authorUid!),
  );

  Widget _avatar(BuildContext context, AppTokens t, double size) {
    if (!_isSuppressed(context)) {
      return AvatarImage(name: post.author, url: post.avatarUrl, size: size);
    }
    return AvatarFrame(
      key: ValueKey('suppressed-avatar-${post.pid}'),
      size: size,
      child: Center(
        child: Text(
          AvatarTokens.initial(post.author),
          textScaler: TextScaler.noScaling,
          style: AvatarTokens.text(size).copyWith(
            color: t.text3.withValues(
              alpha: ContentElementTokens.suppressedAvatarAlpha,
            ),
          ),
        ),
      ),
    );
  }

  /// 藏品页里还是屏蔽提示,说明入藏时就没存到原文。
  Widget _suppressed(BuildContext context, AppTokens t) {
    if (MuseumExhibitScope.of(context) == null) return _suppressedRow(t);
    return MuseumCapturedNotice(
      postSuppression(post) == 'admin' ? '该帖被管理员或版主屏蔽' : '作者被禁止或删除，内容已自动屏蔽',
    );
  }

  Widget _suppressedRow(AppTokens t) => Row(
    key: ValueKey('suppressed-content-${post.pid}'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        AppIcons.forbidden,
        size: ContentElementTokens.bodySize,
        color: t.text3,
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          '作者被禁止或删除，内容已自动屏蔽',
          style: TextStyle(
            fontSize: ContentElementTokens.headingSize,
            color: t.text3,
          ),
        ),
      ),
    ],
  );

  Widget _profileLink(
    BuildContext context, {
    required Widget child,
    Key? key,
  }) => PressScale(
    key: key,
    semanticLabel: '查看${post.author}的主页',
    onTap: post.authorUid == null
        ? null
        : onOpenProfile ?? () => showUserDrawer(context, post.authorUid!),
    child: child,
  );

  Widget _lockBlock(BuildContext context, AppTokens t) {
    final lock = post.lock!;
    if (_isSuppressed(context)) return _suppressed(context, t);
    return Container(
      key: ValueKey('post-lock-${post.pid}'),
      width: double.infinity,
      padding: ContentElementTokens.lockInset,
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: ContentElementTokens.panel(t),
        borderRadius: BorderRadius.circular(ContentElementTokens.panelRadius),
      ),
      child: Column(
        children: [
          Container(
            width: ContentElementTokens.lockSize,
            height: ContentElementTokens.lockSize,
            decoration: BoxDecoration(color: t.surface, shape: BoxShape.circle),
            child: Icon(AppIcons.lock, color: t.text2, size: 18),
          ),
          const SizedBox(height: 10),
          Text(
            lock.needsPassword ? '这段内容需要密码' : lock.text,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: ContentElementTokens.lockTitleSize,
              fontWeight: FontWeight.w600,
              color: t.text,
            ),
          ),
          if (lock.needsPassword) ...[
            const SizedBox(height: 12),
            PressScale(
              onTap: onUnlock,
              semanticLabel: '输入密码',
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: ContentElementTokens.buttonHeight,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: t.surface,
                  borderRadius: BorderRadius.circular(
                    ContentElementTokens.buttonRadius,
                  ),
                ),
                child: Text(
                  '输入密码',
                  style: TextStyle(
                    fontSize: ContentElementTokens.buttonSize,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  bool get _wideImageRow =>
      _part == _PostPart.block &&
      (imageStack != null || contentBlock is ImageBlock);

  Widget _buildPart(BuildContext context, AppTokens t) {
    final metrics = ReadingMetrics.of(context);
    if (!isOpening) return _commentPart(context, t, metrics);
    final content = switch (_part) {
      _PostPart.header => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _authorRow(context, t),
          ?replyContext,
          SizedBox(height: isOpening ? ThreadTokens.bodyTop : metrics.postVPad),
          if (post.lock != null) _lockBlock(context, t),
        ],
      ),
      _PostPart.footer => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ..._notes(context, t, PostNoteKind.supplement),
          ..._notes(context, t, PostNoteKind.edited),
          ?pollCard,
          _feedback(),
        ],
      ),
      _PostPart.block => _contentBlock(context, t, metrics),
      _PostPart.whole => const SizedBox.shrink(),
    };
    final horizontal =
        _wideImageRow ||
            (isOpening &&
                (_part == _PostPart.header || _part == _PostPart.footer))
        ? (metrics.gutter - ThreadTokens.imageBleed)
        : nested
        ? 0.0
        : metrics.gutter;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        _part == _PostPart.header ? ThreadTokens.openingTop : 0,
        horizontal,
        _part == _PostPart.footer ? ThreadTokens.openingBottom : 0,
      ),
      child: content,
    );
  }

  Widget _contentBlock(
    BuildContext context,
    AppTokens t,
    ReadingMetrics metrics,
  ) {
    if (siteLinks case final links?) {
      return _prefixNonText(
        context,
        _linkGroup(
          links,
          grouped: linksGrouped,
          first: linkGroupStart,
          last: linkGroupEnd,
        ),
      );
    }
    if (imageStack case final group?) {
      return _prefixNonText(
        context,
        ImageStackGallery(
          key: PageStorageKey(
            'post-${post.pid}-image-stack-${group.blockIndex}',
          ),
          urls: group.urls,
          aspectRatios: group.aspectRatios,
          gallery: gallery,
          galleryStartIndex: group.galleryStartIndex,
          compact: !isOpening,
        ),
      );
    }
    final block = contentBlock!;
    final Widget content;
    if (block is QuoteBlock && (hideQuotes || commentStyle)) {
      content = preserveQuotes
          ? _quote(context, t, block)
          : const SizedBox.shrink();
    } else {
      content = switch (block) {
        final TextBlock textBlock => _text(
          context,
          textBlock,
          prefix: _replyPrefix,
          index: contentIndex,
        ),
        final QuoteBlock quote => _quote(context, t, quote),
        DividerBlock() => const ContentDivider(),
        SiteLinkBlock() || BilibiliBlock() => _linkBlock(block),
        ImageBlock(:final url) => Padding(
          padding: EdgeInsets.symmetric(vertical: metrics.imageGap),
          child: DecoratedBox(
            decoration: AppFaces.ring(t, radius: ImageTokens.radius),
            child: InlineImageViewer(
              url: url,
              gallery: gallery.isEmpty ? [url] : gallery,
              initialIndex: galleryIndex,
            ),
          ),
        ),
      };
    }
    return contentBlock is! TextBlock && _replyPrefix != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _text(context, const TextBlock(''), prefix: _replyPrefix),
              content,
            ],
          )
        : content;
  }

  Widget _prefixNonText(BuildContext context, Widget child) =>
      _replyPrefix == null
      ? child
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _text(context, const TextBlock(''), prefix: _replyPrefix),
            child,
          ],
        );

  /// Lazy comments keep the same metadata and indentation as whole comments.
  Widget _commentPart(
    BuildContext context,
    AppTokens t,
    ReadingMetrics metrics,
  ) {
    final avatar = nested ? metrics.threadAvatarNested : metrics.avatar;
    if (_part == _PostPart.header) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          nested ? 0 : metrics.commentGutter,
          metrics.threadTop(nested),
          nested ? 0 : metrics.commentGutter,
          ThreadTokens.commentBodyGap,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KeyedSubtree(
                  key: ValueKey('post-profile-${post.pid}'),
                  child: _commentAvatar(context, t),
                ),
                SizedBox(
                  width: nested
                      ? metrics.threadNestedGap
                      : metrics.threadAvatarGap,
                ),
                Expanded(child: _commentMetadata(context, t)),
              ],
            ),
            ?replyContext,
            if (post.lock != null) _lockBlock(context, t),
          ],
        ),
      );
    }
    final child = _part == _PostPart.footer
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ..._notes(context, t, PostNoteKind.supplement),
              ..._notes(context, t, PostNoteKind.edited),
              ..._commentFeedback(),
            ],
          )
        : _replyBody(_contentBlock(context, t, metrics));
    return Padding(
      padding: EdgeInsets.fromLTRB(
        _wideImageRow
            ? (metrics.gutter - ThreadTokens.imageBleed)
            : (nested ? 0 : metrics.commentGutter) +
                  avatar +
                  (nested ? metrics.threadNestedGap : metrics.threadAvatarGap),
        paragraphGapBefore ? _paragraphGapBefore(contentIndex) : 0,
        _wideImageRow
            ? (metrics.gutter - ThreadTokens.imageBleed)
            : nested
            ? 0
            : metrics.commentGutter,
        _part == _PostPart.footer ? ReadingMetrics.threadFooterInset : 0,
      ),
      child: child,
    );
  }

  Widget _authorRow(BuildContext context, AppTokens t) =>
      _withExhibitNote(context, _openingNameRow(context, t));

  Widget _openingNameRow(BuildContext context, AppTokens t) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: ThreadTokens.imageBleed),
    child: Row(
      children: [
        Expanded(
          child: _profileLink(
            context,
            key: ValueKey('post-profile-${post.pid}'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppSizes.singleLineHeight,
              ),
              child: Row(
                children: [
                  _avatar(context, t, ReadingMetrics.of(context).openingAvatar),
                  const SizedBox(width: ThreadTokens.authorAvatarGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.headline.copyWith(
                            color: _isSuppressed(context) ? t.text3 : t.text,
                          ),
                        ),
                        const SizedBox(height: ThreadTokens.authorTimeGap),
                        _identityLine(context, t),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (onMore != null) _moreControl(),
      ],
    ),
  );

  /// 把内容块渲染成组件,并把相邻图片合并成一个宫格
  List<Widget> _blocks(BuildContext context, AppTokens t) {
    if (post.lock != null) return [_lockBlock(context, t)];
    final metrics = ReadingMetrics.of(context);
    final out = <Widget>[];
    final gallery = post.content
        .whereType<ImageBlock>()
        .map((b) => b.url)
        .toList(growable: false);
    var prefix = _replyPrefix;
    for (final segment in groupPostImages(post.content)) {
      final block = segment.block;
      if (block is QuoteBlock &&
          !block.isNotice &&
          (hideQuotes ||
              commentStyle ||
              (!isOpening && replyContext != null))) {
        if (!preserveQuotes) continue;
      }
      if (prefix != null && block is! TextBlock) {
        out.add(_text(context, const TextBlock(''), prefix: prefix));
      }
      if (segment.siteLinks case final links?) {
        out.add(
          _linkGroup(
            links,
            grouped: segment.linksGrouped,
            first: segment.linkGroupStart,
            last: segment.linkGroupEnd,
          ),
        );
      } else if (segment.imageStack case final group?) {
        out.add(
          ImageStackGallery(
            key: PageStorageKey(
              'post-${post.pid}-image-stack-${group.blockIndex}',
            ),
            urls: group.urls,
            aspectRatios: group.aspectRatios,
            gallery: gallery,
            galleryStartIndex: group.galleryStartIndex,
            compact: !isOpening,
          ),
        );
      } else {
        switch (block!) {
          case ImageBlock(:final url):
            out.add(
              Padding(
                padding: EdgeInsets.symmetric(vertical: metrics.imageGap),
                child: DecoratedBox(
                  decoration: AppFaces.ring(t, radius: ImageTokens.radius),
                  child: ImageGrid(
                    [url],
                    preserveAspectRatio: isOpening,
                    gallery: gallery,
                    galleryStartIndex: segment.galleryIndex,
                  ),
                ),
              ),
            );
          case final TextBlock textBlock:
            if (out.isNotEmpty && !isOpening) {
              out.add(
                SizedBox(height: _paragraphGapBefore(segment.blockIndex)),
              );
            }
            out.add(
              _text(
                context,
                textBlock,
                prefix: prefix,
                index: segment.blockIndex,
              ),
            );
          case final QuoteBlock quote:
            out.add(_quote(context, t, quote));
          case DividerBlock():
            out.add(const ContentDivider());
          case SiteLinkBlock() || BilibiliBlock():
            out.add(_linkBlock(block));
        }
      }
      prefix = null;
    }
    if (prefix != null) {
      out.add(_text(context, const TextBlock(''), prefix: prefix));
    }
    if (!isOpening) return out;
    return [
      for (final child in out)
        if (child is ImageStackGallery ||
            (child is Padding && child.child is DecoratedBox))
          child
        else
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ThreadTokens.imageBleed,
            ),
            child: child,
          ),
    ];
  }

  /// 站内卡片与视频:和正文同宽,上下留出与段落相近的间距
  Widget _linkBlock(ContentBlock block) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 12),
    child: ContentLinkBlockView(block: block, compact: !isOpening),
  );

  Widget _linkGroup(
    List<SiteLinkBlock> links, {
    bool grouped = false,
    bool first = true,
    bool last = true,
  }) => Padding(
    padding: EdgeInsets.only(top: first ? 4 : 0, bottom: last ? 12 : 0),
    child: SiteLinkGroupCard(
      blocks: links,
      compact: !isOpening,
      grouped: grouped,
      first: first,
      last: last,
    ),
  );

  List<Widget> _notes(BuildContext context, AppTokens t, PostNoteKind kind) {
    final notes = post.notes.where((n) => n.kind == kind).toList();
    final bodyStyle = isOpening
        ? ContentElementTokens.supplementBody
        : ContentElementTokens.replySupplementBody;
    return [
      for (final (index, note) in notes.indexed) ...[
        if (kind == PostNoteKind.edited) ...[
          if (showPostEdit(note, post))
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Text(
                postEditedLabel(note.text)!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: ContentElementTokens.metadataSize,
                  color: t.text3,
                ),
              ),
            ),
        ] else if (parseSupplement(note.text) case final supplement?)
          Padding(
            key: ValueKey('supplement-${post.pid}-$index'),
            padding: EdgeInsets.only(
              top: index == 0
                  ? ContentElementTokens.supplementTop -
                        (isOpening && post.content.lastOrNull is TextBlock
                            ? ReadingMetrics.paragraphGap
                            : 0)
                  : ContentElementTokens.supplementGap,
              left: isOpening ? ThreadTokens.imageBleed : 0,
              right: isOpening ? ThreadTokens.imageBleed : 0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          AppIcons.compose,
                          size: ContentElementTokens.supplementIconSize,
                          color: t.accent,
                        ),
                        const SizedBox(
                          width: ContentElementTokens.supplementHeadingGap,
                        ),
                        Text(
                          isOpening ? '楼主补充' : '补充',
                          style: ContentElementTokens.supplementHeading
                              .copyWith(color: t.accent),
                        ),
                      ],
                    ),
                    const SizedBox(
                      width: ContentElementTokens.supplementDateGap,
                    ),
                    Flexible(
                      child: Text(
                        formatDisplayTime(raw: supplement.timeRaw),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ContentElementTokens.supplementDate.copyWith(
                          color: t.text3,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(
                  height: ContentElementTokens.supplementHeadingGap,
                ),
                for (final (paragraphIndex, paragraph)
                    in supplement.text.split('\n\n').indexed) ...[
                  if (paragraphIndex > 0)
                    const SizedBox(height: ReadingMetrics.paragraphGap),
                  SelectableText(
                    paragraph,
                    style: bodyStyle.copyWith(color: t.text2),
                    contextMenuBuilder: _supplementToolbar,
                    magnifierConfiguration:
                        Theme.of(context).platform == TargetPlatform.android
                        ? _supplementMagnifier
                        : null,
                  ),
                ],
              ],
            ),
          )
        else
          SelectableText(note.text, style: TextStyle(color: t.text)),
      ],
    ];
  }

  bool get _hasRating => post.rating?.isEmpty == false;

  List<Widget> _commentFeedback() => [
    if (_hasRating || post.comments.isNotEmpty) ...[
      SizedBox(
        height: _hasRating
            ? FeedbackMetrics.ratingTop
            : FeedbackMetrics.smallGap,
      ),
      CommentFeedback(
        key: PageStorageKey('comment-feedback-${post.pid}'),
        rating: post.rating,
        comments: post.comments,
        canReply: canCommentReply,
        onReply: onCommentReply,
        highlightedCommentId: highlightedCommentId,
      ),
    ],
  ];

  Widget _feedback() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: ThreadTokens.imageBleed),
    child: KeyedSubtree(
      key: PageStorageKey('opening-feedback-${post.pid}'),
      child: OpeningFeedback(
        key: feedbackKey,
        rating: post.rating,
        comments: post.comments,
        canReply: canCommentReply,
        onReply: onCommentReply,
        highlightedCommentId: highlightedCommentId,
      ),
    ),
  );

  Widget _moreControl() => _PostMoreButton(
    key: ValueKey('post-more-${post.pid}'),
    label: isOpening ? '主帖更多操作' : '第 ${post.floor} 楼更多操作',
    onTap: onMore,
  );

  String? get _replyPrefix =>
      commentStyle && replyToAuthor != null ? '回复 $replyToAuthor：' : null;

  ContentBlock? _blockAt(int? index) =>
      index == null || index < 0 || index >= post.content.length
      ? null
      : post.content[index];

  bool _followsQuote(int? index) =>
      index != null && index > 0 && _blockAt(index - 1) is QuoteBlock;

  bool _continuesList(int? index) {
    if (index == null) return false;
    final previous = _blockAt(index - 1);
    final current = _blockAt(index);
    return previous is TextBlock &&
        previous.listDepth > 0 &&
        current is TextBlock &&
        current.listDepth > 0 &&
        (!current.listStart || current.listDepth > previous.listDepth);
  }

  double _paragraphGapBefore(int? index) => _continuesList(index)
      ? ContentElementTokens.listItemGap
      // 引用卡自带 afterQuoteGap 的底边距，紧跟其后的段落不再加段距。
      : _followsQuote(index)
      ? 0.0
      : ReadingMetrics.paragraphGap;

  double _paragraphGapAfter(TextBlock block, int? index) =>
      switch (block.heading) {
        ContentHeading.large => ContentElementTokens.largeHeadingBottom,
        ContentHeading.small => ContentElementTokens.smallHeadingBottom,
        null => _paragraphGapBefore(index == null ? null : index + 1),
      };

  Widget _text(
    BuildContext context,
    TextBlock block, {
    String? prefix,
    int? index,
  }) {
    final metrics = ReadingMetrics.of(context);
    final base = Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontSize: isOpening ? metrics.bodySize : metrics.commentSize,
      height: isOpening ? metrics.threadBodyHeight : metrics.commentHeight,
      color: isOpening ? null : AppTokens.of(context).text,
    );
    final style = base == null ? null : metrics.font.apply(base);
    final lastParagraph =
        index == post.content.length - 1 &&
        post.notes.isEmpty &&
        pollCard == null;
    final headingTop = switch (block.heading) {
      ContentHeading.large => ContentElementTokens.largeHeadingTop,
      ContentHeading.small => ContentElementTokens.smallHeadingTop,
      null => 0.0,
    };
    final previous = _blockAt((index ?? 0) - 1);
    final precedingGap = previous is TextBlock && isOpening
        ? _paragraphGapAfter(previous, index! - 1)
        : isOpening || previous == null
        ? 0.0
        : ReadingMetrics.paragraphGap;
    return Padding(
      padding: EdgeInsets.only(
        top: math.max(0, headingTop - precedingGap),
        bottom: isOpening && !lastParagraph
            ? _paragraphGapAfter(block, index)
            : 0,
      ),
      child: RichContentText(
        replyTarget: !isOpening && onReply != null,
        block: block,
        prefix: prefix,
        prefixStyle: TextStyle(color: AppTokens.of(context).text3),
        style: style,
      ),
    );
  }

  /// 保留引用署名与正文文字的格式，嵌套引用不再展开第二层。
  Widget _quote(BuildContext context, AppTokens t, QuoteBlock quote) {
    if (quote.isNotice && _isSuppressed(context)) {
      return _suppressed(context, t);
    }
    final display = quoteForDisplay(quote);
    final paragraphs = display.children
        .whereType<TextBlock>()
        .where((block) => block.text.isNotEmpty)
        .toList(growable: false);
    final metrics = ReadingMetrics.of(context);
    final bodyStyle = metrics.font.apply(
      QuoteTokens.body.copyWith(fontSize: metrics.bodySize - 2, color: t.text2),
    );
    final hasFormatting = paragraphs.any(
      (block) =>
          block.nodes.any((node) => node is InlineText && node.style != null),
    );
    final background = Color.alphaBlend(t.fill, t.bg);
    return Padding(
      padding: const EdgeInsets.only(bottom: QuoteTokens.afterQuoteGap),
      child: QuoteView(
        author: display.source ?? '',
        timeRaw: display.timeRaw,
        bodyStyle: bodyStyle,
        text: paragraphs.map((block) => block.text).join(' ').trim(),
        styledText: !hasFormatting
            ? null
            : TextSpan(
                children: [
                  for (final (index, block) in paragraphs.indexed) ...[
                    if (index > 0) const TextSpan(text: ' '),
                    if (block.hasInline)
                      for (final node in block.nodes.whereType<InlineText>())
                        contentTextSpan(node, bodyStyle, t, background)
                    else
                      TextSpan(text: block.text),
                  ],
                ],
              ),
        collapsedLines: 4,
        onOpenReference: quote.reference != null && onOpenReference != null
            ? () => onOpenReference!(quote.reference!)
            : null,
      ),
    );
  }
}

// Leave the native handles free to paint their first frame before mounting the loupe.
final _supplementMagnifier = TextMagnifierConfiguration(
  shouldDisplayHandlesInMagnifier: false,
  magnifierBuilder: (_, _, info) => FutureBuilder<void>(
    future: WidgetsBinding.instance.endOfFrame,
    builder: (context, snapshot) =>
        snapshot.connectionState == ConnectionState.done
        ? TextMagnifier(magnifierInfo: info)
        : const SizedBox.shrink(),
  ),
);

Widget _supplementToolbar(BuildContext context, EditableTextState editor) {
  final theme = Theme.of(context);
  final items = editor.contextMenuButtonItems;
  final anchors = editor.contextMenuAnchors;
  Widget adaptiveToolbar() => AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: items,
    anchors: anchors,
  );

  if (theme.platform != TargetPlatform.android || items.isEmpty) {
    return adaptiveToolbar();
  }

  const screenPadding = 8.0;
  const menuHeight = ContentElementTokens.buttonHeight;
  final topPadding = MediaQuery.paddingOf(context).top + screenPadding;
  final style = TextStyle(
    inherit: false,
    fontSize: ContentElementTokens.buttonSize,
    color: theme.colorScheme.onSurface,
    fontWeight: MediaQuery.boldTextOf(context)
        ? FontWeight.bold
        : FontWeight.w400,
  );
  final labels = items
      .map((item) => AdaptiveTextSelectionToolbar.getButtonLabel(context, item))
      .toList();
  final direction = Directionality.of(context);
  final painter = TextPainter(
    textDirection: direction,
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: 1,
  );
  final paddings = [
    for (var i = 0; i < items.length; i++)
      TextSelectionToolbarTextButton.getPadding(i, items.length),
  ];
  final widths = <double>[];
  var height = 0.0;
  for (var i = 0; i < labels.length; i++) {
    painter
      ..text = TextSpan(text: labels[i], style: style)
      ..layout();
    widths.add(
      math.max(
        kMinInteractiveDimension,
        painter.width + paddings[i].horizontal,
      ),
    );
    height = math.max(height, painter.height);
  }
  painter.dispose();

  // Use Flutter's overflow menu when the actions need more room.
  if (height > menuHeight ||
      widths.fold(0.0, (sum, width) => sum + width) >
          MediaQuery.sizeOf(context).width - 2 * screenPadding) {
    return adaptiveToolbar();
  }

  final origin = Offset(screenPadding, topPadding);
  final above = anchors.primaryAnchor - origin - const Offset(0, screenPadding);
  final below =
      (anchors.secondaryAnchor ?? anchors.primaryAnchor) -
      origin +
      const Offset(0, TextSelectionToolbar.kToolbarContentDistanceBelow);
  return Padding(
    padding: EdgeInsets.fromLTRB(
      screenPadding,
      topPadding,
      screenPadding,
      screenPadding,
    ),
    child: CustomSingleChildLayout(
      delegate: TextSelectionToolbarLayoutDelegate(
        anchorAbove: above,
        anchorBelow: below,
        fitsAbove: above.dy >= menuHeight + screenPadding,
      ),
      child: RepaintBoundary(
        child: Material(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.all(
            Radius.circular(ContentElementTokens.buttonRadius),
          ),
          clipBehavior: Clip.antiAlias,
          elevation: 1,
          type: MaterialType.card,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < items.length; i++)
                Semantics(
                  button: true,
                  enabled: items[i].onPressed != null,
                  child: InkWell(
                    onTap: items[i].onPressed,
                    canRequestFocus: items[i].onPressed != null,
                    child: SizedBox(
                      width: widths[i],
                      height: menuHeight,
                      child: Center(
                        child: Text(labels[i], style: style, maxLines: 1),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A compact visual mark with a transparent 44dp touch target.
class _PostMoreButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const _PostMoreButton({super.key, required this.label, this.onTap});
  @override
  Widget build(BuildContext context) => Tooltip(
    message: '更多操作',
    child: PressScale(
      semanticLabel: label,
      pressedOpacity: .6,
      onTap: onTap,
      child: SizedBox.square(
        dimension: ThreadTokens.authorMoreTarget,
        child: Center(
          child: SolidMoreIcon(
            opening: true,
            color: AppTokens.of(context).text3,
          ),
        ),
      ),
    ),
  );
}

/// Solid circles match the approved vector, independently of font metrics.
class SolidMoreIcon extends StatelessWidget {
  final bool opening;
  final Color color;
  const SolidMoreIcon({super.key, this.opening = false, required this.color});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(opening ? ThreadTokens.authorMoreIconSize : 16),
      painter: _SolidMorePainter(opening, color),
    ),
  );
}

class _SolidMorePainter extends CustomPainter {
  final bool opening;
  final Color color;
  const _SolidMorePainter(this.opening, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final x in opening ? [3.5, 9.0, 14.5] : [3.0, 8.0, 13.0]) {
      canvas.drawCircle(
        Offset(x, size.height / 2),
        opening ? 1.75 : 1.6,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SolidMorePainter oldDelegate) =>
      opening != oldDelegate.opening || color != oldDelegate.color;
}
