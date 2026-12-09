/// Archiver 精简版帖子页 → 标题、出处、发表时间与作者。
/// 形态:<div id="content"><p class="author"><strong>作者</strong> 发表于 2026-10-19 14:41</p><h3>标题</h3>
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../core/chh_urls.dart';

class ArchiverThreadMeta {
  final String title;
  final String? forum;
  final DateTime? time;
  final String? author;
  final int? floor;
  final String? floorAuthor;
  final DateTime? floorTime;
  const ArchiverThreadMeta({
    required this.title,
    this.forum,
    this.time,
    this.author,
    this.floor,
    this.floorAuthor,
    this.floorTime,
  });
}

/// 无权限、已删除、登录墙等没有帖子内容的页面返回 null
ArchiverThreadMeta? parseArchiverThread(String html) {
  final doc = html_parser.parse(html);
  return _archiverMeta(doc);
}

ArchiverThreadMeta? _archiverMeta(dom.Document doc) {
  final content = doc.getElementById('content');
  final heading = content?.querySelector('h3');
  final fallbackTitle =
      doc.getElementById('thread_subject')?.text.trim() ?? _titleFromHead(doc);
  final title = heading?.text.trim() ?? fallbackTitle;
  if (title.isEmpty) return null;
  final authorRow = (content?.querySelectorAll('p.author, h3') ?? const [])
      .takeWhile((node) => node != heading)
      .where((node) => node.classes.contains('author'))
      .firstOrNull;
  final author = authorRow?.querySelector('strong')?.text.trim();
  return ArchiverThreadMeta(
    title: title,
    forum: _forumName(doc),
    time: ChhUrls.parseTime(authorRow?.text ?? '', embedded: true),
    author: author == null || author.isEmpty ? null : author,
  );
}

String _titleFromHead(dom.Document doc) {
  final raw = doc.head?.querySelector('title')?.text ?? '';
  final cut = raw.indexOf(' - Chiphell');
  return (cut > 0 ? raw.substring(0, cut) : raw).trim();
}

String? _forumName(dom.Document doc) {
  final scopes = [?doc.getElementById('nav'), ?doc.querySelector('#pt .z')];
  for (final scope in scopes) {
    for (final link in scope.querySelectorAll('a[href]').reversed) {
      final href = link.attributes['href'] ?? '';
      final fid =
          RegExp(r'[?&]fid=(\d+)').firstMatch(href)?.group(1) ??
          RegExp(r'\?fid-(\d+)').firstMatch(href)?.group(1) ??
          RegExp(r'forum-(\d+)-').firstMatch(href)?.group(1);
      final fidValue = fid == null ? null : int.tryParse(fid);
      final name = link.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (fidValue != null && fidValue > 0 && name.isNotEmpty) return name;
    }
  }
  return null;
}

ArchiverThreadMeta? _fullThreadMeta(dom.Document doc) {
  final title = doc.getElementById('thread_subject')?.text.trim();
  if (title == null || title.isEmpty) return null;
  return ArchiverThreadMeta(
    title: title,
    forum: doc.querySelector('#pt') == null ? null : _forumName(doc),
  );
}

ArchiverThreadMeta? parseFindPostThread(String html, {required int pid}) {
  final doc = html_parser.parse(html);
  final meta = _archiverMeta(doc) ?? _fullThreadMeta(doc);
  if (meta == null) return null;
  final post = doc.getElementById('post_$pid');
  final openingPost = doc.querySelectorAll('div[id^="post_"]').firstOrNull;
  final openingAuthor = openingPost == null ? null : _postAuthor(openingPost);
  final openingTimeRaw = openingPost == null ? null : _postTime(openingPost);
  if (post == null) {
    return ArchiverThreadMeta(
      title: meta.title,
      forum: meta.forum,
      time: openingTimeRaw == null
          ? meta.time
          : ChhUrls.parseTime(openingTimeRaw, embedded: true),
      author: openingAuthor ?? meta.author,
    );
  }

  final authorLink = _postAuthor(post);
  final floorLabel = post
      .querySelector('a[id^="postnum"]')
      ?.text
      .replaceAll(RegExp(r'\s+'), '');
  final floor = floorLabel == '楼主'
      ? 1
      : int.tryParse(
          RegExp(
                r'^(?:第)?([1-9]\d*)(?:#|楼)?$',
              ).firstMatch(floorLabel ?? '')?.group(1) ??
              '',
        );
  final timeNode = post.querySelector('em[id^="authorposton"]');
  final targetTimeRaw = timeNode?.text
      .replaceFirst(RegExp(r'^发表于\s*'), '')
      .trim();
  return ArchiverThreadMeta(
    title: meta.title,
    forum: meta.forum,
    time: openingTimeRaw == null
        ? meta.time
        : ChhUrls.parseTime(openingTimeRaw, embedded: true),
    author: openingAuthor ?? meta.author,
    floor: floor,
    floorAuthor: authorLink,
    floorTime: targetTimeRaw == null
        ? null
        : ChhUrls.parseTime(targetTimeRaw, embedded: true),
  );
}

String? _postAuthor(dom.Element post) =>
    post.querySelectorAll('.authi a.xw1[href]').firstOrNull?.text.trim() ??
    post
        .querySelectorAll('a[href*="space-uid"]')
        .where((link) => link.text.trim().isNotEmpty)
        .firstOrNull
        ?.text
        .trim();

String? _postTime(dom.Element post) => post
    .querySelector('em[id^="authorposton"]')
    ?.text
    .replaceFirst(RegExp(r'^发表于\s*'), '')
    .trim();
