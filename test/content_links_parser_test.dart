import 'dart:io';

import 'package:chh_app/core/link_target.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/parser/content_walker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

final _fixture = html_parser.parse(
  File('test_data/content_links_synthetic.html').readAsStringSync(),
);

List<ContentBlock> _post(String pid) =>
    parseContentBlocks(_fixture.getElementById('postmessage_$pid')!);

List<ContentBlock> _html(String body) => parseContentBlocks(
  html_parser.parseFragment('<div>$body</div>').children.single,
);

String _plain(List<ContentBlock> blocks) =>
    blocks.whereType<TextBlock>().map((b) => b.text).join('|');

void main() {
  group('合成结构样本', () {
    test('B 站内嵌脚本变成视频块，补上 BV 前缀', () {
      final blocks = _post('1001');
      final videos = blocks.whereType<BilibiliBlock>().toList();
      expect(videos.map((v) => v.video.bvid), ['BV1test00001', 'BV1test00002']);
      // 视频单独成段，前后文字保持原样
      expect(blocks.first, isA<TextBlock>());
      expect((blocks.first as TextBlock).text, startsWith('示例视频一'));
      expect(blocks[1], isA<BilibiliBlock>());
      expect((blocks[2] as TextBlock).text, '示例视频二：中间说明。');
      expect(blocks[3], isA<BilibiliBlock>());
    });

    test('aid 形式的内嵌', () {
      final video = _post('1002').whereType<BilibiliBlock>().single.video;
      expect(video.aid, 1001);
    });

    test('句中的站内链接：网址留在句子里可点，不出卡片', () {
      final blocks = _post('1003');
      final text = blocks.single as TextBlock;
      expect(text.text, startsWith('这里是一条示例讨论链接，'));
      final link = text.nodes.whereType<InlineLink>().single;
      expect((link.target as ThreadLink).tid, 2001);
      expect(text.text, contains(link.text));
    });

    test('有文字的楼层里，单独成段的站内链接也留成可点文字', () {
      final blocks = _post('1006');
      expect(blocks.whereType<SiteLinkBlock>(), isEmpty);
      final links = blocks
          .whereType<TextBlock>()
          .expand((block) => block.nodes.whereType<InlineLink>())
          .toList();
      expect(links.map((link) => (link.target as ThreadLink).tid), [
        2002,
        2003,
        2004,
      ]);
      expect(links.first.text, '示例装机记录');
      expect(_plain(blocks), contains('合成帖子索引'));
    });

    test('站外链接与短链留在文字里，可点击', () {
      final link = (_post('1004').first as TextBlock).nodes
          .whereType<InlineLink>()
          .single;
      expect(link.text, 'https://b23.tv/synthetic');
      expect(link.target, isA<ExternalLink>());

      final ext = (_post('1005').first as TextBlock).nodes
          .whereType<InlineLink>()
          .single;
      expect(ext.target.uri.host, 'example.com');
    });
  });

  group('合成片段', () {
    test('句中带标题文字的站内链接：文字留在句子里且可点', () {
      final blocks = _html('我在<a href="thread-100-1-1.html">上一帖</a>里说过温度。');
      final text = blocks.single as TextBlock;
      expect(text.text, '我在上一帖里说过温度。');
      final link = text.nodes.whereType<InlineLink>().single;
      expect(link.text, '上一帖');
      expect(link.target.key, 'thread:100');
    });

    test('文字和链接分行时，链接也留在文字里可点', () {
      final blocks = _html(
        '散热测试的完整记录见：<br><a href="thread-100-1-1.html">上一帖</a>',
      );
      expect(blocks, hasLength(2));
      expect((blocks[0] as TextBlock).text, '散热测试的完整记录见：');
      final link = (blocks[1] as TextBlock).nodes
          .whereType<InlineLink>()
          .single;
      expect(link.text, '上一帖');
      expect(link.target.key, 'thread:100');
    });

    test('回复里文字之后另起一行贴网址：网址可点，不出卡片', () {
      final blocks = _html(
        'ok 的<br><a href="https://www.chiphell.com/thread-100-1-1.html" '
        'target="_blank">https://www.chiphell.com/thread-100-1-1.html</a>',
      );
      expect(blocks.whereType<SiteLinkBlock>(), isEmpty);
      expect((blocks[0] as TextBlock).text, 'ok 的');
      final link = (blocks[1] as TextBlock).nodes
          .whereType<InlineLink>()
          .single;
      expect(link.text, 'https://www.chiphell.com/thread-100-1-1.html');
      expect(link.target.key, 'thread:100');
    });

    test('只有网址链接的楼层仍是卡片，按原顺序排列', () {
      final blocks = _html(
        '<a href="thread-100-1-1.html">https://www.chiphell.com/thread-100-1-1.html</a><br>'
        'https://www.chiphell.com/thread-200-1-1.html',
      );
      expect(blocks.map((block) => (block as SiteLinkBlock).target.key), [
        'thread:100',
        'thread:200',
      ]);
    });

    test('整楼只有一个带文字的站内链接：按文字显示，不出卡片', () {
      final blocks = _html('<a href="thread-100-1-1.html">试试？</a>');
      expect(blocks.whereType<SiteLinkBlock>(), isEmpty);
      final text = blocks.single as TextBlock;
      expect(text.text, '试试？');
      final link = text.nodes.whereType<InlineLink>().single;
      expect(link.text, '试试？');
      expect(link.target.key, 'thread:100');
    });

    test('带文字的链接和网址同楼：两处都留成可点文字', () {
      final blocks = _html(
        '<a href="thread-100-1-1.html">上一帖</a><br>'
        'https://www.chiphell.com/thread-200-1-1.html',
      );
      expect(blocks.whereType<SiteLinkBlock>(), isEmpty);
      expect(
        blocks
            .whereType<TextBlock>()
            .expand((b) => b.nodes.whereType<InlineLink>())
            .map((l) => l.target.key),
        ['thread:100', 'thread:200'],
      );
    });

    test('www 开头的网址文字仍按网址处理，整楼只有它时是卡片', () {
      final blocks = _html(
        '<a href="thread-100-1-1.html">www.chiphell.com/thread-100-1-1.html</a>',
      );
      expect((blocks.single as SiteLinkBlock).target.key, 'thread:100');
    });

    test('引用之外只有网址链接时仍是卡片', () {
      final blocks = _html(
        '<div class="quote"><blockquote>别人说的话</blockquote></div>'
        '<a href="thread-100-1-1.html">https://www.chiphell.com/thread-100-1-1.html</a>',
      );
      expect(blocks.first, isA<QuoteBlock>());
      expect((blocks.last as SiteLinkBlock).target.key, 'thread:100');
    });

    test('同一目标在有文字的楼层里出现两次，两处都可点', () {
      final blocks = _html(
        '先看 https://www.chiphell.com/thread-100-1-1.html 再说<br>'
        'https://www.chiphell.com/thread-100-1-1.html',
      );
      expect(blocks.whereType<SiteLinkBlock>(), isEmpty);
      for (final block in blocks.cast<TextBlock>()) {
        expect(
          block.nodes.whereType<InlineLink>().single.target.key,
          'thread:100',
        );
      }
    });

    test('门户文章链接（样本里没有，合成片段）', () {
      final blocks = _html(
        '<a href="https://www.chiphell.com/article-50001-1.html">https://www.chiphell.com/article-50001-1.html</a>',
      );
      final card = blocks.single as SiteLinkBlock;
      expect((card.target as ArticleLink).aid, 50001);
    });

    test('同一目标在同一楼层只出一张卡片', () {
      final blocks = _html(
        '<a href="thread-100-1-1.html">https://www.chiphell.com/thread-100-1-1.html</a><br>'
        'https://www.chiphell.com/thread-100-1-1.html',
      );
      expect(blocks.whereType<SiteLinkBlock>(), hasLength(1));
    });

    test('裸网址也识别', () {
      final blocks = _html('看这里 https://example.com/0/1.htm 就知道了');
      final text = blocks.single as TextBlock;
      expect(text.text, '看这里 https://example.com/0/1.htm 就知道了');
      expect(
        text.nodes.whereType<InlineLink>().single.text,
        'https://example.com/0/1.htm',
      );
    });

    test('裸网址后面紧跟中文标点时不把标点算进网址', () {
      final blocks = _html('见 https://example.com/0/1.htm。');
      final link = (blocks.single as TextBlock).nodes
          .whereType<InlineLink>()
          .single;
      expect(link.target.uri.path, '/0/1.htm');
    });

    test('裸网址后面紧跟中文时，中文不算进网址', () {
      final blocks = _html('地址https://www.chiphell.com/thread-1-1-1.html这个帖子');
      final text = blocks.single as TextBlock;
      expect(text.text, '地址https://www.chiphell.com/thread-1-1-1.html这个帖子');
      final link = text.nodes.whereType<InlineLink>().single;
      expect(link.text, 'https://www.chiphell.com/thread-1-1-1.html');
      expect(link.target.key, 'thread:1');
    });

    test('裸网址外面的括号和句末标点不算进网址', () {
      for (final html in [
        '见(https://example.com/a)。',
        '见 https://example.com/a. 下一句',
        '见 https://example.com/a, 还有',
      ]) {
        final link = (_html(html).single as TextBlock).nodes
            .whereType<InlineLink>()
            .single;
        expect(
          link.target.uri.toString(),
          'https://example.com/a',
          reason: html,
        );
      }
    });

    test('网址自带成对括号时保留', () {
      final link =
          (_html('https://en.wikipedia.org/wiki/A_(b) 词条').single as TextBlock)
              .nodes
              .whereType<InlineLink>()
              .single;
      expect(link.text, 'https://en.wikipedia.org/wiki/A_(b)');
    });

    test('a 包着图片时仍是图片块', () {
      final blocks = _html(
        '<a href="https://example.com/big.jpg"><img src="https://example.com/small.jpg"></a>',
      );
      expect(blocks.single, isA<ImageBlock>());
    });

    test('引用块里的链接只保留文字，不出卡片', () {
      final blocks = _html(
        '<div class="quote"><blockquote>原文 <a href="thread-100-1-1.html">thread</a></blockquote></div>',
      );
      final quote = blocks.single as QuoteBlock;
      expect(quote.children.whereType<SiteLinkBlock>(), isEmpty);
      expect((quote.children.single as TextBlock).nodes, isEmpty);
    });

    test('没有链接的段落和以前完全一样', () {
      final blocks = _html('第一段<br>第二段');
      expect(blocks.map((b) => (b as TextBlock).text), ['第一段', '第二段']);
      expect(blocks.every((b) => !(b as TextBlock).hasInline), isTrue);
    });

    test('javascript 链接只保留文字', () {
      final blocks = _html('<a href="javascript:;">展开</a>全文');
      expect((blocks.single as TextBlock).text, '展开全文');
      expect((blocks.single as TextBlock).hasInline, isFalse);
    });
  });
}
