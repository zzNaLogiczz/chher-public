/// 馆藏的纯规则:封面、开头一句、大帖估算、页数、文案里的数字。
library;

import 'dart:math' as math;

import '../models/models.dart';

const museumCoverMinSide = 300;
const museumExcerptMax = 80;
const museumLargePages = 50;
const museumLargeBytes = 500 << 20;
const museumImageBytes = 1.1 * (1 << 20);

/// 一页里要下的图:正文图(含引用里的)、表情、头像。
/// 值为 true 的才算进「图」数。
Map<String, bool> museumPageImages(ThreadDetail detail) {
  final out = <String, bool>{};
  void add(String? url, {bool content = false}) {
    final value = url?.trim();
    if (value == null || value.isEmpty) return;
    if (!value.startsWith('http://') && !value.startsWith('https://')) return;
    out[value] = content || (out[value] ?? false);
  }

  void visit(List<ContentBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case ImageBlock(:final url):
          add(url, content: true);
        case TextBlock(:final nodes):
          for (final node in nodes) {
            if (node is InlineSmiley) add(node.url);
          }
        case QuoteBlock(:final children):
          visit(children);
        case DividerBlock() || SiteLinkBlock() || BilibiliBlock():
          break;
      }
    }
  }

  for (final post in detail.posts) {
    visit(post.content);
    add(post.avatarUrl);
    for (final comment in post.comments) {
      add(comment.avatarUrl);
    }
    for (final entry in post.rating?.entries ?? const <RatingEntry>[]) {
      add(entry.avatarUrl);
    }
  }
  return out;
}

/// 封面候选:主楼和楼主后面楼层的正文图,按楼层顺序。引用里的不算。
List<String> museumCoverCandidates(ThreadDetail detail, String? authorUid) => [
  for (final post in detail.posts)
    if (museumIsOpening(post) ||
        (authorUid != null && post.authorUid == authorUid))
      for (final block in post.content)
        if (block is ImageBlock) block.url,
];

bool museumIsOpening(Post post) => post.floorIsKnown && post.floor == 1;

/// 候选里第一张短边够大的图;没下到或读不出尺寸的跳过。
String? museumPickCover(
  Iterable<String> candidates,
  ({int width, int height})? Function(String url) sizeOf,
) {
  for (final url in candidates) {
    final size = sizeOf(url);
    if (size != null &&
        math.min(size.width, size.height) >= museumCoverMinSide) {
      return url;
    }
  }
  return null;
}

final _filler = RegExp(r'^(如题|rt|先上图|上图|多图|多图预警|不多说|不多说了|废话不多说)+$');
// 标点、符号、emoji,连同 emoji 的组合记号。
final _punctuation = RegExp(r'[\s\p{P}\p{S}\p{M}\p{C}]+', unicode: true);
final _divider = RegExp(r'[—\-=_~·*－＝＿～]{3,}|分割线');

/// 开头一句的规则版本;改了规则就加一,旧藏品打开或核对时重算。
const museumExcerptRule = 2;

/// 分割线和没几个字的段落不算话。
bool _isParagraph(String line) =>
    !_divider.hasMatch(line) &&
    line.replaceAll(_punctuation, '').runes.length >= 8;
final _sentence = RegExp(r'[^。！？!?\n]*(?:[。！？!?]+|\n|$)');

/// 主楼正文第一段像样的话,最多 80 字,尽量断在句号处。
String? museumExcerpt(List<ContentBlock> content) {
  for (final block in content) {
    if (block is! TextBlock || block.heading != null) continue;
    final sentences = [
      for (final match in _sentence.allMatches(
        block.text.split('\n').where(_isParagraph).join('\n'),
      ))
        if (match[0]!.trim().isNotEmpty) match[0]!.trim(),
    ];
    final start = sentences.indexWhere((sentence) {
      final bare = sentence.replaceAll(_punctuation, '').toLowerCase();
      return bare.runes.length >= 8 && !_filler.hasMatch(bare);
    });
    if (start < 0) continue;
    var out = '';
    for (final sentence in sentences.skip(start)) {
      if ((out + sentence).runes.length > museumExcerptMax) break;
      out += sentence;
    }
    if (out.isEmpty) {
      final head = sentences[start].runes.take(museumExcerptMax - 1);
      out = '${String.fromCharCodes(head)}…';
    }
    return out;
  }
  return null;
}

