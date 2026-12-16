/// Compact views over already loaded forum replies. These widgets never fetch
/// content and never turn a loaded count into a source-wide total.
library;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';
import '../design/display_text.dart';
import '../ui/press.dart';
import '../ui/sheet_scaffold.dart' show HeaderTrailingRow;
import '../design/icons.dart';
import '../design/tokens.dart';
import '../design/avatar_tokens.dart';
import '../design/quote_tokens.dart';
import '../design/shapes.dart';
import '../design/thread_interaction_tokens.dart';
import '../design/typography.dart';
import '../models/models.dart';
import 'comment_mode_bar.dart';
import 'avatar_image.dart';

export 'comment_mode_bar.dart' show CommentViewMode;

/// 帖子沿用评论区共用的查看方式
typedef ThreadViewMode = CommentViewMode;

/// 评论区标题与查看方式保持同一行。
class ThreadCommentHeading extends StatelessWidget {
  /// The caller supplies reply count only; the opening post is excluded.
  final int loadedCount;
  final bool complete;
  final int? totalCount;
  final ThreadViewMode mode;
  final ValueChanged<ThreadViewMode> onModeChanged;

  /// 正在读取新查看方式的内容:计数换成等待指示
  final bool busy;
  final bool showAuthor;

  const ThreadCommentHeading({
    super.key,
    required this.loadedCount,
    required this.complete,
    this.totalCount,
    required this.mode,
    required this.onModeChanged,
    this.busy = false,
    this.showAuthor = true,
  }) : assert(loadedCount >= 0);

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final count = totalCount ?? loadedCount;
    return HeaderTrailingRow(
      trailingMinWidth:
          CommentModeTokens.inset * 2 +
          CommentModeTokens.hitHeight * (showAuthor ? 3 : 2),
      trailing: CommentModeBar(
        mode: mode,
        onChanged: onModeChanged,
        showAuthor: showAuthor,
        compact: true,
      ),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            '评论',
            style: AppType.title2.copyWith(
              fontSize: ThreadMetrics.headingSize,
              color: t.text,
            ),
          ),
          if (busy || count > 0) ...[
            const SizedBox(width: 8),
            Flexible(
              child: busy
                  ? const CommentModeBusy()
                  // Only a continuous, complete loaded range has a complete count.
                  : Text(
                      totalCount != null || complete ? '$count' : '已加载 $count',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.subhead.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: t.text3,
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class ThreadReplyStrip extends StatelessWidget {
  final List<Post> replies;
  final ValueChanged<Post> onOpen;
  final VoidCallback onOpenAll;
  final bool showAction;
  const ThreadReplyStrip({
    super.key,
    required this.replies,
    required this.onOpen,
    required this.onOpenAll,
    this.showAction = true,
  });

  @override
  Widget build(BuildContext context) {
    if (replies.isEmpty) return const SizedBox.shrink();
    final t = AppTokens.of(context);
    final count = replies.length;
    final previewCount = count > 2 ? 2 : count;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Indexing only these two entries is intentional. Do not map every
          // descendant into this group, even when a long thread has thousands.
          for (var i = 0; i < previewCount; i++)
            _ReplyPreview(post: replies[i], onOpen: onOpen, position: i),
          if (showAction)
            PressScale(
              semanticLabel: '查看已加载的 $count 条回复',
              onTap: onOpenAll,
              scale: .985,
              child: ExcludeSemantics(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Container(
                          width: ThreadInteractionTokens.expandLineWidth,
                          height: ThreadInteractionTokens.expandLineHeight,
                          color: t.text3,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '查看已加载的 $count 条回复',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppType.sizeFootnote,
                              fontWeight: FontWeight.w600,
                              height: 1.5,
                              color: t.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          SolarIconsBold.altArrowDown,
                          size: 16,
                          color: t.accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReplyPreview extends StatelessWidget {
  final Post post;
  final ValueChanged<Post> onOpen;
  final int position;
  const _ReplyPreview({
    required this.post,
    required this.onOpen,
    required this.position,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final summary = threadReplySummary(post);
    final author = post.author.trim();
    return PressScale(
      key: ValueKey('thread-reply-preview-${post.pid}-$position'),
      semanticLabel: '${author.isEmpty ? '回复' : author}，$summary，查看回复',
      onTap: () => onOpen(post),
      scale: .985,
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(SolarIconsBold.reply, size: 16, color: t.text2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    key: ValueKey('thread-reply-summary-${post.pid}-$position'),
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${author.isEmpty ? '回复' : author}：',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: t.text,
                          ),
                        ),
                        TextSpan(text: summary),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.sizeFootnote,
                      height: 1.55,
                      color: t.text2,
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
}

class ThreadReplyContext extends StatelessWidget {
  final PostReference reference;

  /// Supply only a same-thread loaded post. Post itself carries no thread ID,
  /// so the caller's conversation index is responsible for that locality check.
  final Post? target;
  final VoidCallback onOpen;
  const ThreadReplyContext({
    super.key,
    required this.reference,
    this.target,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final resolved = target?.pid == reference.pid ? target : null;
    final author = resolved?.author.trim() ?? '';
    final floor = resolved?.floorIsKnown == true ? resolved!.floor : null;
    final label = author.isEmpty
        ? '查看引用楼层'
        : floor == null
        ? '回复 $author'
        : '回复 $author #$floor';
    return PressScale(
      key: ValueKey('thread-reply-context-${reference.tid}-${reference.pid}'),
      semanticLabel: '$label，查看引用楼层',
      onTap: onOpen,
      scale: .985,
      pressedColor: t.fill2,
      child: ExcludeSemantics(
        child: Container(
          height: QuoteTokens.capsuleHeight,
          padding: const EdgeInsets.fromLTRB(9, 0, 10, 0),
          decoration: ShapeDecoration(
            color: t.fill,
            shape: appShape(QuoteTokens.capsuleRadius),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.quoteReply,
                size: QuoteTokens.arrowSize,
                color: t.text3,
              ),
              const SizedBox(width: 6),
              Text(
                '回复',
                style: TextStyle(
                  fontSize: AppType.sizeFootnote,
                  height: 1,
                  color: t.text3,
                ),
              ),
              const SizedBox(width: 6),
              _ReplyContextAvatar(author: author, url: resolved?.avatarUrl),
              const SizedBox(width: 6),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    text: author.isEmpty ? '引用楼层' : author,
                    style: TextStyle(
                      fontSize: AppType.sizeFootnote,
                      height: 1,
                      fontWeight: FontWeight.w600,
                      color: t.text2,
                    ),
                    children: [
                      if (floor != null)
                        TextSpan(
                          text: ' #$floor',
                          style: TextStyle(
                            fontSize: AppType.sizeFootnote,
                            height: 1,
                            fontWeight: FontWeight.w400,
                            color: t.text3,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                AppIcons.forward,
                size: QuoteTokens.arrowSize,
                color: t.text3,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReplyContextAvatar extends StatelessWidget {
  final String author;
  final String? url;
  const _ReplyContextAvatar({required this.author, this.url});

  @override
  Widget build(BuildContext context) {
    final imageUrl = url?.trim();
    if (imageUrl?.isNotEmpty == true) {
      return AvatarImage(
        name: author,
        url: imageUrl,
        size: QuoteTokens.avatarSize,
      );
    }
    final t = AppTokens.of(context);
    return AvatarFrame(
      size: QuoteTokens.avatarSize,
      child: ColoredBox(
        color: AvatarTokens.background(author, dark: t.isDark),
        child: Center(
          child: Text(
            AvatarTokens.initial(author),
            textScaler: TextScaler.noScaling,
            style: AvatarTokens.text(QuoteTokens.avatarSize),
          ),
        ),
      ),
    );
  }
}

/// Read at most 120 visible graphemes, directly from non-quote text blocks.
/// No concatenation of a complete long post, quote traversal, or image loading.
String threadReplySummary(Post post) {
  final text = StringBuffer();
  var length = 0;
  var space = false;
  var hasImage = false;
  const limit = 120;
  for (final block in post.content) {
    if (block is ImageBlock) hasImage = true;
    if (block is! TextBlock) continue;
    if (length > 0) space = true;
    for (final char in block.text.characters) {
      if (char.trim().isEmpty) {
        if (length > 0) space = true;
        continue;
      }
      if (length + (space ? 1 : 0) >= limit) {
        final excerpt = normalizeDisplayText(text.toString());
        return excerpt.endsWith('…') ? excerpt : '$excerpt…';
      }
      if (space) {
        text.write(' ');
        length++;
        space = false;
      }
      text.write(char);
      length++;
    }
  }
  if (length > 0) return normalizeDisplayText(text.toString());
  return hasImage ? '图片回复' : '查看回复';
}
