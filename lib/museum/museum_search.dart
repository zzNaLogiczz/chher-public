/// 馆内搜索:逐件扫 text.json,边扫边出。规则和帖内搜索是同一套。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../parser/background_parser.dart';
import '../search/thread_search.dart';
import 'museum_models.dart';
import 'museum_store.dart';
import 'museum_text.dart';

/// 一批扫这么多件。
const _batch = 8;

class MuseumSearchHit {
  const MuseumSearchHit({
    required this.pid,
    required this.floor,
    required this.author,
    required this.comment,
    required this.preview,
  });

  final int pid, floor;
  final String author, preview;

  /// 命中在点评里。
  final bool comment;
}

class MuseumSearchResult {
  const MuseumSearchResult({
    required this.tid,
    required this.titleMatch,
    required this.hits,
    required this.order,
  });

  final int tid;
  final bool titleMatch;
  final List<MuseumSearchHit> hits;

  /// 入藏新旧的次序,新的小。
  final int order;
}

/// 标题命中的在前,其余按命中数多到少,同数新的在前。
int compareMuseumResults(MuseumSearchResult a, MuseumSearchResult b) {
  if (a.titleMatch != b.titleMatch) return a.titleMatch ? -1 : 1;
  final hits = b.hits.length.compareTo(a.hits.length);
  return hits != 0 ? hits : a.order.compareTo(b.order);
}

/// 摘要从第一个命中前十几个字起。
String museumSnippet(String text, List<String> terms) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final normalized = normalizeSearchText(flat);
  var first = -1;
  if (normalized.length == flat.length) {
    for (final term in terms) {
      final at = normalized.indexOf(term);
      if (at >= 0 && (first < 0 || at < first)) first = at;
    }
  }
  final start = first > 14 ? first - 14 : 0;
  final end = flat.length - start > 120 ? start + 120 : flat.length;
  return '${start > 0 ? '…' : ''}${flat.substring(start, end)}';
}

typedef _Target = ({int tid, String path, String stamp});

/// 送进后台的那一段:返回命中,以及文字过期或缺失的件。
({Map<int, List<MuseumSearchHit>> hits, List<int> stale}) _scan(
  List<_Target> targets,
  List<String> terms,
) {
  final hits = <int, List<MuseumSearchHit>>{};
  final stale = <int>[];
  for (final target in targets) {
    try {
      final data =
          jsonDecode(
                utf8.decode(gzip.decode(File(target.path).readAsBytesSync())),
              )
              as Map;
      if (data['stamp'] != target.stamp) {
        stale.add(target.tid);
        continue;
      }
      final out = <MuseumSearchHit>[];
      for (final json in data['posts'] as List) {
        final post = museumTextPost(json as Map);
        final hit = firstHit(post, 1, terms);
        if (hit == null) continue;
        out.add(
          MuseumSearchHit(
            pid: hit.pid,
            floor: hit.floor,
            author: hit.author,
            comment: hit.kind == ThreadSearchHitKind.comment,
            preview: museumSnippet(hit.previewText, terms),
          ),
        );
      }
      hits[target.tid] = out;
    } catch (_) {
      stale.add(target.tid);
    }
  }
  return (hits: hits, stale: stale);
}

Future<({Map<int, List<MuseumSearchHit>> hits, List<int> stale})> _scanIn(
  Future<R> Function<R>(R Function() work) compute,
  List<_Target> targets,
  List<String> terms,
) => compute(() => _scan(targets, terms));

class MuseumSearch extends ChangeNotifier {
  MuseumSearch({required this.store, required this.dispatch, this.hallId});

  final MuseumStore store;
  final ParserDispatch dispatch;

  /// 只搜这个展厅。
  final String? hallId;

  var _generation = 0;
  var _disposed = false;

  List<String> terms = const [];
  List<MuseumSearchResult> results = const [];
  int total = 0, scanned = 0;
  bool running = false;

  int get hitCount => results.fold(0, (sum, r) => sum + r.hits.length);

  /// 换一个词;上一轮在下一批之前停下。
  Future<void> search(String query) async {
    final generation = ++_generation;
    bool live() => !_disposed && generation == _generation;
    terms = searchTerms(query);
    results = const [];
    scanned = 0;
    final entries = terms.isEmpty
        ? const <MuseumEntry>[]
        : [
            for (final entry in store.recent)
              if (entry.pages > 0 && (hallId == null || entry.hallId == hallId))
                entry,
          ];
    total = entries.length;
    running = total > 0;
    notifyListeners();
    final order = {for (final (i, entry) in entries.indexed) entry.tid: i};
    final words = terms;
    final found = <MuseumSearchResult>[];
    void add(MuseumEntry entry, List<MuseumSearchHit> hits) {
      final titled = matchesAll([entry.title], words);
      if (!titled && hits.isEmpty) return;
      found.add(
        MuseumSearchResult(
          tid: entry.tid,
          titleMatch: titled,
          hits: hits,
          order: order[entry.tid]!,
        ),
      );
    }

    void publish() {
      results = [...found]..sort(compareMuseumResults);
      notifyListeners();
    }

    _Target target(MuseumEntry entry) => (
      tid: entry.tid,
      path: store.textPath(entry.tid),
      stamp: museumTextStamp(entry),
    );

    for (var i = 0; i < entries.length; i += _batch) {
      final batch = entries.skip(i).take(_batch).toList();
      final first = await _scanIn(store.compute, [
        for (final entry in batch) target(entry),
      ], words);
      if (!live()) return;
      for (final entry in batch) {
        if (first.hits[entry.tid] case final hits?) {
          add(entry, hits);
          scanned++;
        }
      }
      publish();
      // 以前入藏的没有这个文件:补建一件搜一件。
      for (final entry in batch) {
        if (!first.stale.contains(entry.tid)) continue;
        var hits = const <MuseumSearchHit>[];
        try {
          await buildMuseumText(store, entry, dispatch);
          final again = await _scanIn(store.compute, [target(entry)], words);
          hits = again.hits[entry.tid] ?? const [];
        } catch (error) {
          AppLog.w('MUSEUM', '抽字失败 tid=${entry.tid} ${error.runtimeType}');
        }
        if (!live()) return;
        add(entry, hits);
        scanned++;
        publish();
      }
    }
    running = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