/// 分页条里的总页数;没有分页条就按「还有没有下一页」给下限。
int museumPageCount(String html, {required int current, bool hasNext = false}) {
  var total = current + (hasNext ? 1 : 0);
  final start = html.indexOf('class="pg"');
  if (start < 0) return total;
  final end = html.indexOf('</div>', start);
  final pager = html.substring(start, end < 0 ? html.length : end);
  for (final pattern in [
    RegExp(r'title="共\s*(\d+)\s*页"'),
    RegExp(r'class="last"[^>]*>\s*(?:\.\.\.|…)?\s*(\d+)'),
    RegExp(r'<a [^>]*>\s*(\d+)\s*</a>'),
  ]) {
    for (final match in pattern.allMatches(pager)) {
      total = math.max(total, int.parse(match[1]!));
    }
  }
  return total;
}

class MuseumEstimate {
  const MuseumEstimate({required this.pages, required this.images});

  /// 主楼的图单算,其余按第 1 页其他楼层的平均数乘总楼数:
  /// 主楼往往图特别多,乘页数会放大很多。
  factory MuseumEstimate.fromFirstPage({
    required int pages,
    required ThreadDetail firstPage,
  }) {
    var opening = 0, others = 0, floors = 0;
    for (final post in firstPage.posts) {
      final images = _contentImages(post.content);
      if (museumIsOpening(post)) {
        opening += images;
      } else {
        others += images;
        floors++;
      }
    }
    final total = pages * firstPage.posts.length;
    return MuseumEstimate(
      pages: pages,
      images: opening + (floors == 0 ? 0 : (others * total / floors).round()),
    );
  }

  static int _contentImages(List<ContentBlock> content) {
    final urls = <String>{};
    void visit(List<ContentBlock> blocks) {
      for (final block in blocks) {
        if (block is ImageBlock) urls.add(block.url.trim());
        if (block is QuoteBlock) visit(block.children);
      }
    }

    visit(content);
    return urls.where((url) => url.startsWith('http')).length;
  }

  final int pages, images;

  int get bytes => (images * museumImageBytes).round();
  Duration get duration => Duration(milliseconds: pages * 1000 + images * 350);
  int get minutes => math.max(1, (duration.inMilliseconds / 60000).round());
  bool get isLarge => pages > museumLargePages || bytes > museumLargeBytes;
}

String museumBytes(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).round()} MB';
  return '${(bytes / 1024).ceil()} KB';
}

String museumNo(int no) => 'No.${'$no'.padLeft(4, '0')}';

String _clock(DateTime at) =>
    '${'${at.hour}'.padLeft(2, '0')}:${'${at.minute}'.padLeft(2, '0')}';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 「12月28日」,跨年带上年份。
String museumDay(DateTime at, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  return at.year == clock.year
      ? '${at.month}月${at.day}日'
      : '${at.year}年${at.month}月${at.day}日';
}

/// 展厅卡上的「最近 今天」/「最近 12月26日」。
String museumRecentDay(DateTime at, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  return _sameDay(at, clock) ? '今天' : museumDay(at, now: clock);
}

/// 展签里的「今天 21:40」/「12月8日 21:40」。
String museumMoment(DateTime at, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  return _sameDay(at, clock)
      ? '今天 ${_clock(at)}'
      : '${museumDay(at, now: clock)} ${_clock(at)}';
}

/// 列表里的「今天入藏」/「12月8日入藏」。
String museumArchivedOn(DateTime at, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  return _sameDay(at, clock) ? '今天入藏' : '${museumDay(at, now: clock)}入藏';
}

/// 「刚刚」「3 天前」。
String museumAgo(DateTime at, {DateTime? now}) {
  final passed = (now ?? DateTime.now()).difference(at);
  if (passed.inMinutes < 10) return '刚刚';
  if (passed.inHours < 1) return '${passed.inMinutes} 分钟前';
  if (passed.inDays < 1) return '${passed.inHours} 小时前';
  return '${passed.inDays} 天前';
}

/// 「已被管理员屏蔽」/「已被屏蔽(作者被禁言…)」的前半句。
String museumBlockedBy(String? reason) =>
    reason == 'admin' ? '已被管理员屏蔽' : '已被屏蔽';

/// 楼和主楼上的那行琥珀色说明。
String museumFloorNote(
  String? reason,
  DateTime foundAt, {
  required bool thread,
  DateTime? now,
}) {
  final found = '${museumDay(foundAt, now: now)}发现';
  final detail = reason == 'admin' ? found : '作者被禁言，$found';
  return '此${thread ? '帖' : '楼'}在论坛上${museumBlockedBy(reason)}（$detail），下面是入藏时的原文';
}

/// 「存到这里为止 · 12月28日 21:40」总是写日期。
String museumEndLabel(DateTime at, {DateTime? now}) =>
    '存到这里为止 · ${museumDay(at, now: now)} ${_clock(at)}';
