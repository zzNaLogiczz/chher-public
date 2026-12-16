/// 带表情或链接的正文段落
///
/// 论坛表情是穿插在文字里的小图,必须内联渲染;站外链接留在句子里可点。
/// 只有文字时退回 SelectableText,长文仍然可以选中复制。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/link_target.dart';
import '../core/reading_prefs.dart';
import '../design/reading_fonts.dart';
import '../design/content_element_tokens.dart';
import '../design/icons.dart';
import '../design/link_card_tokens.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../models/models.dart';
import '../search/thread_search_highlight.dart';
import 'link_opener.dart';
import 'net_image.dart';

class RichContentText extends StatefulWidget {
  /// CommentBody owns taps and long presses for replyable text.
  final bool replyTarget;
  final TextBlock block;
  final TextStyle? style;
  final String? prefix;
  final TextStyle? prefixStyle;

  const RichContentText({
    super.key,
    required this.block,
    this.replyTarget = false,
    this.style,
    this.prefix,
    this.prefixStyle,
  });

  @override
  State<RichContentText> createState() => _RichContentTextState();
}

class _RichContentTextState extends State<RichContentText> {
  /// 表情按文字高度走,稍大一点才看得清
  static const double _smileySize = 20;

  /// 每次构建重新生成,旧的要释放,否则识别器泄漏
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _releaseRecognizers();
    super.dispose();
  }

  void _releaseRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final heading = block.heading;
    final style = heading == null
        ? widget.style
        : (widget.style ?? DefaultTextStyle.of(context).style).copyWith(
            height: heading == ContentHeading.large
                ? ContentElementTokens.largeHeadingHeight
                : ContentElementTokens.smallHeadingHeight,
          );
    final alignment = switch (block.alignment) {
      ContentAlignment.center => TextAlign.center,
      ContentAlignment.left => TextAlign.left,
      ContentAlignment.right => TextAlign.right,
      ContentAlignment.justify => TextAlign.justify,
      null => null,
    };
    _releaseRecognizers();
    final t = AppTokens.of(context);
    final base = style ?? DefaultTextStyle.of(context).style;
    final searchHighlight = SearchHighlightScope.maybeOf(context);
    Widget paragraph;
    if (widget.replyTarget &&
        !block.hasInline &&
        widget.prefix == null &&
        searchHighlight == null) {
      // Avoid mounting an EditableText and its selection overlay for every
      // short reply. Copy remains available from the row’s long-press menu.
      paragraph = Text(block.text, style: style, textAlign: alignment);
    } else if (!widget.replyTarget &&
        !block.hasInline &&
        widget.prefix == null) {
      paragraph = searchHighlight == null
          ? SelectableText(block.text, style: style, textAlign: alignment)
          : SelectableText.rich(
              highlightedTextSpan(
                block.text,
                base,
                searchHighlight,
                highlightStyle: base.copyWith(
                  backgroundColor: t.accent.withValues(alpha: .15),
                ),
                currentStyle: base.copyWith(
                  backgroundColor: t.accent.withValues(alpha: .30),
                ),
              ),
              style: style,
              textAlign: alignment,
            );
    } else {
      final background = t.bg;
      final span = TextSpan(
        children: [
          if (widget.prefix != null)
            TextSpan(text: widget.prefix, style: widget.prefixStyle),
          if (!block.hasInline)
            highlightedTextSpan(
              block.text,
              base,
              searchHighlight,
              highlightStyle: base.copyWith(
                backgroundColor: t.accent.withValues(alpha: .15),
              ),
              currentStyle: base.copyWith(
                backgroundColor: t.accent.withValues(alpha: .30),
              ),
            ),
          for (var i = 0; i < block.nodes.length; i++)
            ...switch (block.nodes[i]) {
              final InlineText node => [
                contentTextSpan(
                  node,
                  base,
                  t,
                  background,
                  highlight: searchHighlight,
                ),
              ],
              InlineSmiley(:final url) => [_smiley(url)],
              final InlineLink link => _link(
                context,
                t,
                link,
                _inlineStyle(link.style, base, t, background),
                // 站内帖子与文章在 App 里打开,不画离开 App 的小箭头
                showArrow:
                    link.target is! ThreadLink &&
                    link.target is! ArticleLink &&
                    (i + 1 >= block.nodes.length ||
                        !_sameLink(link, block.nodes[i + 1])),
              ),
            },
        ],
      );
      final selectableFormatting =
          block.nodes.every((node) => node is InlineText) &&
          block.nodes.whereType<InlineText>().any((node) => node.style != null);
      paragraph =
          !widget.replyTarget && (!block.hasInline || selectableFormatting)
          ? SelectableText.rich(span, style: style, textAlign: alignment)
          : Text.rich(span, style: style, textAlign: alignment);
    }
    if (alignment != null) {
      paragraph = SizedBox(width: double.infinity, child: paragraph);
    }
    if (heading != null) {
      return Semantics(
        headingLevel: heading == ContentHeading.large ? 2 : 3,
        child: paragraph,
      );
    }
    if (block.listDepth == 0) return paragraph;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start:
            (block.listDepth.clamp(1, 4) - 1) *
            ContentElementTokens.listMarkerWidth,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: ContentElementTokens.listMarkerWidth,
            ),
            child: Text(
              block.listMarker ?? '',
              style: base.copyWith(color: t.text2),
            ),
          ),
          Expanded(child: paragraph),
        ],
      ),
    );
  }

  InlineSpan _smiley(String url) => WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: NetImage(
        url: url,
        width: _smileySize,
        height: _smileySize,
        fit: BoxFit.contain,
      ),
    ),
  );

  /// 正文链接不写红字(v1 规则:大段正文里的红字会被读成警告):
  /// 墨色 500 + 浅朱下划线;后面的小箭头说明点开会离开 App
  List<InlineSpan> _link(
    BuildContext context,
    AppTokens t,
    InlineLink link,
    TextStyle? formatting, {
    required bool showArrow,
  }) {
    final recognizer = TapGestureRecognizer()
      ..onTap = () => openLinkTarget(context, link.target);
    _recognizers.add(recognizer);
    final size = (widget.style?.fontSize ?? 17) * .75;
    return [
      TextSpan(
        text: link.text,
        recognizer: recognizer,
        style:
            TextStyle(
                  color: t.text,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                  decorationColor: LinkCardTokens.externalUnderline(t),
                  decorationThickness: 1.2,
                )
                .merge(formatting)
                .copyWith(
                  decoration: _decoration(
                    true,
                    link.style?.strikeThrough ?? false,
                  ),
                ),
      ),
      if (showArrow)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(left: 2),
            child: ExcludeSemantics(
              child: Icon(AppIcons.externalLink, size: size, color: t.accent),
            ),
          ),
        ),
    ];
  }
}

