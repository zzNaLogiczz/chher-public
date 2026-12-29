/// 把解析好的内容重新生成一个单文件网页。不带原页面的任何标记。
library;

import 'dart:convert';

import '../core/chh_urls.dart';
import '../data/thread_conversation_index.dart';
import '../design/display_text.dart';
import '../models/models.dart';
import '../models/poll.dart';
import '../parser/post_note_parser.dart';
import 'museum_marks.dart';
import 'museum_models.dart';
import 'museum_rules.dart';
import 'museum_sanitize.dart';
import 'museum_web_assets.dart';

/// 一件藏品生成网页要用的东西。
class MuseumWebDoc {
  const MuseumWebDoc({
    required this.entry,
    required this.posts,
    required this.exportedAt,
    this.poll,
    this.marks = const {},
  });

  final MuseumEntry entry;
  final List<Post> posts;
  final ThreadPoll? poll;
  final Map<int, MuseumMark> marks;
  final DateTime exportedAt;
}

/// 图片网址换成网页里能用的地址;没存下返回 null。
typedef MuseumWebImage = String? Function(String url);

const _escape = HtmlEscape();
String _e(String text) => _escape.convert(museumCleanText(text));

String _two(int n) => '$n'.padLeft(2, '0');
String museumExportDate(DateTime at) =>
    '${at.year}-${_two(at.month)}-${_two(at.day)}';
String _stamp(DateTime at) =>
    '${museumExportDate(at)} ${_two(at.hour)}:${_two(at.minute)}';
String _time(Post post) =>
    post.time == null ? post.timeRaw : _stamp(post.time!);

String museumOriginalUrl(int tid) => '${ChhUrls.base}/thread-$tid-1-1.html';

String _clip(String text, int length) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.runes.length <= length
      ? flat
      : '${String.fromCharCodes(flat.runes.take(length))}…';
}

String _plain(Post post) =>
    post.content.whereType<TextBlock>().map((block) => block.text).join(' ');

class _Page {
  _Page(this.out, this.doc, this.image);

  final void Function(String) out;
  final MuseumWebDoc doc;
  final MuseumWebImage image;
  var _heading = 0;

  void _avatar(String? url) {
    final src = url == null ? null : image(url);
    if (src == null) {
      out('<span></span>');
    } else {
      out('<img src="');
      out(src);
      out('" alt="">');
    }
  }

  void _inline(TextBlock block) {
    if (!block.hasInline) {
      out(_e(block.text).replaceAll('\n', '<br>'));
      return;
    }
    for (final node in block.nodes) {
      switch (node) {
        case InlineText(:final text, :final style):
          _styled(_e(text).replaceAll('\n', '<br>'), style);
        case InlineSmiley(:final url):
          final src = image(url);
          if (src != null) {
            out('<img class="sm" src="');
            out(src);
            out('" alt="">');
          }
        case InlineLink(:final text, :final target, :final style):
          out('<a class="lk" href="${_e(target.uri.toString())}">');
          _styled(_e(text), style);
          out('</a>');
      }
    }
  }

  void _styled(String html, InlineStyle? style) {
    var text = html;
    if (style != null) {
      if ((style.fontWeight ?? 400) >= 600) text = '<b>$text</b>';
      if (style.italic ?? false) text = '<i>$text</i>';
      if (style.underline) text = '<u>$text</u>';
      if (style.strikeThrough) text = '<s>$text</s>';
      if (style.backgroundColor != null) {
        text = '<mark class="y">$text</mark>';
      }
    }
    out(text);
  }

  void _figure(String url) {
    final src = image(url);
    if (src == null) {
      out('<p class="miss">图片没存下</p>');
      return;
    }
    out('<figure><img loading="lazy" src="');
    out(src);
    out('" alt=""></figure>');
  }

