/// 帖子页与文章页共用的阅读工具栏。
///
/// 右钮在正文里显示评论数，进入评论区后原地变成“回到顶部”。
library;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:motor/motor.dart';

import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/surfaces.dart';
import '../design/thread_page_tokens.dart';
import '../design/typography.dart';
import 'press.dart';

/// Shares the actual toolbar geometry without rebuilding the reading content.
class ReadingBarAnchor extends InheritedWidget {
  final ValueListenable<double> hiddenProgress;
  final double bottomPadding;
  final bool reducedMotion;
  const ReadingBarAnchor({
    super.key,
    required this.hiddenProgress,
    required this.bottomPadding,
    this.reducedMotion = false,
    required super.child,
  });

  double get height =>
      ReadingBar.heightFor(bottomPadding: bottomPadding, threadStyle: true);
  double get surfaceTopInset => height - ThreadPageTokens.readingBarFadeHeight;

  static ReadingBarAnchor? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReadingBarAnchor>();

  @override
  bool updateShouldNotify(ReadingBarAnchor oldWidget) =>
      hiddenProgress != oldWidget.hiddenProgress ||
      bottomPadding != oldWidget.bottomPadding ||
      reducedMotion != oldWidget.reducedMotion;
}

class ReadingBar extends StatelessWidget {
  static const actionKey = ValueKey('reading-bar-action');
  static const favoriteKey = ValueKey('reading-bar-favorite');

  static double heightFor({
    required double bottomPadding,
    bool threadStyle = false,
  }) =>
      ThreadPageTokens.readingBarFadeHeight +
      ThreadPageTokens.readingBarSize +
      ThreadPageTokens.readingBarBottomPadding +
      bottomPadding;

  final String placeholder;
  final bool threadStyle;
  final VoidCallback onCompose;
  final int? count;
  final bool inComments;
  final VoidCallback onShowComments;
  final VoidCallback onBackToTop;
  final bool? favorited;
  final bool favoriteBusy;
  final int? favoriteCount;
  final VoidCallback? onToggleFavorite;

  const ReadingBar({
    super.key,
    required this.placeholder,
    this.threadStyle = false,
    required this.onCompose,
    this.count,
    required this.inComments,
    required this.onShowComments,
    required this.onBackToTop,
    this.favorited,
    this.favoriteBusy = false,
    this.favoriteCount,
    this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    const size = 44.0;
    const top = ThreadPageTokens.readingBarFadeHeight;
    final bottomInset = bottom + ThreadPageTokens.readingBarBottomPadding;
    final fadeStop =
        top / heightFor(bottomPadding: bottom, threadStyle: threadStyle);
    final background = threadStyle ? t.bg : t.grouped;
    final countLabel = favorited != null && (favoriteCount ?? 0) > 0
        ? favoriteCount
        : null;
    final replyLabel = (count ?? 0) > 0 ? count : null;
    final countStyle = AppType.footnote.copyWith(
      color: t.text2,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget action(double maxWidth, {required bool favorite}) {
      final switched = favorite ? favorited! : inComments;
      final label = favorite
          ? (switched ? '取消收藏' : '收藏')
          : (switched ? '回到顶部' : '查看评论');
      final number = favorite ? countLabel : replyLabel;
      final onTap = favorite
          ? (favoriteBusy ? null : onToggleFavorite)
          : (inComments ? onBackToTop : onShowComments);
      final showCount = number != null && (favorite || !switched);
      return Tooltip(
        message: label,
        child: PressScale(
          key: favorite ? favoriteKey : actionKey,
          onTap: onTap,
          semanticLabel: !showCount
              ? label
              : favorite
              ? '$label，$number 人收藏'
              : '$label，$number 条评论',
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              minWidth: size,
              minHeight: size,
              maxHeight: size,
            ),
            child: SingleMotionBuilder(
              value: switched ? 1.0 : 0.0,
              motion: favorite ? AppMotion.pop : AppMotion.select,
              active: !reduced,
              builder: (_, v, _) {
                final p = v.clamp(0.0, 1.0);
                final fraction = favorite ? 1.0 : 1 - p;
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: favorite && number == null
                        ? 0
                        : AppSpace.groupInset,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          Opacity(
                            opacity: 1 - p,
                            child: Transform.scale(
                              scale: 1 - .3 * p,
                              child: Icon(
                                favorite
                                    ? AppIcons.bookmark
                                    : AppIcons.comments,
                                size: 21,
                                color: t.text,
                              ),
                            ),
                          ),
                          Opacity(
                            opacity: p,
                            child: Transform.scale(
                              scale: .7 + .3 * p,
                              child: Icon(
                                favorite
                                    ? AppIcons.bookmarkFilled
                                    : AppIcons.up,
                                size: 21,
                                color: favorite ? t.accent : t.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (number != null && fraction > 0) ...[
                        SizedBox(width: 6 * fraction),
                        Flexible(
                          child: ExcludeSemantics(
                            child: Opacity(
                              opacity: fraction,
                              child: Align(
                                widthFactor: fraction,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('$number', style: countStyle),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      // 栏下垫一段页面底色渐变,滚动内容在这里自然淡出
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, fadeStop],
          colors: [background.withValues(alpha: 0), background],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, top, 16, bottomInset),
        child: DecoratedBox(
          key: const ValueKey('reading-float'),
          decoration: AppFaces.floating(t),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 窄屏或大字号下，给中间输入按钮留出图标与边距。

                const minCompose = 64.0;
                final available = constraints.maxWidth - minCompose;
                final maxButton = favorited == null
                    ? available
                    : countLabel == null
                    ? available - size
                    : available / 2;
                return Row(
                  children: [
                    if (favorited != null) ...[
                      action(maxButton, favorite: true),
                    ],
                    Expanded(
                      child: ComposeCapsule(
                        placeholder: placeholder,
                        onTap: onCompose,
                        color: Colors.transparent,
                        readingBar: true,
                      ),
                    ),
                    action(maxButton, favorite: false),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// "写回复…/写评论…"输入胶囊,点击打开编辑器。
/// 阅读工具栏和讨论弹层共用，弹层保留紧凑尺寸。
class ComposeCapsule extends StatelessWidget {
  final String placeholder;
  final VoidCallback? onTap;
  final Color? color;
  final bool readingBar;

  const ComposeCapsule({
    super.key,
    required this.placeholder,
    this.onTap,
    this.color,
    this.readingBar = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return PressScale(
      onTap: onTap,
      semanticLabel: placeholder,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color ?? t.fill,
          borderRadius: BorderRadius.circular(
            readingBar ? ThreadPageTokens.readingBarSize / 2 : AppRadii.full,
          ),
        ),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              SizedBox(width: readingBar ? 8 : 16),
              Icon(
                AppIcons.compose,
                size: readingBar ? 21 : 18,
                color: t.text3,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  placeholder,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.subhead.copyWith(color: t.text3),
                ),
              ),
              SizedBox(width: readingBar ? 8 : 12),
            ],
          ),
        ),
      ),
    );
  }
}