bool _sameLink(InlineLink current, InlineNode next) =>
    next is InlineLink && identical(current.target, next.target);

TextSpan contentTextSpan(
  InlineText node,
  TextStyle base,
  AppTokens t,
  Color background, {
  SearchHighlight? highlight,
}) {
  if (highlight == null) {
    return TextSpan(
      text: node.text,
      style: _inlineStyle(node.style, base, t, background),
    );
  }
  return highlightedTextSpan(
    node.text,
    _inlineStyle(node.style, base, t, background) ?? base,
    highlight,
    highlightStyle: base.copyWith(
      backgroundColor: t.accent.withValues(alpha: .15),
    ),
    currentStyle: base.copyWith(
      backgroundColor: t.accent.withValues(alpha: .30),
    ),
  );
}

TextDecoration? _decoration(bool underline, bool strike) =>
    switch ((underline, strike)) {
      (true, true) => TextDecoration.combine([
        TextDecoration.underline,
        TextDecoration.lineThrough,
      ]),
      (true, false) => TextDecoration.underline,
      (false, true) => TextDecoration.lineThrough,
      (false, false) => null,
    };

TextStyle? _inlineStyle(
  InlineStyle? style,
  TextStyle base,
  AppTokens t,
  Color background,
) {
  if (style == null) return null;
  final sourceBackground = style.backgroundColor;
  final dark = t.isDark;
  final highlight = sourceBackground == null
      ? null
      : dark &&
            sourceBackground ==
                ContentElementTokens.readingHighlightLight.toARGB32()
      ? ContentElementTokens.readingHighlightDark
      : Color(sourceBackground);
  final surface = highlight == null
      ? background
      : Color.alphaBlend(highlight, background);
  final sourceColor = style.color;
  final color = sourceColor == null && (!dark || highlight == null)
      ? null
      : !dark
      ? Color(sourceColor!)
      : ContentElementTokens.readingColorsDark[sourceColor] ??
            _contrastingColor(
              sourceColor == null ? (base.color ?? t.text) : Color(sourceColor),
              surface,
            );
  final family = switch (style.font) {
    ContentFont.serif => ReadingFont.notoSerif.spec.family,
    ContentFont.monospace => 'monospace',
    ContentFont.kai => AppType.kaiFontFamily,
    ContentFont.fangsong => ReadingFont.zhuque.spec.family,
    null => null,
  };
  final weight = style.fontWeight;
  final scale = style.fontScale;
  return TextStyle(
    color: color,
    backgroundColor: highlight,
    fontSize: scale == null
        ? null
        : (base.fontSize ?? AppType.sizeBody) * scale,
    fontFamily: family,
    fontFamilyFallback: family == null
        ? null
        : [
            // 内置字体缺的生僻字先找系统里的同类字体。
            if (style.font == ContentFont.serif) ...[
              'Songti SC',
              'Noto Serif CJK SC',
              'SimSun',
            ],
            if (style.font == ContentFont.fangsong) ...[
              'STFangsong',
              'FangSong',
            ],
            ?base.fontFamily,
            ...?base.fontFamilyFallback,
          ],
    fontWeight: weight == null
        ? null
        : FontWeight.values[(weight / 100).round().clamp(1, 9) - 1],
    fontStyle: switch (style.italic) {
      true => FontStyle.italic,
      false => FontStyle.normal,
      null => null,
    },
    decoration: _decoration(style.underline, style.strikeThrough),
  );
}

