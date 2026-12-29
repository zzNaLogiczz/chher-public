import 'dart:io';

import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_reader.dart';
import 'package:chh_app/museum/museum_rules.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/parser/thread_parser.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';
import 'support/museum_fixture.dart';

// 存下的时刻;几天后再打开,结果都得按它算。
final _saved = DateTime(2026, 12, 20, 14, 0);

const _cases = {
  '20&nbsp;分钟前': '2026-12-20 13:40',
  '昨天&nbsp;21:14': '2026-12-19 21:14',
  '3&nbsp;天前': '2026-12-17 14:00',
  '半小时前': '2026-12-20 13:30',
  '刚刚': '2026-12-20 14:00',
};

String _page(String time) =>
    '<html><body><div id="wp"><span id="thread_subject">合成</span>'
    '<div id="postlist"><table id="pid1"><tr><td>'
    '<div class="authi"><strong><a href="space-uid-1.html">甲</a></strong></div>'
    '<em id="authorposton1">发表于 $time</em>'
    '<a id="postnum1">楼主</a>'
    '</td><td id="postmessage_1">'
    '<i class="pstatus">本帖最后由 甲 于 $time 编辑</i>正文刚刚好,三天前的事。'
    '</td></tr></table>'
    '<div id="comment_1"><div class="pstl"><a href="space-uid-2.html">乙</a>'
    '<div class="psti">好&nbsp;<span class="xg1">发表于 $time</span></div></div></div>'
    '</div></div></body></html>';

void main() {
  test('五种相对时间都按存下的时刻落成日期', () {
    for (final MapEntry(key: raw, value: at) in _cases.entries) {
      // 带 title 的外层是论坛的真实结构;没有 title 的按存下时刻推。
      for (final time in ['<span title="$at:19">$raw</span>', raw]) {
        final post = parseThread(
          _page(time),
          tid: 1,
          savedAt: _saved,
        ).posts.single;
        expect(post.timeRaw, at, reason: time);
        expect(post.time, DateTime.parse(at), reason: time);
        expect(post.comments.single.timeRaw, at, reason: time);
        expect(post.notes.single.text, contains('于 $at 编辑'), reason: time);
        // 正文里的字样不动。
        expect(
          post.content.whereType<TextBlock>().single.text,
          contains('正文刚刚好,三天前的事。'),
        );
      }
    }
  });

  test('不给存下时刻时和原来一样', () {
    final post = parseThread(
      _page('<span title="2026-12-20 13:40">20&nbsp;分钟前</span>'),
      tid: 1,
    ).posts.single;
    expect(post.timeRaw, '20\u00a0分钟前');
  });

  test('藏品按每页自己的存下时间读;没记录的看文件时间', () async {
    final h = await MuseumHarness.open({1: simpleThread(1)});
    addTearDown(h.close);
    await h.archive(1);
    final entry = h.store[1]!;
    Future<String> time() async => (await MuseumReader(
      store: h.store,
      tid: 1,
      dispatch: parseForumInline,
    ).loadPage(1, null, false)).posts.first.timeRaw;

    await h.store.writePage(entry, 1, _page('3&nbsp;天前'), at: _saved);
    expect(await time(), '2026-12-17 14:00');

    File('${h.dir.path}/t1/pages/0001.at').deleteSync();
    File(
      '${h.dir.path}/t1/pages/0001.html.gz',
    ).setLastModifiedSync(DateTime(2026, 11, 10, 8));
    expect(await time(), '2026-11-07 08:00');
  });

  test('开头一句跳过分割线和凑数的段落', () {
    String? excerpt(String text) => museumExcerpt([TextBlock(text)]);
    expect(
      excerpt('——————左舵车开始右舵社会冒险的分割线————————\n这次自驾一共开了十二天。'),
      '这次自驾一共开了十二天。',
    );
    for (final line in [
      '====== 先放结论再说细节 ======',
      '~~~~~~ 下面是正经内容啦',
      '*** 更新记录如下所示 ***',
      '这里是一条分割线不用看它',
      '上图!!!👍👍👍👍👍👍👍👍',
    ]) {
      expect(excerpt('$line\n机箱换成了白色的那一款。'), '机箱换成了白色的那一款。', reason: line);
    }
    expect(excerpt('----------'), isNull);
  });

  test('旧藏品的开头一句打开时按新规则重算一次', () async {
    final h = await MuseumHarness.open({1: simpleThread(1)});
    addTearDown(h.close);
    await h.archive(1);
    final entry = h.store[1]!
      ..excerpt = '——————分割线——————'
      ..excerptRule = 1;
    await h.downloader.refreshExcerpt(1);
    expect(entry.excerptRule, museumExcerptRule);
    expect(entry.excerpt, isNot(contains('分割线')));
    expect(MuseumEntry.fromJson(entry.toJson()).excerptRule, museumExcerptRule);
  });
}
