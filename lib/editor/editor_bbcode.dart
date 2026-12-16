import 'editor_document.dart';

/// Keep the editable images alongside a BBCode snapshot of their positions.
/// Publish-time attachment IDs are independent of these draft references.
class EditorDraftBody {
  EditorDraftBody(EditorDocument document)
    : _blocks = List.of(document.blocks, growable: false);

  List<EditorBlock> _blocks;
  late final String bbcode = _encode();

  String _encode() {
    final text = _blocks
        .whereType<ParagraphBlock>()
        .map((paragraph) => paragraph.text.toLowerCase())
        .join('\n');
    final encoded = _codec.encode(
      EditorDocument([
        for (final block in _blocks)
          if (block is ImageBlock)
            ImageBlock(attachmentIds: [_remember(block, text)])
          else
            block,
      ]),
    );
    _blocks = const [];
    return encoded;
  }

  static const _codec = EditorBbcode();
  final _images = <String, ImageBlock>{};
  int _next = 0;

  String _remember(ImageBlock block, String text) {
    String marker;
    do {
      marker = '${_next++}'.padLeft(24, '0');
    } while (text.contains('[attachimg]$marker[/attachimg]'));
    _images[marker] = block;
    return marker;
  }

  EditorDocument restore() => EditorDocument([
    for (final block in _codec.decode(bbcode).blocks)
      if (block is ImageBlock)
        _images[block.attachmentIds.single] ?? block
      else
        block,
  ]);
}

/// The Discuz BBCode subset shared by editor drafts and post submissions.
class EditorBbcode {
  const EditorBbcode();

  static const _center = '[align=center]';
  static const _centerEnd = '[/align]';
  static const _captionStart = '[size=2][color=#8B8D98]';
  static const _captionEnd = '[/color][/size]';
  static const _highlight = '#FFE770';
  static const _fontFaces = {
    EditorFont.serif: '宋体,Songti SC,serif',
    EditorFont.monospace: 'monospace',
    EditorFont.kai: '楷体,KaiTi,STKaiti,Kaiti SC',
    EditorFont.fangsong: '仿宋,FangSong,STFangsong',
  };

  static EditorFont? _parseFont(String? value) {
    final face = value?.toLowerCase();
    for (final entry in _fontFaces.entries) {
      if (entry.value.toLowerCase() == face) return entry.key;
    }
    return null;
  }

  // Structural tags delimit their own rows. Attachments are kept on separate
  // lines because Discuz substitutes the attachment markup outside discuzcode.
  static final _blocks = RegExp(
    r'\[align=center\](.*?)\[/align\]|'
    r'\[quote\](.*?)\[/quote\]|'
    r'\[list(=1)?\](.*?)\[/list\]|'
    r'(\[hr\])|\[attachimg\]([0-9]+)\[/attachimg\]',
    caseSensitive: false,
    dotAll: true,
  );
  static final _lineEndings = RegExp(r'\r\n?');
  static final _listMarker = RegExp(r'\[\*\]');
  static final _aid = RegExp(r'^[0-9]+$');

  String encode(EditorDocument document) {
    final output = StringBuffer();
    _Piece? previous;
    var trailingEmptyFlow = false;
    for (final piece in _pieces(document.blocks)) {
      if (previous != null) {
        if (previous.endsInline && piece.startsInline ||
            previous.source.isEmpty && !piece.startsInline) {
          output.write('\n');
        }
        // X5 swallows one adjacent whitespace character at each quote edge.
        if (previous.quote &&
                (piece.source.isEmpty ||
                    piece.source.trimLeft() != piece.source) ||
            piece.quote &&
                (previous.source.isEmpty ||
                    previous.source.trimRight() != previous.source)) {
          output.write('\n');
        }
        if (piece.source.isEmpty && !previous.endsInline) {
          trailingEmptyFlow = true;
        }
      }
      if (piece.source.isNotEmpty) trailingEmptyFlow = false;
      output.write(piece.source);
      previous = piece;
    }
    if (trailingEmptyFlow) output.write('\n');
    return output.toString();
  }

