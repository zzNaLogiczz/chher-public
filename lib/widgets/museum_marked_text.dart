/// 搜索命中的底色画成圆角:TextSpan 的底色只能是直角,跨行时每行各一段。
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../design/museum_tokens.dart';

/// [span] 里带 backgroundColor 的片段就是命中。
class MuseumMarkedText extends StatelessWidget {
  const MuseumMarkedText(this.span, {super.key, this.maxLines, this.overflow});

  final TextSpan span;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final marks = <TextRange>[];
    Color? color;
    var offset = 0;
    InlineSpan strip(InlineSpan value) {
      if (value is! TextSpan) return value;
      final start = offset;
      offset += value.text?.length ?? 0;
      var style = value.style;
      final background = style?.backgroundColor;
      if (background != null) {
        color = background;
        marks.add(TextRange(start: start, end: offset));
        // copyWith 去不掉底色,画成全透明。
        style = style!.copyWith(backgroundColor: background.withAlpha(0));
      }
      return TextSpan(
        text: value.text,
        style: style,
        children: value.children == null
            ? null
            : [for (final child in value.children!) strip(child)],
      );
    }

    final text = Text.rich(
      strip(span) as TextSpan,
      maxLines: maxLines,
      overflow: overflow,
    );
    return marks.isEmpty
        ? text
        : MuseumMarks(marks: marks, color: color!, child: text);
  }
}

/// 画在文字下面的命中底色。
class MuseumMarks extends SingleChildRenderObjectWidget {
  const MuseumMarks({
    super.key,
    required this.marks,
    required this.color,
    super.child,
  });

  final List<TextRange> marks;
  final Color color;

  @override
  RenderMuseumMarks createRenderObject(BuildContext context) =>
      RenderMuseumMarks(marks, color);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMuseumMarks renderObject,
  ) => renderObject
    ..marks = marks
    ..color = color
    ..markNeedsPaint();
}

class RenderMuseumMarks extends RenderProxyBox {
  RenderMuseumMarks(this.marks, this.color);

  List<TextRange> marks;
  Color color;

  RenderParagraph? get _paragraph {
    RenderObject? node = child;
    while (node != null && node is! RenderParagraph) {
      node = node is RenderProxyBox ? node.child : null;
    }
    return node as RenderParagraph?;
  }

  /// 每段命中在每一行上的一块。
  List<Rect> rects() {
    final paragraph = _paragraph;
    if (paragraph == null) return const [];
    final out = <Rect>[];
    for (final mark in marks) {
      final lines = <Rect>[];
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(baseOffset: mark.start, extentOffset: mark.end),
      )) {
        final rect = box.toRect();
        // 省略号后面看不见的行不画。
        if (rect.isEmpty || rect.center.dy > paragraph.size.height) continue;
        if (lines.isNotEmpty &&
            rect.center.dy > lines.last.top &&
            rect.center.dy < lines.last.bottom) {
          lines.last = lines.last.expandToInclude(rect);
        } else {
          lines.add(rect);
        }
      }
      out.addAll(lines);
    }
    return out;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paint = Paint()..color = color;
    for (final rect in rects()) {
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(rect.shift(offset), MuseumTokens.hitRadius),
        paint,
      );
    }
    super.paint(context, offset);
  }
}
