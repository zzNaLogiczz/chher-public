import 'package:flutter/painting.dart';

import '../design/content_element_tokens.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import 'editor_document.dart';

TextStyle editorParagraphStyle(ParagraphType type, TextStyle base) =>
    switch (type) {
      ParagraphType.largeHeading => AppType.title2.copyWith(color: base.color),
      ParagraphType.smallHeading => base.copyWith(
        fontSize: (base.fontSize ?? AppType.sizeBody) * 1.12,
        fontWeight: FontWeight.w700,
        height: ContentElementTokens.smallHeadingHeight,
      ),
      _ => base,
    };

double editorParagraphBottom(ParagraphType type) => switch (type) {
  ParagraphType.largeHeading => ContentElementTokens.largeHeadingBottom,
  ParagraphType.smallHeading => ContentElementTokens.smallHeadingBottom,
  _ => 4,
};

const editorQuoteInsets = EdgeInsets.symmetric(horizontal: 12, vertical: 4);

List<int> editorListNumbers(Iterable<EditorBlock> blocks) {
  var number = 0;
  ParagraphAlignment? alignment;
  final numbers = <int>[];
  for (final block in blocks) {
    if (block is ParagraphBlock && block.type == ParagraphType.orderedList) {
      number = alignment == block.alignment ? number + 1 : 1;
      alignment = block.alignment;
    } else {
      number = 0;
      alignment = null;
    }
    numbers.add(number);
  }
  return numbers;
}

TextStyle editorInlineTextStyle(
  EditorInlineStyle style,
  TextStyle? base,
  AppTokens tokens,
) {
  final sourceColor = style.color;
  final fontSize = base?.fontSize ?? AppType.sizeBody;
  return TextStyle(
    color: sourceColor == null
        ? null
        : (tokens.isDark
                  ? ContentElementTokens.readingColorsDark[sourceColor]
                  : null) ??
              Color(sourceColor),
    backgroundColor: !style.highlighted
        ? null
        : tokens.isDark
        ? ContentElementTokens.readingHighlightDark
        : ContentElementTokens.readingHighlightLight,
    fontWeight: style.bold ? FontWeight.w700 : null,
    fontStyle: style.italic ? FontStyle.italic : null,
    decoration: switch ((style.underline, style.strikeThrough)) {
      (true, true) => TextDecoration.combine([
        TextDecoration.underline,
        TextDecoration.lineThrough,
      ]),
      (true, false) => TextDecoration.underline,
      (false, true) => TextDecoration.lineThrough,
      (false, false) => null,
    },
    fontSize: switch (style.size) {
      EditorFontSize.small => fontSize * .85,
      EditorFontSize.large => fontSize * 1.12,
      null => null,
    },
    fontFamily: switch (style.font) {
      EditorFont.serif => 'serif',
      EditorFont.monospace => 'monospace',
      EditorFont.kai => AppType.kaiFontFamily,
      EditorFont.fangsong => 'ChhersFangsong',
      null => null,
    },
    fontFamilyFallback: switch (style.font) {
      EditorFont.serif => [
        'Songti SC',
        'Noto Serif CJK SC',
        'SimSun',
        ...?base?.fontFamilyFallback,
      ],
      EditorFont.kai ||
      EditorFont.fangsong => [?base?.fontFamily, ...?base?.fontFamilyFallback],
      _ => null,
    },
  );
}