  Iterable<_Piece> _pieces(List<EditorBlock> blocks) sync* {
    for (var index = 0; index < blocks.length; index++) {
      switch (blocks[index]) {
        case final ParagraphBlock paragraph:
          final centered = paragraph.alignment == ParagraphAlignment.center;
          final type = paragraph.type;
          if (type.isList) {
            final list = StringBuffer(
              type == ParagraphType.orderedList ? '[list=1]' : '[list]',
            );
            list.write('[*]${_encodeInline(paragraph)}');
            while (index + 1 < blocks.length) {
              final next = blocks[index + 1];
              if (next is! ParagraphBlock ||
                  next.type != type ||
                  next.alignment != paragraph.alignment) {
                break;
              }
              list.write('[*]${_encodeInline(next)}');
              index++;
            }
            list.write('[/list]');
            yield _Piece(centered ? '$_center$list$_centerEnd' : '$list');
            continue;
          }

          final text = _encodeInline(paragraph);
          final bbcode = switch (type) {
            ParagraphType.largeHeading => '[size=5][b]$text[/b][/size]',
            ParagraphType.smallHeading => '[size=4][b]$text[/b][/size]',
            ParagraphType.quote =>
              '[quote]${text.isEmpty ? '[b][/b]' : text}[/quote]',
            _ => text,
          };
          if (centered) {
            yield _Piece('$_center$bbcode$_centerEnd');
          } else if (type == ParagraphType.quote) {
            yield _Piece(bbcode, quote: true);
          } else {
            yield _Piece.inline(bbcode);
          }

        case DividerBlock():
          yield const _Piece('[hr]');

        case final ImageBlock image:
          final ids =
              image.layout != ImageLayout.sequential &&
                  _aid.hasMatch(image.compositeAttachmentId ?? '')
              ? [image.compositeAttachmentId!]
              : image.attachmentIds.where(_aid.hasMatch).toList();
          for (var imageIndex = 0; imageIndex < ids.length; imageIndex++) {
            final tag = '[attachimg]${ids[imageIndex]}[/attachimg]';
            final caption = image.caption;
            if (imageIndex == ids.length - 1 &&
                caption != null &&
                caption.isNotEmpty) {
              yield _Piece(
                '$tag\n$_center$_captionStart$caption$_captionEnd$_centerEnd',
                startsInline: true,
              );
            } else {
              yield _Piece.inline(tag);
            }
          }
      }
    }
  }

  String _encodeInline(ParagraphBlock paragraph) {
    final text = paragraph.text;
    final output = StringBuffer();
    var offset = 0;
    final ranges = paragraph.styles;
    for (var index = 0; index < ranges.length; index++) {
      final range = ranges[index];
      output.write(text.substring(offset, range.start));
      final style = range.style;
      var end = range.end;
      while (index + 1 < ranges.length &&
          ranges[index + 1].start == end &&
          ranges[index + 1].style == style) {
        index++;
        end = ranges[index].end;
      }
      // A whole line starting [size=4][b] is reserved for a heading.
      final color = style.color;
      final tags = [
        if (style.bold) 'b',
        if (style.italic) 'i',
        if (style.underline) 'u',
        if (style.strikeThrough) 's',
        if (color != null)
          'color=#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
        if (style.highlighted) 'backcolor=$_highlight',
        if (style.size case final size?)
          size == EditorFontSize.small ? 'size=2' : 'size=4',
        if (style.font case final font?) 'font=${_fontFaces[font]!}',
      ];
      for (final tag in tags) {
        output.write('[$tag]');
      }
      output.write(text.substring(range.start, end));
      for (final tag in tags.reversed) {
        output.write('[/${tag.split('=').first}]');
      }
      offset = end;
    }
    output.write(text.substring(offset));
    return output.toString();
  }

  EditorDocument decode(String bbcode) {
    final source = bbcode.replaceAll(_lineEndings, '\n');
    final blocks = _decodeBlocks(source);
    return EditorDocument(blocks.isEmpty ? const [ParagraphBlock()] : blocks);
  }

