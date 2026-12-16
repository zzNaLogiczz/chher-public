import 'dart:io';

import 'package:chh_app/core/link_target.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/models/quote_presentation.dart';
import 'package:chh_app/parser/content_walker.dart';
import 'package:chh_app/parser/portal_parser.dart';
import 'package:chh_app/parser/thread_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

List<ContentBlock> _parseBody(String body) =>
    parseContentBlocks(html.parseFragment('<div>$body</div>').children.single);

InlineStyle _style(TextBlock block, String text) => block.nodes
    .whereType<InlineText>()
    .singleWhere((node) => node.text.trim() == text)
    .style!;

void main() {
  for (final template in ['pc']) {
    test('X5 $template 帖子逐项保留富文本与块顺序', () {
      final thread = parseThread(
        File('test/fixtures/rich_editor_x5_$template.html').readAsStringSync(),
        tid: 900001,
      );
      final post = thread.posts.single;
      expect(thread.title, 'X5 富文本装机记录');
      expect(post.pid, 90000101);
      expect(post.author, '示例作者');
      expect(post.authorUid, '1001');
      expect(post.floor, 1);
      expect(post.floorIsKnown, isTrue);
      expect(post.timeRaw, '2026-11-30 12:34');

      final blocks = post.content;
      expect(
        blocks.map(
          (block) => switch (block) {
            TextBlock(:final text) => text,
            _ => block.runtimeType,
          },
        ),
        [
          '大标题：装机记录',
          '小标题：硬件清单',
          '这次装机用的是华硕 ROG MAXIMUS Z890 HERO，供电做工非常扎实，散热片也很厚。',
          '显卡是 RTX 5090，满载温度只有 68 度，风扇声音比上一代小了不少。',
          '斜体 下划线 删除线 小字 大字 宋体字 等宽 9800X3D',
          '橙绿蓝紫灰',
          '居中的一段',
          '无序一',
          '无序二',
          '有序一',
          '有序二',
          QuoteBlock,
          DividerBlock,
          '图片说明文字',
          '加粗红色 嵌套 高亮加粗',
        ],
      );
      final large = blocks[0] as TextBlock;
      final small = blocks[1] as TextBlock;
      expect(large.heading, ContentHeading.large);
      expect(small.heading, ContentHeading.small);
      expect(_style(large, large.text).fontScale, 1.3);
      expect(_style(small, small.text).fontScale, 1.12);
      expect(_style(large, large.text).fontWeight, 700);
      expect(_style(small, small.text).fontWeight, 700);

      final bold = blocks[2] as TextBlock;
      expect(bold.heading, isNull);
      expect(_style(bold, 'ROG MAXIMUS Z890 HERO').fontWeight, 700);
      expect(_style(bold, '非常扎实').fontWeight, 700);
      final highlight = blocks[3] as TextBlock;
      expect(_style(highlight, 'RTX 5090').color, 0xFFCE2C31);
      expect(_style(highlight, '68 度').backgroundColor, 0xFFFFE770);

      final styles = blocks[4] as TextBlock;
      expect(styles.heading, isNull);
      expect(_style(styles, '斜体').italic, isTrue);
      expect(_style(styles, '下划线').underline, isTrue);
      expect(_style(styles, '删除线').strikeThrough, isTrue);
      expect(_style(styles, '小字').fontScale, .85);
      expect(_style(styles, '大字').fontScale, 1.12);
      expect(_style(styles, '宋体字').font, ContentFont.serif);
      expect(_style(styles, '等宽 9800X3D').font, ContentFont.monospace);

      final colors = blocks[5] as TextBlock;
      for (final (label, argb) in [
        ('橙', 0xFFCC4E00),
        ('绿', 0xFF218358),
        ('蓝', 0xFF0D74CE),
        ('紫', 0xFF8145B5),
        ('灰', 0xFF60646C),
      ]) {
        expect(_style(colors, label).color, argb, reason: label);
      }
      expect((blocks[6] as TextBlock).alignment, ContentAlignment.center);
      final items = blocks.sublist(7, 11).cast<TextBlock>();
      expect(items.map((item) => item.listMarker), ['•', '•', '1.', '2.']);
      expect(items.map((item) => item.listDepth), [1, 1, 1, 1]);
      final quote = blocks[11] as QuoteBlock;
      expect((quote.children.single as TextBlock).text, '引用的一段');
      expect(quote.isNotice, isFalse);

      final caption = blocks[13] as TextBlock;
      expect(caption.alignment, ContentAlignment.center);
      expect(_style(caption, caption.text).fontScale, .85);
      expect(_style(caption, caption.text).color, 0xFF8B8D98);
      final nested = blocks[14] as TextBlock;
      expect(_style(nested, '加粗红色').fontWeight, 700);
      expect(_style(nested, '加粗红色').color, 0xFFCE2C31);
      expect(_style(nested, '高亮加粗').fontWeight, 700);
      expect(_style(nested, '高亮加粗').backgroundColor, 0xFFFFE770);
      expect(
        nested.nodes
            .whereType<InlineText>()
            .singleWhere((node) => node.text.trim() == '嵌套')
            .style,
        isNull,
      );
    });
  }

  test('span 内联样式覆盖或合并，退出嵌套后恢复原样式', () {
    final block =
        _parseBody(
              '<span style="color:#123456;background-color:#FFE770;font-weight:700;'
              'font-style:italic;text-decoration:underline;font-size:120%">前'
              '<span style="color:#654321;text-decoration:line-through">内</span>后'
              '</span>外',
            ).single
            as TextBlock;
    expect(block.text, '前内后外');
    final middle = _style(block, '内');
    expect(middle.color, 0xFF654321);
    expect(middle.strikeThrough, isTrue);
    for (final label in ['前', '内', '后']) {
      final style = _style(block, label);
      expect(style.backgroundColor, 0xFFFFE770);
      expect(style.fontWeight, 700);
      expect(style.italic, isTrue);
      expect(style.underline, isTrue);
      expect(style.fontScale, 1.12);
    }
    for (final label in ['前', '后']) {
      expect(_style(block, label).color, 0xFF123456);
      expect(_style(block, label).strikeThrough, isFalse);
    }
    expect((block.nodes.last as InlineText).style, isNull);
  });

  test('标签别名可嵌套合并样式', () {
    final block =
        _parseBody('<b><em><u><s>内</s></u></em></b><del>旧</del>').single
            as TextBlock;
    final nested = _style(block, '内');
    expect(nested.fontWeight, 700);
    expect(nested.italic, isTrue);
    expect(nested.underline, isTrue);
    expect(nested.strikeThrough, isTrue);
    expect(_style(block, '旧').strikeThrough, isTrue);
  });

  test('局部字号最多一档，标题保留归一后的字号', () {
    const scales = [.85, .85, 1, 1.12, 1.12, 1.12, 1.12];
    final blocks = _parseBody(
      [
        for (var size = 1; size <= 7; size++)
          '<font size="$size">字号 $size</font>',
        '<font size="5"><strong>大字</strong></font>混排',
        '<font size="4"><strong>分段</strong><b>标题</b></font>',
        '<font size="6"><strong>整行标题</strong></font>',
      ].join('<br>'),
    ).cast<TextBlock>();
    for (var i = 0; i < scales.length; i++) {
      expect(_style(blocks[i], '字号 ${i + 1}').fontScale, scales[i]);
      expect(blocks[i].heading, isNull);
    }
    expect(blocks[7].heading, isNull);
    expect(_style(blocks[7], '大字').fontScale, 1.12);
    expect(blocks[8].heading, ContentHeading.small);
    expect(blocks[9].heading, ContentHeading.large);
    expect(_style(blocks[9], '整行标题').fontScale, 1.5);
  });

  test('主字号按可见非空白字符计，80% 时包含原本未设字号的文字', () {
    final dominant = _parseBody(
      '<font size="2">甲 乙</font><br><font size="2">丙 丁</font><br>戊'
      '<span hidden>隐藏文字不计入正文比例</span>',
    ).cast<TextBlock>();
    expect(_style(dominant[0], '甲 乙').fontScale, 1);
    expect(_style(dominant[1], '丙 丁').fontScale, 1);
    expect(_style(dominant[2], '戊').fontScale, 1.12);

    final belowThreshold = _parseBody('<font size="2">甲乙丙</font>丁');
    expect(_style(belowThreshold.single as TextBlock, '甲乙丙').fontScale, .85);
  });

  test('引用与楼层各用自己的基准，署名不计入引文正文比例', () {
    final body = _parseBody(
      '<font size="4"><b>楼层正文</b></font>'
      '<blockquote><b>引文作者 发表于 2026-10-01 11:20</b><br>'
      '<font size="6"><b>引用文字</b></font>余</blockquote>',
    );
    final own = body.first as TextBlock;
    expect(_style(own, '楼层正文').fontScale, 1);
    expect(own.heading, isNull);
    final quote = quoteForDisplay(body.last as QuoteBlock);
    expect(quote.source, '引文作者');
    final excerpt = quote.children.single as TextBlock;
    expect(_style(excerpt, '引用文字').fontScale, 1);
    expect(_style(excerpt, '余').fontScale, .85);
    expect(excerpt.heading, isNull);
  });

  test('媒体、站内链接和补充说明不影响主字号', () {
    final notes = <PostNote>[];
    final root = html
        .parseFragment('''
          <div>
            <font size="4"><b>整楼正文</b></font>
            <img src="static/image/smiley/default/smile.gif" smilieid="1"><br>
            <img src="https://example.invalid/picture.jpg" alt="图片替代文字">
            <a href="thread-100-1-1.html">这里是一张独占一段的站内链接卡</a><br>
            <p>补充内容（2026-10-01 11:20）：补充说明单独呈现，不计入普通正文。</p>
          </div>
          ''')
        .children
        .single;
    final blocks = parseContentBlocks(root, notes: notes);
    expect(notes.single.kind, PostNoteKind.supplement);
    // 楼层有正文，单独一段的站内链接也留成可点文字
    expect(blocks.whereType<SiteLinkBlock>(), isEmpty);
    expect(blocks.whereType<ImageBlock>(), hasLength(1));
    final texts = blocks.whereType<TextBlock>().toList();
    expect(
      texts.last.nodes.whereType<InlineLink>().single.target.key,
      'thread:100',
    );
    final body = texts.first;
    expect(body.nodes.whereType<InlineSmiley>(), hasLength(1));
    expect(_style(body, '整楼正文').fontScale, 1);
    expect(body.heading, isNull);
  });

  test('只有图片和编辑器说明的楼层仍显示小字说明', () {
    final blocks = _parseBody(
      '<img src="https://example.invalid/picture.jpg">'
      '<div align="center"><font size="2"><font color="#8B8D98">'
      '图片说明</font></font></div>',
    );
    expect(blocks.first, isA<ImageBlock>());
    final caption = blocks.last as TextBlock;
    expect(_style(caption, '图片说明').fontScale, .85);
    expect(caption.alignment, ContentAlignment.center);
  });

  test('门户文章继续使用原有纯文本正文规则', () {
    final article = parseArticle(
      '<div id="article_content"><font size="6"><b>文章正文</b></font>'
      '<blockquote><span style="font-size:12px">文章引用</span></blockquote>'
      '</div>',
      aid: 1,
    );
    final body = article.content.first as TextBlock;
    expect(body.text, '文章正文');
    expect(body.hasInline, isFalse);
    expect(body.heading, isNull);
    final quoteText = (article.content.last as QuoteBlock).children.single;
    expect((quoteText as TextBlock).hasInline, isFalse);
  });

  test('font face 识别衬线、等宽和楷体家族', () {
    for (final (face, font) in [
      ('宋体', ContentFont.serif),
      ('SimSun', ContentFont.serif),
      ('Songti SC', ContentFont.serif),
      ('serif', ContentFont.serif),
      ('明朝', ContentFont.serif),
      ('monospace', ContentFont.monospace),
      ('Courier New', ContentFont.monospace),
      ('Consolas', ContentFont.monospace),
      ('Menlo', ContentFont.monospace),
      ('楷体', ContentFont.kai),
      ('楷體', ContentFont.kai),
      ('KaiTi', ContentFont.kai),
      ('STKaiti', ContentFont.kai),
      ('Kaiti SC', ContentFont.kai),
      ('楷体,KaiTi,STKaiti,Kaiti SC', ContentFont.kai),
      ('serif, KaiTi', ContentFont.kai),
      ('仿宋', ContentFont.fangsong),
      ('仿宋_GB2312', ContentFont.fangsong),
      ('仿宋体', ContentFont.fangsong),
      ('FangSong', ContentFont.fangsong),
      ('STFangsong', ContentFont.fangsong),
    ]) {
      // 只给一部分字设字体，避免整楼同一字体被当成编辑器习惯。
      final block = _parseBody(
        '这一段是没有设置字体的正文<font face="$face">文字</font>',
      ).single;
      expect(_style(block as TextBlock, '文字').font, font, reason: face);
    }
    final unknown =
        _parseBody('<font face="Arial,sans-serif">默认</font>').single
            as TextBlock;
    expect(unknown.nodes, isEmpty);
  });

  test('整楼同一字体交给阅读字体；局部字体和等宽字体保留', () {
    List<InlineStyle?> styles(List<ContentBlock> blocks) => [
      for (final block in blocks.whereType<TextBlock>())
        for (final node in block.nodes.whereType<InlineText>()) node.style,
    ];
    final habit = _parseBody(
      '<font face="宋体">出一块 4070 Ti，箱说全，个人自用无矿</font><br>'
      '<font face="宋体" color="#ff0000">价格 4300 包邮</font>',
    );
    expect(styles(habit), isNotEmpty);
    expect(styles(habit).map((style) => style?.font), everyElement(isNull));
    expect(styles(habit).last?.color, 0xffff0000);

    final poem = _parseBody(
      '周末翻出外公的旧书，扉页上写着一行字：<br>'
      '<font face="楷体">采菊东篱下</font><br>'
      '字迹有点褪色了，纸也已经发黄。',
    );
    final line = poem.whereType<TextBlock>().firstWhere(
      (block) => block.text.contains('采菊'),
    );
    expect(_style(line, '采菊东篱下').font, ContentFont.kai);

    final table = _parseBody(
      '<font face="Courier New">型号   频率<br>4070Ti 2790</font>',
    );
    expect(
      styles(table).map((style) => style?.font),
      everyElement(ContentFont.monospace),
    );
  });

  test('段落对齐与标准有序列表保留，块后多余换行被折叠', () {
    final blocks = _parseBody(
      '<p align="right">右</p><br><br>'
      '<p align="right" style="text-align:center">中</p><br>'
      '<div style="text-align:justify">两端</div><br>'
      '<ol><br><li>第一<br><li>第二<br></ol><br>'
      '<hr><br><br>后',
    );
    expect(blocks, hasLength(7));
    expect((blocks[0] as TextBlock).alignment, ContentAlignment.right);
    expect((blocks[1] as TextBlock).alignment, ContentAlignment.center);
    expect((blocks[2] as TextBlock).alignment, ContentAlignment.justify);
    expect((blocks[3] as TextBlock).listMarker, '1.');
    expect((blocks[4] as TextBlock).listMarker, '2.');
    expect(blocks[5], isA<DividerBlock>());
    expect((blocks[6] as TextBlock).text, '后');
  });

  test('格式化段落保留链接、表情、原位图片和引用，跳过隐藏节点', () {
    final blocks = _parseBody(
      '<b>前<img smilieid="1" src="static/image/smiley/diy/synthetic.gif">'
      '<a href="https://example.invalid/">网页</a>'
      '<span hidden>隐藏</span></b><br>'
      '<a href="thread-100-1-1.html">主题</a><br>'
      '<img src="https://example.invalid/placeholder.jpg" '
      'zoomfile="https://example.invalid/actual.jpg">'
      '<div class="quote"><blockquote>引用 '
      '<a href="thread-200-1-1.html">原帖</a></blockquote></div>后',
    );
    expect(blocks, hasLength(5));
    final text = blocks[0] as TextBlock;
    expect(text.text, '前网页');
    expect(text.nodes.whereType<InlineSmiley>(), hasLength(1));
    final link = text.nodes.whereType<InlineLink>().single;
    expect(link.text, '网页');
    expect(link.style?.fontWeight, 700);
    expect(link.target, isA<ExternalLink>());
    final siteLink = (blocks[1] as TextBlock).nodes
        .whereType<InlineLink>()
        .single;
    expect(siteLink.text, '主题');
    expect(siteLink.target.key, 'thread:100');
    expect((blocks[2] as ImageBlock).url, 'https://example.invalid/actual.jpg');
    final quote = blocks[3] as QuoteBlock;
    final excerpt = quote.children.single as TextBlock;
    expect(excerpt.text, '引用 原帖');
    expect(excerpt.nodes.whereType<InlineLink>(), isEmpty);
    expect((blocks[4] as TextBlock).text, '后');
  });
}