  void blocks(
    List<ContentBlock> content, {
    bool quotes = true,
    bool headings = false,
    String? replyTo,
  }) {
    var prefix = replyTo;
    String lead() {
      final value = prefix;
      prefix = null;
      return value == null ? '' : '<span class="to">回复 ${_e(value)}：</span>';
    }

    for (final block in content) {
      switch (block) {
        case TextBlock():
          final heading = block.heading != null;
          final id = heading && headings ? ' id="h${++_heading}"' : '';
          final align = switch (block.alignment) {
            ContentAlignment.center => ' style="text-align:center"',
            ContentAlignment.right => ' style="text-align:right"',
            _ => '',
          };
          out('<p${heading ? ' class="h"' : ''}$id$align>');
          out(lead());
          if (block.listMarker case final marker?) out('${_e(marker)} ');
          _inline(block);
          out('</p>');
        case ImageBlock(:final url):
          _figure(url);
        case QuoteBlock(:final children, :final source, :final isNotice):
          if (!quotes && !isNotice) continue;
          out('<blockquote>');
          if (source != null) out('<cite>${_e(source)}</cite>');
          blocks(children);
          out('</blockquote>');
        case DividerBlock():
          out('<hr>');
        case SiteLinkBlock(:final target, :final label):
          final url = target.uri.toString();
          out('<a class="card" href="${_e(url)}">');
          out(_e(label.isEmpty ? url : label));
          out('</a>');
        case BilibiliBlock(:final video):
          out('<a class="card" href="${_e(video.pageUrl.toString())}">');
          out(_e('B 站视频 ${video.bvid ?? video.aid}'));
          out('</a>');
      }
    }
    if (prefix != null) out('<p>${lead()}</p>');
  }

  void _marks(Post post, {required bool opening}) {
    final mark = doc.marks[post.pid];
    if (mark == null ||
        mark.atCapture ||
        mark.kind != MuseumMarkKind.suppressed) {
      return;
    }
    final thread =
        opening && doc.entry.status.state == MuseumStatusState.banned;
    final note = museumFloorNote(mark.reason, mark.foundAt, thread: thread);
    out('<p class="warn">⊘ ${_e(note)}</p>');
  }

  /// 正文,连同锁住的提示和补充内容。
  void body(
    Post post, {
    bool quotes = true,
    bool headings = false,
    String? replyTo,
  }) {
    if (post.lock case final lock?) {
      out('<div class="well">${_e(lock.text)}</div>');
    } else {
      blocks(
        post.content,
        quotes: quotes,
        headings: headings,
        replyTo: replyTo,
      );
    }
    for (final note in post.notes) {
      if (note.kind == PostNoteKind.supplement) {
        out('<div class="well">${_e(note.text)}</div>');
      } else if (postEditedTime(note.text) case final at?) {
        out('<p class="miss">最后编辑于 ${_stamp(at)}</p>');
      }
    }
  }

  /// 评分和点评。
  void feedback(Post post, {String? id}) {
    final rating = post.rating;
    if (rating != null && !rating.isEmpty) {
      out('<div class="well"><div class="hd">');
      out(_e(rating.summary.join(' · ')));
      out('</div>');
      for (final entry in rating.entries) {
        out(
          '<div class="rr"><span>${_e(entry.user)}</span>'
          '<span class="v">${_e(entry.score)}</span>'
          '<span class="w">${_e(entry.reason ?? '')}</span></div>',
        );
      }
      out('</div>');
    }
    if (post.comments.isEmpty) return;
    out('<div class="well"><div class="hd">点评 ${post.comments.length}</div>');
    for (final (index, comment) in post.comments.indexed) {
      final anchor = id == null ? '' : ' id="$id$index"';
      out(
        '<div class="ne"$anchor><div class="n1">${_e(comment.author)}'
        '<small>${_e(comment.timeRaw ?? '')}</small></div><div class="tx">',
      );
      if (comment.replyToAuthor case final to?) {
        out('<span class="to">回复 ${_e(to)}：</span>');
      }
      out('${_e(comment.text)}</div></div>');
    }
    out('</div>');
  }