  List<EditorBlock> _decodeBlocks(
    String source, {
    ParagraphAlignment alignment = ParagraphAlignment.left,
  }) {
    final matches = _blocks.allMatches(source).toList();
    if (matches.isEmpty) {
      return [
        for (final line in source.split('\n'))
          _decodeParagraph(line, alignment: alignment),
      ];
    }

    final blocks = <EditorBlock>[];
    var offset = 0;
    _Piece? previous;
    for (var index = 0; index < matches.length; index++) {
      final match = matches[index];
      final centered = match[1];
      final quote = match[2];
      final list = match[4];
      final aid = match[6];
      var end = match.end;

      final decoded = <EditorBlock>[];
      final _Piece current;
      if (centered != null) {
        decoded.addAll(
          _decodeBlocks(centered, alignment: ParagraphAlignment.center),
        );
        current = const _Piece('');
      } else if (quote != null) {
        decoded.add(
          _decodeParagraph(
            quote,
            type: ParagraphType.quote,
            alignment: alignment,
          ),
        );
        current = const _Piece('', quote: true);
      } else if (list != null) {
        final items = list.split(_listMarker);
        // The sample uses LF around item markers; emitting compact markers
        // keeps Discuz from inserting a <br> before or inside each item.
        if (items.length < 2 || items.first.trim().isNotEmpty) continue;
        final type = match[3] == null
            ? ParagraphType.unorderedList
            : ParagraphType.orderedList;
        for (final item in items.skip(1)) {
          decoded.add(
            _decodeParagraph(
              item.endsWith('\n') ? item.substring(0, item.length - 1) : item,
              type: type,
              alignment: alignment,
            ),
          );
        }
        current = const _Piece('');
      } else if (aid != null) {
        String? caption;
        if (index + 1 < matches.length) {
          final next = matches[index + 1];
          final gap = source.substring(end, next.start);
          final body = next[1];
          if ((gap.isEmpty || gap == '\n') &&
              body != null &&
              body.startsWith(_captionStart) &&
              body.endsWith(_captionEnd)) {
            caption = body.substring(
              _captionStart.length,
              body.length - _captionEnd.length,
            );
            index++;
            end = next.end;
          }
        }
        decoded.add(ImageBlock(attachmentIds: [aid], caption: caption));
        current = _Piece('', startsInline: true, endsInline: caption == null);
      } else {
        decoded.add(const DividerBlock());
        current = const _Piece('');
      }
      _decodeFlow(
        source.substring(offset, match.start),
        previous,
        current,
        alignment,
        blocks,
      );
      blocks.addAll(decoded);
      previous = current;
      offset = end;
    }
    _decodeFlow(source.substring(offset), previous, null, alignment, blocks);
    return blocks;
  }

  void _decodeFlow(
    String source,
    _Piece? before,
    _Piece? after,
    ParagraphAlignment alignment,
    List<EditorBlock> blocks,
  ) {
    if (before?.quote == true && source.startsWith('\n')) {
      source = source.substring(1);
    }
    if (after?.quote == true && source.endsWith('\n')) {
      source = source.substring(0, source.length - 1);
    }
    if (source.isEmpty) return;
    final lines = source.split('\n');
    // Attachments occupy a line and block tags close the preceding inline line.
    final beforeInline = before?.endsInline ?? false;
    final closesLine =
        after != null &&
        (after.startsInline ||
            beforeInline ||
            lines.any((line) => line.isNotEmpty));
    final startsWithBreak = beforeInline && lines.first.isEmpty;
    final endsWithBreak = closesLine && lines.last.isEmpty;
    if (startsWithBreak) lines.removeAt(0);
    if (endsWithBreak) lines.removeLast();
    if (!startsWithBreak &&
        !endsWithBreak &&
        lines.every((line) => line.isEmpty)) {
      lines.removeLast();
    }
    blocks.addAll([
      for (final line in lines) _decodeParagraph(line, alignment: alignment),
    ]);
  }

  static final _inline = RegExp(
    r'\[(/?)(b|i|u|s|color|backcolor|size|font)(?:=([^\[\]\r\n]+))?\]',
    caseSensitive: false,
  );
  static final _hex = RegExp(r'^#[0-9a-f]{6}$', caseSensitive: false);

