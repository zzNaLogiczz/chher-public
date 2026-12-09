/// Quote card with a signature header and one whole-card action.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../design/icons.dart';
import '../core/display_time.dart';
import '../design/avatar_tokens.dart';
import '../design/motion.dart';
import '../design/quote_tokens.dart';
import '../design/shapes.dart';
import '../design/tokens.dart';
import '../widgets/avatar_image.dart';
import 'press.dart';

class QuoteView extends StatefulWidget {
  final String author;
  final String? timeRaw;
  final String? avatarUrl;
  final String text;
  final int collapsedLines;
  final bool collapsible;
  final VoidCallback? onOpenReference;
  final TextStyle? bodyStyle;
  final TextSpan? styledText;
  final Widget? content;
  final Widget? expandedContent;

  const QuoteView({
    super.key,
    required this.author,
    required this.text,
    this.timeRaw,
    this.avatarUrl,
    this.collapsedLines = QuoteTokens.collapsedLines,
    this.collapsible = true,
    this.onOpenReference,
    this.bodyStyle,
    this.styledText,
    this.content,
    this.expandedContent,
  });

  @override
  State<QuoteView> createState() => _QuoteViewState();
}

class _QuoteViewState extends State<QuoteView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal;
  bool _expanded = false;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(vsync: this);
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
      _opened = true;
    });
    AppMotion.settle(
      _reveal,
      target: _expanded ? 1 : 0,
      motion: AppMotion.reveal,
      reduced: MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _reveal.value = _expanded ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(covariant QuoteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.author != widget.author) {
      _expanded = _opened = false;
      _reveal.value = 0;
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  Widget _avatar(AppTokens t) {
    final url = widget.avatarUrl?.trim();
    if (url?.isNotEmpty == true) {
      return AvatarImage(
        name: widget.author,
        url: url,
        size: QuoteTokens.avatarSize,
      );
    }
    final name = widget.author.trim();
    return AvatarFrame(
      size: QuoteTokens.avatarSize,
      child: ColoredBox(
        color: AvatarTokens.background(name, dark: t.isDark),
        child: Center(
          child: Text(
            AvatarTokens.initial(name),
            textScaler: TextScaler.noScaling,
            style: AvatarTokens.text(QuoteTokens.avatarSize),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final body = (widget.bodyStyle ?? QuoteTokens.body).copyWith(
      color: t.text2,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final styledText = widget.styledText;
        final preview = TextPainter(
          text: styledText == null
              ? TextSpan(text: widget.text, style: body)
              : TextSpan(style: body, children: [styledText]),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: widget.collapsedLines,
        )..layout(maxWidth: constraints.maxWidth);
        final longQuote =
            preview.didExceedMaxLines || widget.expandedContent != null;
        final collapsedHeight = preview.height;
        preview.dispose();
        final lineHeight = body.fontSize! * (body.height ?? 1);
        final canExpand =
            widget.collapsible &&
            widget.onOpenReference == null &&
            (longQuote ||
                collapsedHeight >= lineHeight * widget.collapsedLines - .5);
        final text =
            widget.content ??
            (styledText == null
                ? Text(
                    widget.text,
                    style: body,
                    maxLines: _expanded ? null : widget.collapsedLines,
                    overflow: TextOverflow.clip,
                  )
                : Text.rich(
                    styledText,
                    style: body,
                    maxLines: _expanded ? null : widget.collapsedLines,
                    overflow: TextOverflow.clip,
                  ));
        final card = Padding(
          padding: QuoteTokens.padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _avatar(t),
                  const SizedBox(width: QuoteTokens.avatarGap),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: QuoteTokens.author.copyWith(color: t.text),
                          ),
                        ),
                        if (widget.timeRaw?.trim().isNotEmpty == true) ...[
                          const SizedBox(width: QuoteTokens.signatureGap),
                          Text(
                            formatDisplayTime(raw: widget.timeRaw),
                            style: QuoteTokens.time.copyWith(color: t.text3),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (canExpand || widget.onOpenReference != null)
                    const SizedBox(width: QuoteTokens.signatureGap),
                  if (canExpand)
                    Icon(
                      _expanded ? AppIcons.up : AppIcons.down,
                      size: QuoteTokens.arrowSize,
                      color: t.text3,
                    )
                  else if (widget.onOpenReference != null)
                    Icon(
                      AppIcons.forward,
                      size: QuoteTokens.arrowSize,
                      color: t.text3,
                    ),
                ],
              ),
              const SizedBox(height: QuoteTokens.gap),
              if (canExpand)
                _QuoteReveal(
                  animation: _reveal,
                  collapsedHeight: collapsedHeight,
                  fadeColor: t.fill,
                  child: _opened && widget.expandedContent != null
                      ? widget.expandedContent!
                      : text,
                )
              else
                text,
            ],
          ),
        );
        final action = widget.onOpenReference ?? (canExpand ? _toggle : null);
        if (action == null) {
          return DecoratedBox(
            decoration: BoxDecoration(
              color: t.fill,
              borderRadius: BorderRadius.circular(QuoteTokens.radius),
            ),
            child: card,
          );
        }
        return PressScale(
          onTap: action,
          semanticLabel: widget.onOpenReference != null
              ? '查看引用楼层'
              : _expanded
              ? '收起引用'
              : '展开引用',
          scale: .985,
          pressedColor: t.fill2,
          pressedRadius: QuoteTokens.radius,
          surroundScaledChild: (scaled) => AppClip.borderRadius(
            borderRadius: BorderRadius.circular(QuoteTokens.radius),
            child: scaled,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.fill,
              borderRadius: BorderRadius.circular(QuoteTokens.radius),
            ),
            child: card,
          ),
        );
      },
    );
  }
}

class _QuoteReveal extends SingleChildRenderObjectWidget {
  final Animation<double> animation;
  final double collapsedHeight;
  final Color fadeColor;

  const _QuoteReveal({
    required this.animation,
    required this.collapsedHeight,
    required this.fadeColor,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderQuoteReveal(animation, collapsedHeight, fadeColor);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderQuoteReveal renderObject,
  ) {
    renderObject
      ..collapsedHeight = collapsedHeight
      ..fadeColor = fadeColor
      ..markNeedsLayout()
      ..markNeedsPaint();
  }
}

class _RenderQuoteReveal extends RenderProxyBox {
  final Animation<double> animation;
  double collapsedHeight;
  Color fadeColor;

  _RenderQuoteReveal(this.animation, this.collapsedHeight, this.fadeColor);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    animation.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    animation.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void performLayout() {
    // Child constraints never change during the spring: reuse its paragraph layout.
    child!.layout(
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity),
      parentUsesSize: true,
    );
    final firstLines = math.min(collapsedHeight, child!.size.height);
    size = constraints.constrain(
      Size(
        child!.size.width,
        firstLines +
            (child!.size.height - firstLines) * animation.value.clamp(0, 1),
      ),
    );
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
    if (animation.value >= 1 || child!.size.height <= collapsedHeight) return;
    final rect = Rect.fromLTWH(
      offset.dx,
      offset.dy + size.height - QuoteTokens.fadeHeight,
      size.width,
      QuoteTokens.fadeHeight,
    );
    context.canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            fadeColor.withValues(alpha: 0),
            fadeColor.withValues(alpha: (1 - animation.value).clamp(0, 1)),
          ],
        ).createShader(rect),
    );
  }
}
