/// In-thread search semantics and a serial page scanner.
library;

import 'dart:async';
import 'dart:math' as math;

import '../models/models.dart';

/// Basic NFKC compatibility for full-width ASCII; lowercases both sides.
String normalizeSearchText(String value) {
  final buffer = StringBuffer();
  for (final code in value.runes) {
    if (code >= 0xff01 && code <= 0xff5e) {
      buffer.writeCharCode(code - 0xfee0);
    } else if (code == 0x3000) {
      buffer.writeCharCode(0x20);
    } else {
      buffer.writeCharCode(code);
    }
  }
  return buffer.toString().toLowerCase();
}

List<String> searchTerms(String query) => normalizeSearchText(
  query,
).split(RegExp(r'\s+')).where((value) => value.isNotEmpty).toList();

bool matchesAll(Iterable<String> searchable, List<String> terms) {
  if (terms.isEmpty) return false;
  final normalized = searchable.map(normalizeSearchText).join('\n');
  return terms.every(normalized.contains);
}

bool postMatches(Post post, List<String> terms) =>
    terms.isNotEmpty &&
    (matchesAll([post.author], terms) ||
        matchesAll(_postText(post), terms) ||
        post.comments.any(
          (comment) => matchesAll([comment.author, comment.text], terms),
        ));

Iterable<String> _postText(Post post) =>
    post.content.whereType<TextBlock>().map((block) => block.text);

String? searchablePostText(Post post) {
  final text = _postText(post).join('\n');
  return text.isEmpty ? null : text;
}

enum ThreadSearchHitKind { text, comment, author, floorJump }

class ThreadSearchHit {
  final int pid;
  final int floor;
  final int page;
  final ThreadSearchHitKind kind;
  final String author;
  final String? timeRaw;
  final String source;
  final int commentIndex;
  final String? commentId;

  /// Text shown under the hit in the result list; defaults to [source].
  final String? preview;

  const ThreadSearchHit({
    required this.pid,
    required this.floor,
    required this.page,
    required this.kind,
    required this.author,
    required this.source,
    this.timeRaw,
    this.commentIndex = -1,
    this.commentId,
    this.preview,
  });

  String get previewText => preview ?? source;
}

/// Parses a pure floor number; other queries return null.
int? parseFloorJump(String query) {
  final match = RegExp(r'^(?:#|)?(\d+)(?:楼)?$').firstMatch(query.trim());
  final floor = int.tryParse(match?.group(1) ?? '');
  return floor == null || floor <= 0 ? null : floor;
}

ThreadSearchHit? firstHit(Post post, int page, List<String> terms) {
  ThreadSearchHit make(
    ThreadSearchHitKind kind,
    String source, {
    int commentIndex = -1,
    String? commentId,
    String? author,
    String? timeRaw,
    String? preview,
  }) => ThreadSearchHit(
    pid: post.pid,
    floor: post.floorIsKnown ? post.floor : 0,
    page: page,
    kind: kind,
    author: author ?? post.author,
    timeRaw: timeRaw ?? post.timeRaw,
    source: source,
    commentIndex: commentIndex,
    commentId: commentId,
    preview: preview,
  );
  final text = searchablePostText(post);
  if (matchesAll([post.author], terms)) {
    return make(.author, post.author, preview: text ?? post.author);
  }
  if (text != null && matchesAll([text], terms)) return make(.text, text);
  for (final (index, comment) in post.comments.indexed) {
    if (matchesAll([comment.text], terms)) {
      return make(
        .comment,
        comment.text,
        commentIndex: index,
        commentId: comment.id ?? '$index',
        author: comment.author,
        timeRaw: comment.timeRaw ?? post.timeRaw,
      );
    }
  }
  return null;
}

List<ThreadSearchHit> hitsInDetail(ThreadDetail detail, List<String> terms) {
  final hits = <ThreadSearchHit>[];
  for (final post in detail.posts) {
    final hit = firstHit(post, detail.page.current, terms);
    if (hit != null) hits.add(hit);
  }
  return hits..sort((a, b) => a.floor.compareTo(b.floor));
}

enum ThreadSearchScanState { idle, scanning, failed, complete }

class ThreadSearchProgress {
  final ThreadSearchScanState state;
  final int? nextPage;
  final int? failedPage;
  final int? lastFloor;
  final String? statusLabel;

