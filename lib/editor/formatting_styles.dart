import 'package:flutter/services.dart';

import 'editor_document.dart';
import 'formatting_panel.dart';

EditorFontSize? _size(FormatChoice choice) => switch (choice) {
  FormatChoice.largeSize => EditorFontSize.large,
  FormatChoice.smallSize => EditorFontSize.small,
  _ => null,
};

EditorFont? _font(FormatChoice choice) => switch (choice) {
  FormatChoice.serif => EditorFont.serif,
  FormatChoice.monospace => EditorFont.monospace,
  FormatChoice.kai => EditorFont.kai,
  _ => null,
};

ParagraphType _type(FormatChoice choice) => switch (choice) {
  FormatChoice.largeHeading => ParagraphType.largeHeading,
  FormatChoice.smallHeading => ParagraphType.smallHeading,
  FormatChoice.unordered => ParagraphType.unorderedList,
  FormatChoice.ordered => ParagraphType.orderedList,
  FormatChoice.quote => ParagraphType.quote,
  _ => ParagraphType.body,
};

ParagraphAlignment _alignment(FormatChoice choice) =>
    choice == FormatChoice.center
    ? ParagraphAlignment.center
    : ParagraphAlignment.left;

bool isInlineFormatting(FormatTool tool) => switch (tool) {
  FormatTool.emphasis ||
  FormatTool.color ||
  FormatTool.highlight ||
  FormatTool.size ||
  FormatTool.font => true,
  _ => false,
};

bool formattingIsActive(
  ParagraphBlock block,
  TextRange? selection,
  FormatTool tool,
  FormatChoice choice,
) {
  if (tool == FormatTool.alignment) {
    return block.alignment == _alignment(choice);
  }
  if (tool == FormatTool.divider) return false;
  if (!isInlineFormatting(tool)) return block.type == _type(choice);
  if (selection == null) return false;
  return _runs(
    block,
    selection,
  ).every((range) => _inlineIsActive(range.style, tool, choice));
}

bool _inlineIsActive(
  EditorInlineStyle style,
  FormatTool tool,
  FormatChoice choice,
) => switch (tool) {
  FormatTool.emphasis => switch (choice) {
    FormatChoice.bold => style.bold,
    FormatChoice.italic => style.italic,
    FormatChoice.underline => style.underline,
    FormatChoice.strike => style.strikeThrough,
    _ => false,
  },
  FormatTool.color => style.color == choice.color?.toARGB32(),
  FormatTool.highlight => style.highlighted,
  FormatTool.size => style.size == _size(choice),
  FormatTool.font => style.font == _font(choice),
  _ => false,
};

ParagraphBlock applyFormatting(
  ParagraphBlock block,
  TextRange? selection,
  FormatTool tool,
  FormatChoice choice, {
  required bool toggle,
}) {
  final reset = toggle && formattingIsActive(block, selection, tool, choice);
  switch (tool) {
    case FormatTool.heading || FormatTool.list || FormatTool.quote:
      return block.copyWith(type: reset ? ParagraphType.body : _type(choice));
    case FormatTool.alignment:
      return block.copyWith(
        alignment: reset ? ParagraphAlignment.left : _alignment(choice),
      );
    case FormatTool.divider:
      return block;
    default:
      if (selection == null) return block;
      return _changeInline(
        block,
        selection,
        (style) => EditorInlineStyle(
          bold: choice == FormatChoice.bold ? !reset : style.bold,
          italic: choice == FormatChoice.italic ? !reset : style.italic,
          underline: choice == FormatChoice.underline
              ? !reset
              : style.underline,
          strikeThrough: choice == FormatChoice.strike
              ? !reset
              : style.strikeThrough,
          color: tool == FormatTool.color
              ? (reset ? null : choice.color?.toARGB32())
              : style.color,
          highlighted: tool == FormatTool.highlight
              ? !reset
              : style.highlighted,
          size: tool == FormatTool.size
              ? (reset ? null : _size(choice))
              : style.size,
          font: tool == FormatTool.font
              ? (reset ? null : _font(choice))
              : style.font,
        ),
      );
  }
}

ParagraphBlock clearInlineFormatting(
  ParagraphBlock block,
  TextRange selection,
) => _changeInline(block, selection, (_) => const EditorInlineStyle());

Iterable<InlineStyleRange> _runs(ParagraphBlock block, TextRange range) sync* {
  var offset = range.start;
  for (final item in block.styles) {
    if (item.end <= offset) continue;
    if (item.start >= range.end) break;
    if (item.start > offset) {
      yield InlineStyleRange(offset, item.start, const EditorInlineStyle());
    }
    final end = item.end.clamp(offset, range.end);
    yield InlineStyleRange(item.start.clamp(offset, end), end, item.style);
    offset = end;
  }
  if (offset < range.end) {
    yield InlineStyleRange(offset, range.end, const EditorInlineStyle());
  }
}

ParagraphBlock _changeInline(
  ParagraphBlock block,
  TextRange selection,
  EditorInlineStyle Function(EditorInlineStyle) change,
) {
  final styles = <InlineStyleRange>[];
  void add(int start, int end, EditorInlineStyle style) {
    if (style == const EditorInlineStyle()) return;
    final previous = styles.lastOrNull;
    if (previous != null && previous.end == start && previous.style == style) {
      styles[styles.length - 1] = InlineStyleRange(previous.start, end, style);
    } else {
      styles.add(InlineStyleRange(start, end, style));
    }
  }

  for (final range in block.slice(0, selection.start).styles) {
    add(range.start, range.end, range.style);
  }
  for (final range in _runs(block, selection)) {
    add(range.start, range.end, change(range.style));
  }
  for (final range in block.slice(selection.end).styles) {
    add(range.start + selection.end, range.end + selection.end, range.style);
  }
  return block.copyWith(styles: List.unmodifiable(styles));
}