Color _contrastingColor(Color source, Color background) {
  if (source.a == 0) return source;
  final backgroundLum = background.computeLuminance();
  bool passes(Color color) {
    final luminance = Color.alphaBlend(color, background).computeLuminance();
    final a = luminance + .05;
    final b = backgroundLum + .05;
    return a >= 3 * b || b >= 3 * a;
  }

  if (passes(source)) return source;
  final hsl = HSLColor.fromColor(source);
  final lightness = hsl.lightness;

  Color? adjust(HSLColor color, double end) {
    var pass = end;
    if (!passes(color.withLightness(pass).toColor())) return null;
    var fail = lightness;
    for (var i = 0; i < 10; i++) {
      final mid = (pass + fail) / 2;
      if (passes(color.withLightness(mid).toColor())) {
        pass = mid;
      } else {
        fail = mid;
      }
    }
    return color.withLightness(pass).toColor();
  }

  final lighter = adjust(hsl, 1);
  final darker = adjust(hsl, 0);
  if (lighter == null && darker == null) {
    final opaque = hsl.withAlpha(1);
    return adjust(opaque, 1) ?? adjust(opaque, 0)!;
  }
  if (lighter == null) return darker!;
  if (darker == null) return lighter;
  return (HSLColor.fromColor(lighter).lightness - lightness).abs() <=
          (HSLColor.fromColor(darker).lightness - lightness).abs()
      ? lighter
      : darker;
}

/// 分隔线沿用阅读稿中的三个点。
class ContentDivider extends StatelessWidget {
  const ContentDivider({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Padding(
      padding: const EdgeInsets.only(
        top: ContentElementTokens.dividerTop,
        bottom: ContentElementTokens.dividerBottom,
      ),
      child: Center(
        child: Text(
          '• • •',
          style: ContentElementTokens.dividerStyle.copyWith(
            color: AppTokens.of(context).text3,
          ),
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
}