  ParagraphBlock _decodeParagraph(
    String source, {
    ParagraphAlignment alignment = ParagraphAlignment.left,
    ParagraphType type = ParagraphType.body,
  }) {
    final tokens = <_InlineTag>[];
    final open = <_InlineTag>[];
    for (final match in _inline.allMatches(source)) {
      final token = _InlineTag(match);
      if (token.closing) {
        if (token.value == null &&
            open.isNotEmpty &&
            open.last.key == token.key) {
          final start = open.removeLast();
          start.partner = token;
          token.partner = start;
          tokens.add(token);
        }
      } else if (_validTag(token)) {
        tokens.add(token);
        open.add(token);
      }
    }

    var start = 0;
    var end = source.length;
    if (type == ParagraphType.body && tokens.length >= 4) {
      final size = tokens[0];
      final bold = tokens[1];
      if (size.match.start == 0 &&
          size.key == 'size' &&
          size.value != '2' &&
          size.partner?.match.end == end &&
          bold.match.start == size.match.end &&
          bold.key == 'b' &&
          bold.partner?.match.end == size.partner?.match.start) {
        type = size.value == '5'
            ? ParagraphType.largeHeading
            : ParagraphType.smallHeading;
        start = bold.match.end;
        end = bold.partner!.match.start;
      }
    }

    final output = StringBuffer();
    final ranges = <InlineStyleRange>[];
    const plain = EditorInlineStyle();
    var style = plain;
    final previousStyles = <EditorInlineStyle>[];
    var offset = start;
    void append(int end) {
      if (end <= offset) return;
      final left = output.length;
      output.write(source.substring(offset, end));
      if (style == plain || output.length == left) return;
      if (ranges.isNotEmpty &&
          ranges.last.end == left &&
          ranges.last.style == style) {
        final last = ranges.removeLast();
        ranges.add(InlineStyleRange(last.start, output.length, style));
      } else {
        ranges.add(InlineStyleRange(left, output.length, style));
      }
    }

    for (final tag in tokens) {
      final match = tag.match;
      if (tag.partner == null ||
          match.start < start ||
          match.end > end ||
          tag.argument == '5' && tag.key == 'size') {
        continue;
      }
      append(match.start);
      offset = match.end;
      if (tag.closing) {
        style = previousStyles.removeLast();
      } else {
        previousStyles.add(style);
        style = _extendStyle(style, tag);
      }
    }
    append(end);
    return ParagraphBlock(
      text: output.toString(),
      type: type,
      alignment: alignment,
      styles: ranges,
    );
  }

  bool _validTag(_InlineTag tag) => switch (tag.key) {
    'color' => _hex.hasMatch(tag.value ?? ''),
    'backcolor' => tag.value?.toUpperCase() == _highlight,
    'size' => tag.value == '2' || tag.value == '4' || tag.value == '5',
    'font' => _parseFont(tag.value) != null,
    _ => tag.value == null,
  };

  EditorInlineStyle _extendStyle(EditorInlineStyle style, _InlineTag tag) =>
      EditorInlineStyle(
        bold: style.bold || tag.key == 'b',
        italic: style.italic || tag.key == 'i',
        underline: style.underline || tag.key == 'u',
        strikeThrough: style.strikeThrough || tag.key == 's',
        color: tag.key == 'color'
            ? 0xFF000000 | int.parse(tag.value!.substring(1), radix: 16)
            : style.color,
        highlighted: style.highlighted || tag.key == 'backcolor',
        size: tag.key == 'size'
            ? (tag.value == '2' ? EditorFontSize.small : EditorFontSize.large)
            : style.size,
        font: tag.key == 'font' ? _parseFont(tag.value) : style.font,
      );
}

class _Piece {
  const _Piece(
    this.source, {
    this.startsInline = false,
    this.endsInline = false,
    this.quote = false,
  });

  const _Piece.inline(this.source)
    : startsInline = true,
      endsInline = true,
      quote = false;

  final String source;
  final bool startsInline;
  final bool endsInline;
  final bool quote;
}

class _InlineTag {
  _InlineTag(this.match)
    : key = match[2]!.toLowerCase(),
      value = match[3],
      closing = match[1]!.isNotEmpty;

  final RegExpMatch match;
  final String key;
  final String? value;
  final bool closing;
  _InlineTag? partner;

  String? get argument => closing ? partner?.value : value;
}