  void floor(
    Post post,
    ThreadConversationIndex index, {
    List<Post> replies = const [],
    bool nested = false,
  }) {
    final author =
        post.authorUid != null && post.authorUid == doc.entry.authorUid;
    out('<div class="cm" id="c${post.pid}">');
    _avatar(post.avatarUrl);
    out('<div><div class="n1"><b>${_e(post.author)}</b>');
    if (author) out('<span class="op">楼主</span>');
    out(_e(_time(post)));
    if (post.floorIsKnown) out('<span class="fl">#${post.floor}</span>');
    out('</div>');
    _marks(post, opening: false);
    final target = index.directTargetFor(post.pid);
    final to = nested && target != null
        ? index.postsByPid[target.pid]?.author
        : null;
    out('<div class="tx">');
    body(post, quotes: !nested, replyTo: to);
    out('</div>');
    feedback(post);
    if (replies.isNotEmpty) {
      out('<div class="kids">');
      for (final reply in replies) {
        floor(reply, index, nested: true);
      }
      out('</div>');
    }
    out('</div></div>');
  }

  void write() {
    final entry = doc.entry;
    final title = normalizeDisplayText(entry.title);
    final no = museumNo(entry.no);
    final index = ThreadConversationIndex.build(
      tid: entry.tid,
      posts: doc.posts,
    );
    final opening = doc.posts.where(postIsOpening).firstOrNull;
    final roots = [
      for (final post in index.roots)
        if (!postIsOpening(post)) post,
    ];
    final comments = doc.posts.where((p) => !postIsOpening(p)).length;
    final forum = formatForumName(entry.forumName ?? '');
    final saved = _stamp(entry.savedAt ?? entry.archivedAt);

    out(
      '<!doctype html>\n<html lang="zh-CN"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<title>${_e(title)} · Chhers 馆藏 $no</title><style>\n',
    );
    out(museumWebCss);
    out(
      '</style></head><body>\n'
      '<header class="top"><button class="tocbtn" id="tb">目录</button>'
      '<div class="brand"><b>Chhers 馆藏</b> · $no · 离线副本</div>'
      '<div class="find"><input id="q" placeholder="在这一帖里搜索" autocomplete="off">'
      '<span class="n" id="n"></span><button id="pv" title="上一处">↑</button>'
      '<button id="nx" title="下一处">↓</button></div></header>\n'
      '<div class="wrap"><aside class="toc" id="toc">'
      '<div class="lb">目录</div>',
    );
    if (opening != null) {
      out('<a href="#p1">主楼</a>');
      var heading = 0;
      for (final block in opening.content.whereType<TextBlock>()) {
        if (block.heading == null) continue;
        final label = _e(_clip(block.text, 16));
        out('<a class="sub" href="#h${++heading}">$label</a>');
      }
      if (opening.comments.isNotEmpty || !(opening.rating?.isEmpty ?? true)) {
        out('<a href="#rate">评分与点评</a>');
      }
    }
    if (comments > 0) out('<a href="#cmts">评论 $comments</a>');
    final later = <String>[];
    for (final post in doc.posts) {
      if (postIsOpening(post) ||
          post.authorUid == null ||
          post.authorUid != entry.authorUid) {
        continue;
      }
      final number = post.floorIsKnown ? '#${post.floor} ' : '';
      final label = _e(_clip(_plain(post), 14));
      later.add('<a href="#c${post.pid}">$number$label</a>');
    }
    if (opening != null) {
      for (final (i, comment) in opening.comments.indexed) {
        if (comment.uid == null || comment.uid != entry.authorUid) continue;
        later.add('<a href="#n$i">点评 ${_e(_clip(comment.text, 12))}</a>');
      }
    }
    if (later.isNotEmpty) {
      out('<div class="lb">楼主后来说的</div>');
      later.forEach(out);
    }
    out(
      '<div class="meta">$no<br>入藏 ${_stamp(entry.archivedAt)}<br>'
      '导出 ${_stamp(doc.exportedAt)}<br>'
      '${entry.floors} 楼 · ${entry.images} 张图</div></aside>\n'
      '<main id="main"><div class="crumb">${_e(forum)}</div>'
      '<h1>${_e(title)}</h1>',
    );
    final posted = entry.postedAt;
    final source = [
      entry.author,
      if (posted != null) _stamp(posted),
      forum,
    ].where((s) => s.isNotEmpty).join(' · ');
    final url = museumOriginalUrl(entry.tid);
    final authorOnly = entry.scope == MuseumScope.author ? ' · 只存楼主' : '';
    out(
      '<dl class="label"><div class="no">$no · 馆藏</div><dt>原帖</dt><dd>'
      '${_e(source)}</dd><dt>入藏</dt>'
      '<dd>${_stamp(entry.archivedAt)}（之后的回复没有存）</dd>'
      '<dt>规模</dt><dd>${entry.floors} 楼 · ${entry.images} 张图$authorOnly</dd>'
      '<dt>地址</dt><dd><a href="$url">$url</a></dd></dl>',
    );
    if (opening != null) {
      out('<article id="p1"><div class="au">');
      _avatar(opening.avatarUrl);
      out(
        '<div><div class="nm">${_e(opening.author)}</div><div class="l2">'
        '<span class="op">楼主</span><span>${_e(_time(opening))}</span>'
        '</div></div></div>',
      );
      _marks(opening, opening: true);
      body(opening, headings: true);
      _poll();
      out('</article><section id="rate">');
      feedback(opening, id: 'n');
      out('</section>');
    }
    if (roots.isNotEmpty) {
      out(
        '<section id="cmts"><div class="ch"><b>评论</b>'
        '<small>$comments</small></div>',
      );
      for (final root in roots) {
        floor(root, index, replies: index.repliesFor(root.pid));
      }
      out('</section>');
    }
    out(
      '<footer>由 Chhers 从馆藏导出，仅供个人查看。内容版权归各楼作者所有。<br>'
      '这是 $saved 入藏时的样子；原帖之后的修改、回复不在这里。</footer>'
      '</main></div>\n<div class="lbx" id="lbx"><img alt=""></div>\n<script>\n',
    );
    out(museumWebScript);
    out('\n</script></body></html>\n');
  }

