import 'dart:ui' show Rect;

import '../models/models.dart' show ContentFont;

class EditorDocument {
  const EditorDocument(this.blocks);

  final List<EditorBlock> blocks;
}

sealed class EditorBlock {
  const EditorBlock();
}

enum ParagraphType {
  body,
  largeHeading,
  smallHeading,
  quote,
  unorderedList,
  orderedList;

  bool get isList => this == unorderedList || this == orderedList;
}

enum ParagraphAlignment { left, center }

class ParagraphBlock extends EditorBlock {
  const ParagraphBlock({
    this.text = '',
    this.type = ParagraphType.body,
    this.alignment = ParagraphAlignment.left,
    this.styles = const [],
  });

  final String text;
  final ParagraphType type;
  final ParagraphAlignment alignment;

  /// Ordered, nonoverlapping ranges measured in UTF-16 offsets.
  final List<InlineStyleRange> styles;

  ParagraphBlock copyWith({
    String? text,
    ParagraphType? type,
    ParagraphAlignment? alignment,
    List<InlineStyleRange>? styles,
  }) => ParagraphBlock(
    text: text ?? this.text,
    type: type ?? this.type,
    alignment: alignment ?? this.alignment,
    styles: styles ?? this.styles,
  );

  ParagraphBlock slice(int start, [int? end]) {
    final limit = end ?? text.length;
    return copyWith(
      text: text.substring(start, limit),
      styles: [
        for (final range in styles)
          if (range.end > start && range.start < limit && start < limit)
            InlineStyleRange(
              range.start.clamp(start, limit) - start,
              range.end.clamp(start, limit) - start,
              range.style,
            ),
      ],
    );
  }
}

enum EditorFontSize { small, large }

typedef EditorFont = ContentFont;

class EditorInlineStyle {
  const EditorInlineStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikeThrough = false,
    this.color,
    this.highlighted = false,
    this.size,
    this.font,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikeThrough;
  final int? color;
  final bool highlighted;
  final EditorFontSize? size;
  final EditorFont? font;

  Object get _fields =>
      (bold, italic, underline, strikeThrough, color, highlighted, size, font);

  @override
  bool operator ==(Object other) =>
      other is EditorInlineStyle && _fields == other._fields;

  @override
  int get hashCode => _fields.hashCode;
}

class InlineStyleRange {
  const InlineStyleRange(this.start, this.end, this.style)
    : assert(start >= 0 && start < end);

  final int start;
  final int end;
  final EditorInlineStyle style;

  InlineStyleRange shift(int offset) =>
      InlineStyleRange(start + offset, end + offset, style);
}

enum ImageLayout {
  sequential,
  sideBySide,
  stacked,
  triptych,
  oneLargeTwoSmall,
  gridFour,
  grid,
  oneLargeThreeSmall,
  oneLargeFourSmall,
  originalRatio,
}

class ImageBlock extends EditorBlock {
  const ImageBlock({
    this.attachmentIds = const [],
    this.photos = const [],
    this.layout = ImageLayout.sequential,
    this.compositeAttachmentId,
    this.caption,
  });

  final List<String> attachmentIds;
  final List<EditorPhoto> photos;
  final ImageLayout layout;
  final String? compositeAttachmentId;
  final String? caption;

  ImageBlock copyWith({
    List<EditorPhoto>? photos,
    ImageLayout? layout,
    String? caption,
  }) => ImageBlock(
    photos: photos ?? this.photos,
    attachmentIds: attachmentIds,
    layout: layout ?? this.layout,
    compositeAttachmentId: compositeAttachmentId,
    caption: caption ?? this.caption,
  );
}

/// A draft reference to a local attachment and its crop in oriented coordinates.
class EditorPhoto {
  const EditorPhoto(this.id, {this.crop});

  final int id;
  final Rect? crop;
}

class DividerBlock extends EditorBlock {
  const DividerBlock();
}
