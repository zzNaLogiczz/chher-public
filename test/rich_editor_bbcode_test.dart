import 'dart:io';

import 'package:chh_app/editor/editor_bbcode.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:flutter_test/flutter_test.dart';

const _codec = EditorBbcode();

List<Object> _snapshot(EditorDocument document) => [
  for (final block in document.blocks)
    switch (block) {
      ParagraphBlock(
        :final text,
        :final type,
        :final alignment,
        :final styles,
      ) =>
        [
          text,
          type,
          alignment,
          [for (final style in styles) (style.start, style.end, style.style)],
        ],
      ImageBlock(:final attachmentIds, :final caption) => [
        attachmentIds,
        caption,
      ],
      DividerBlock() => DividerBlock,
    },
];

void _expectRoundTrip(EditorDocument document) {
  final bbcode = _codec.encode(document);
  final decoded = _codec.decode(bbcode);
  expect(_snapshot(decoded), _snapshot(document), reason: bbcode);
  expect(_codec.encode(decoded), bbcode);
}

void main() {
  test('Kai is encoded for Discuz and restored from the draft', () {
    const document = EditorDocument([
      ParagraphBlock(
        text: '楷体',
        styles: [
          InlineStyleRange(0, 2, EditorInlineStyle(font: EditorFont.kai)),
        ],
      ),
    ]);
    const markup = '[font=楷体,KaiTi,STKaiti,Kaiti SC]楷体[/font]';
    final draft = EditorDraftBody(document);
    expect(_codec.encode(document), markup);
    expect(draft.bbcode, markup);
    expect(_snapshot(draft.restore()), _snapshot(document));
  });

  test('restores the X5 sample as editable blocks and style ranges', () {
    // Checked-in copy of build/qa/rich-editor/fixtures/bbcode_sample.txt.
    final source = File(
      'test/fixtures/rich_editor_bbcode.txt',
    ).readAsStringSync().trimRight();
    final document = _codec.decode(source);
    final paragraphs = document.blocks
        .whereType<ParagraphBlock>()
        .where((paragraph) => paragraph.text.isNotEmpty)
        .toList();
    expect(paragraphs.map((paragraph) => paragraph.type), [
      ParagraphType.largeHeading,
      ParagraphType.smallHeading,
      ParagraphType.body,
      ParagraphType.body,
      ParagraphType.body,
      ParagraphType.body,
      ParagraphType.body,
      ParagraphType.unorderedList,
      ParagraphType.unorderedList,
      ParagraphType.orderedList,
      ParagraphType.orderedList,
      ParagraphType.quote,
      ParagraphType.body,
      ParagraphType.body,
    ]);
    expect(paragraphs[6].alignment, ParagraphAlignment.center);
    expect(paragraphs[12].alignment, ParagraphAlignment.center);
    expect(paragraphs[12].styles.single.style.color, 0xFF8B8D98);
    expect(paragraphs[4].styles.map((range) => range.style), [
      const EditorInlineStyle(italic: true),
      const EditorInlineStyle(underline: true),
      const EditorInlineStyle(strikeThrough: true),
      const EditorInlineStyle(size: EditorFontSize.small),
      const EditorInlineStyle(size: EditorFontSize.large),
      const EditorInlineStyle(font: EditorFont.serif),
      const EditorInlineStyle(font: EditorFont.monospace),
    ]);
    expect(paragraphs[13].styles.map((range) => range.style), [
      const EditorInlineStyle(bold: true, color: 0xFFCE2C31),
      const EditorInlineStyle(bold: true, highlighted: true),
    ]);
    expect(document.blocks.whereType<DividerBlock>(), hasLength(1));
    expect(_codec.encode(document), contains('[list][*]无序一[*]无序二[/list]'));
    expect(_codec.encode(document), contains('[list=1][*]有序一[*]有序二[/list]'));
    _expectRoundTrip(document);
  });

  test('round trips every combination of inline styles', () {
    const colors = [
      null,
      0xFFCE2C31,
      0xFFCC4E00,
      0xFF218358,
      0xFF0D74CE,
      0xFF8145B5,
      0xFF60646C,
    ];
    final styles = [
      for (var flags = 0; flags < 32; flags++)
        for (final color in colors)
          for (final size in [null, ...EditorFontSize.values])
            for (final font in [null, ...EditorFont.values])
              EditorInlineStyle(
                bold: flags & 1 != 0,
                italic: flags & 2 != 0,
                underline: flags & 4 != 0,
                strikeThrough: flags & 8 != 0,
                highlighted: flags & 16 != 0,
                color: color,
                size: size,
                font: font,
              ),
    ];
    // Every style covers a whole body line, including large bold text.
    _expectRoundTrip(
      EditorDocument([
        for (final style in styles)
          ParagraphBlock(
            text: '显卡🖥',
            styles: style == const EditorInlineStyle()
                ? const []
                : [InlineStyleRange(0, 4, style)],
          ),
      ]),
    );
  });

  test(
    'round trips paragraph type, alignment and inline spans independently',
    () {
      _expectRoundTrip(
        EditorDocument([
          for (final type in ParagraphType.values)
            for (final alignment in ParagraphAlignment.values) ...[
              ParagraphBlock(
                text: '甲乙二',
                type: type,
                alignment: alignment,
                styles: const [
                  InlineStyleRange(0, 1, EditorInlineStyle(bold: true)),
                  InlineStyleRange(
                    1,
                    2,
                    EditorInlineStyle(
                      italic: true,
                      size: EditorFontSize.small,
                      color: 0xFF0D74CE,
                    ),
                  ),
                ],
              ),
              if (type.isList)
                ParagraphBlock(text: '续项', type: type, alignment: alignment),
            ],
        ]),
      );
    },
  );

  test('matches Discuz block boundaries without emitting surplus breaks', () {
    const document = EditorDocument([
      ParagraphBlock(text: '甲'),
      ParagraphBlock(text: '乙', type: ParagraphType.largeHeading),
      ParagraphBlock(text: '丙', alignment: ParagraphAlignment.center),
      ParagraphBlock(text: '丁', type: ParagraphType.unorderedList),
      ParagraphBlock(text: '戊', type: ParagraphType.unorderedList),
      ParagraphBlock(text: '己', type: ParagraphType.quote),
      DividerBlock(),
      ParagraphBlock(text: '庚'),
      ParagraphBlock(text: '辛', type: ParagraphType.smallHeading),
      ParagraphBlock(text: '壬'),
    ]);
    expect(
      _codec.encode(document),
      '甲\n[size=5][b]乙[/b][/size][align=center]丙[/align]'
      '[list][*]丁[*]戊[/list][quote]己[/quote][hr]'
      '庚\n[size=4][b]辛[/b][/size]\n壬',
    );
    _expectRoundTrip(document);
  });

  test('round trips blank paragraphs at every kind of block boundary', () {
    const blocks = [
      ParagraphBlock(text: '正文'),
      ParagraphBlock(text: '标题', type: ParagraphType.smallHeading),
      ParagraphBlock(text: '居中', alignment: ParagraphAlignment.center),
      ParagraphBlock(text: '引用', type: ParagraphType.quote),
      ParagraphBlock(text: '列表', type: ParagraphType.orderedList),
      DividerBlock(),
      ImageBlock(attachmentIds: ['123']),
      ImageBlock(attachmentIds: ['456'], caption: '图片说明'),
    ];
    for (final before in [null, ...blocks]) {
      for (final after in [null, ...blocks]) {
        for (final blanks in [1, 2]) {
          _expectRoundTrip(
            EditorDocument([
              ?before,
              for (var i = 0; i < blanks; i++) const ParagraphBlock(),
              ?after,
            ]),
          );
        }
      }
    }
    _expectRoundTrip(
      const EditorDocument([
        ParagraphBlock(text: '有尾空格 '),
        ParagraphBlock(type: ParagraphType.quote),
        ParagraphBlock(text: ' 有首空格'),
      ]),
    );
  });

  test(
    'images stay at their positions and captions use the specified tags',
    () {
      const document = EditorDocument([
        ParagraphBlock(text: '上文'),
        ImageBlock(attachmentIds: ['101'], caption: '说明'),
        ImageBlock(attachmentIds: ['102']),
        ParagraphBlock(text: '下文'),
      ]);
      expect(
        _codec.encode(document),
        '上文\n[attachimg]101[/attachimg]\n'
        '[align=center][size=2][color=#8B8D98]说明[/color][/size][/align]'
        '[attachimg]102[/attachimg]\n下文',
      );
      _expectRoundTrip(document);
      const byLayout = EditorDocument([
        ImageBlock(attachmentIds: ['101', '102']),
        ImageBlock(
          attachmentIds: ['103', '104'],
          layout: ImageLayout.sideBySide,
          compositeAttachmentId: '105',
          caption: '拼图',
        ),
      ]);
      final bbcode = _codec.encode(byLayout);
      expect(
        bbcode,
        '[attachimg]101[/attachimg]\n[attachimg]102[/attachimg]\n'
        '[attachimg]105[/attachimg]\n'
        '[align=center][size=2][color=#8B8D98]拼图[/color][/size][/align]',
      );
      expect(_codec.encode(_codec.decode(bbcode)), bbcode);
    },
  );

  test('canonicalizes adjacent ranges with the same style', () {
    const bold = EditorInlineStyle(bold: true);
    const document = EditorDocument([
      ParagraphBlock(
        text: '甲乙',
        styles: [InlineStyleRange(0, 1, bold), InlineStyleRange(1, 2, bold)],
      ),
    ]);
    final bbcode = _codec.encode(document);
    expect(bbcode, '[b]甲乙[/b]');
    expect(_codec.encode(_codec.decode(bbcode)), bbcode);
  });

  test('flattens nested styles and keeps unknown markup and smiley codes', () {
    final document = _codec.decode('[b]甲[i]乙[/i]丙[/b] [未知] [b]未闭合 {:1_1:}');
    final paragraph = document.blocks.single as ParagraphBlock;
    expect(paragraph.text, '甲乙丙 [未知] [b]未闭合 {:1_1:}');
    expect(
      paragraph.styles.map((range) => (range.start, range.end, range.style)),
      [
        (0, 1, const EditorInlineStyle(bold: true)),
        (1, 2, const EditorInlineStyle(bold: true, italic: true)),
        (2, 3, const EditorInlineStyle(bold: true)),
      ],
    );
    _expectRoundTrip(document);
  });
}