  void _poll() {
    final poll = doc.poll;
    if (poll == null) return;
    out('<div class="well"><div class="hd">投票</div>');
    for (final option in poll.options) {
      final votes = option.votes == null ? '' : ' · ${option.votes} 票';
      out('<div>${_e(option.text)}$votes</div>');
    }
    out('</div>');
  }
}

void writeMuseumWeb(
  void Function(String) out,
  MuseumWebDoc doc,
  MuseumWebImage image,
) => _Page(out, doc, image).write();

/// 备份包里能逛全馆的目录页。
String museumWebIndex(List<(MuseumEntry, String hall, String href)> items) {
  final out = StringBuffer(
    '<!doctype html>\n<html lang="zh-CN"><head><meta charset="utf-8">'
    '<meta name="viewport" content="width=device-width,initial-scale=1">'
    '<title>Chhers 馆藏</title><style>\n$museumWebCss</style></head>'
    '<body><main class="solo list"><h1>馆藏</h1>',
  );
  for (final (entry, hall, href) in items) {
    out.write(
      '<a href="$href">${_e(normalizeDisplayText(entry.title))}'
      '<small>${museumNo(entry.no)} · ${_e(hall)} · ${_e(entry.author)} · '
      '${entry.floors} 楼</small></a>',
    );
  }
  out.write('</main></body></html>\n');
  return out.toString();
}