  /// The page being read right now, forward or backward.
  final int? currentPage;
  const ThreadSearchProgress(
    this.state, {
    this.currentPage,
    this.nextPage,
    this.failedPage,
    this.lastFloor,
    this.statusLabel,
  });
}

/// Reads unknown pages forward to the end, then backward to page 1.
/// [delay] is injectable so tests can assert real gaps without wall time.
class ThreadSearchScanner {
  final Future<ThreadDetail> Function(int page, bool retry) loadPage;
  final Future<void> Function(Duration duration) delay;
  final void Function(ThreadDetail detail)? onPageLoaded;
  static const interval = Duration(milliseconds: 300);

  ThreadSearchProgress _progress = const ThreadSearchProgress(.idle);
  bool _canceling = false;
  Future<void>? _running;
  final _failed = <int>{};
  final _attempts = <int, int>{};
  final _loaded = <int>{};
  int? _lastFloor;

  ThreadSearchScanner({
    required this.loadPage,
    this.delay = _defaultDelay,
    this.onPageLoaded,
  });

  static Future<void> _defaultDelay(Duration duration) =>
      Future<void>.delayed(duration);

  ThreadSearchProgress get progress => _progress;
  bool get isRunning => _running != null;

  /// [landingPage] is the page restored or selected by the user.
  Future<void> start({
    required int landingPage,
    required bool landingHasNext,
    required bool landingHasPrevious,
  }) {
    if (isRunning) return _running!;
    _canceling = false;
    _progress = ThreadSearchProgress(
      .scanning,
      nextPage: landingHasNext ? landingPage + 1 : null,
    );
    return _running = _scan(landingPage, landingHasPrevious);
  }

  void cancel() {
    _canceling = true;
    _running = null;
    if (_progress.state == .scanning) {
      _progress = const ThreadSearchProgress(.idle);
    }
  }

  Future<void> retry(int page) async {
    if (isRunning) return;
    _failed.remove(page);
    return start(
      landingPage: page - 1,
      landingHasNext: true,
      landingHasPrevious: false,
    );
  }

  Future<void> _scan(int landingPage, bool backwardFromLanding) async {
    var page = _progress.nextPage;
    try {
      while (!_canceling && page != null) {
        _progress = ThreadSearchProgress(
          .scanning,
          currentPage: page,
          nextPage: page,
          lastFloor: _lastFloor,
        );
        final detail = await _readPage(page);
        if (_canceling) return;
        _remember(detail);
        page = detail.page.hasNext ? detail.page.current + 1 : null;
        _progress = ThreadSearchProgress(
          page == null ? .complete : .scanning,
          nextPage: page,
          lastFloor: _lastFloor,
        );
        if (page != null) await delay(interval);
      }
      if (_canceling) return;
      if (backwardFromLanding) {
        for (var previous = landingPage - 1; previous >= 1; previous--) {
          if (_canceling) return;
          if (_loaded.contains(previous)) continue;
          page = previous;
          _progress = ThreadSearchProgress(
            .scanning,
            currentPage: previous,
            lastFloor: _lastFloor,
          );
          final detail = await _readPage(previous);
          if (_canceling) return;
          _remember(detail);
          if (previous > 1) await delay(interval);
        }
      }
      _progress = ThreadSearchProgress(.complete, lastFloor: _lastFloor);
    } catch (_) {
      final failed = page ?? landingPage - 1;
      _failed.add(failed);
      _progress = ThreadSearchProgress(
        .failed,
        failedPage: failed,
        lastFloor: _lastFloor,
        statusLabel: '第 $failed 页没读到 · 点此重试',
      );
    } finally {
      _running = null;
    }
  }

  Future<ThreadDetail> _readPage(int page) async {
    try {
      _attempts.update(page, (value) => value + 1, ifAbsent: () => 1);
      return await loadPage(page, false);
    } catch (_) {
      if ((_attempts[page] ?? 0) > 1) rethrow;
      if (!_canceling) await delay(interval);
      if (_canceling) throw StateError('cancelled');
      return loadPage(page, true);
    }
  }

  void _remember(ThreadDetail detail) {
    _loaded.add(detail.page.current);
    final floors = detail.posts
        .map((post) => post.floorIsKnown ? post.floor : 0)
        .toList();
    if (_lastFloor != null) floors.add(_lastFloor!);
    if (floors.isNotEmpty) _lastFloor = floors.reduce(math.max);
    onPageLoaded?.call(detail);
  }
}
