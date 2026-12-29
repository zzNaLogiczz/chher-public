/// 入藏任务:一次一件,页面串行读,图片两路下,随时可停、可续。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../core/chh_urls.dart';
import '../models/models.dart';
import '../network/chh_client.dart';
import '../network/chh_fetcher.dart';
import '../parser/background_parser.dart';
import '../parser/post_note_parser.dart';
import 'museum_marks.dart';
import 'museum_media.dart';
import 'museum_merge.dart';
import 'museum_models.dart';
import 'museum_rules.dart';
import 'museum_store.dart';
import 'museum_text.dart';

/// 点下入藏后先读到的东西:第 1 页和估算。
class MuseumPlan {
  const MuseumPlan({
    required this.tid,
    required this.detail,
    required this.estimate,
    this.authorEstimate,
  });

  final int tid;
  final ThreadDetail detail;
  final MuseumEstimate estimate;

  /// 只有大帖才读楼主分页。
  final MuseumEstimate? authorEstimate;

  Post? get opening => detail.posts.where(museumIsOpening).firstOrNull;
}

class _Run {
  _Run(this.tid);
  final int tid;

  /// 取消时完成,正在等的间隔和退避立刻结束。
  final stopped = Completer<void>();
  bool get cancelled => stopped.isCompleted;
  void cancel() {
    if (!cancelled) stopped.complete();
  }
}

/// 被论坛拦下后依次等这么久,之后一直按最后一档。
const museumBlockedBackoff = [
  Duration(minutes: 1),
  Duration(minutes: 2),
  Duration(minutes: 5),
];

/// 两路下图;页面还在读时随时往 [pending] 里加。
class _Pool {
  _Pool(this.size, this.live, this.download);

  final int size;
  final bool Function() live;
  final Future<void> Function(String url) download;
  final pending = Queue<String>();
  final _workers = <Future<void>>{};

  void drain() {
    while (live() && _workers.length < size && pending.isNotEmpty) {
      final url = pending.removeFirst();
      late final Future<void> worker;
      worker = download(url).then((_) {
        _workers.remove(worker);
        drain();
      });
      _workers.add(worker);
    }
  }

  Future<void> done() async {
    while (_workers.isNotEmpty) {
      await Future.wait(_workers.toList());
    }
  }
}

/// 打开藏品时的核对,同一件这么久内只做一次。
const museumCheckInterval = Duration(minutes: 10);

class MuseumDownloader extends ChangeNotifier {
  MuseumDownloader({
    required this.store,
    required this.client,
    required this.images,
    DateTime Function()? now,
    this.imageWorkers = 2,
    this.pageInterval = const Duration(seconds: 1),
    this.blockedBackoff = museumBlockedBackoff,
    bool Function()? loggedIn,
  }) : now = now ?? DateTime.now,
       loggedIn = loggedIn ?? _signedIn;

  static bool _signedIn() => true;

  /// 没登录时看到的「打不开」不算数,核对也不做。
  final bool Function() loggedIn;

  final MuseumStore store;
  final ChhClient client;
  final MuseumImageFetcher images;
  final DateTime Function() now;
  final int imageWorkers;

  /// 入藏自己的读页节奏,比阅读慢。
  final Duration pageInterval;
  final List<Duration> blockedBackoff;

  final _queue = <int>[];
  final _planning = <int>{};
  _Run? _run;
  Future<void>? _active;
  bool _suspended = false;
  DateTime? _lastRead;

  // 拦截是整个站点的事,退避不分帖子。
  DateTime? _blockedUntil;
  int _blockedCount = 0;
  int? _waiting;
  final _finished = StreamController<MuseumEntry>.broadcast(sync: true);

  /// 一件下完了。
  Stream<MuseumEntry> get finished => _finished.stream;

  final _supplementFailed = StreamController<int>.broadcast(sync: true);

  /// 补存读不到(被拦不算,会接着等)。
  Stream<int> get supplementFailed => _supplementFailed.stream;

  /// 正在跑的核对,退到后台时一起停。
  final _checks = <_Run>{};
  final _attempted = <int, DateTime>{};
  int _generation = 0;
  bool _checkingAll = false;
  bool get isCheckingAll => _checkingAll;

  bool isPlanning(int tid) => _planning.contains(tid);

  /// 被论坛拦了,正等着自动接着读。
  bool isWaiting(int tid) => _waiting == tid;

  /// 队列走空。
  Future<void> get idle async {
    while (_active != null) {
      await _active;
    }
  }

  /// 只走直连:入藏是可有可无的后台请求,不占唯一的 WebView,也不触发站点质询。
  Future<(String, ThreadDetail)> _read(
    int tid,
    int page,
    String? author, [
    _Run? run,
    bool refresh = false,
  ]) async {
    final url = author == null
        ? ChhUrls.thread(tid, page: page)
        : ChhUrls.threadByAuthor(tid, author, page: page);
    var failures = 0;
    var cancellations = 0;
    while (true) {
      final cached = !refresh && client.hasCachedHtml(url);
      if (!cached) await _pace(run);
      if (run != null && run.cancelled) throw const ThreadReadCancelled();
      try {
        final String html;
        try {
          (:html, sequence: _) = await client.getThreadHtml(
            url,
            refresh: refresh,
            fallback: false,
            shouldContinue: run == null ? null : () => !run.cancelled,
          );
        } finally {
          if (!cached) _lastRead = DateTime.now();
        }
        final detail = await parseThreadAsync(
          html,
          tid: tid,
          fallbackPage: page,
          dispatch: client.dispatchParser,
        );
        if (detail.posts.isEmpty || detail.page.current != page) {
          AppLog.w(
            'MUSEUM',
            '页面对不上 tid=$tid page=$page posts=${detail.posts.length} '
                'current=${detail.page.current} len=${html.length}',
          );
          throw const FormatException('page mismatch');
        }
        return (html, detail);
      } on ThreadReadCancelled {
        // 登录态或写操作让缓存换代了,再读一次即可。
        if (run?.cancelled == true || ++cancellations > 5) rethrow;
      } on ChhAllBlockedError {
        rethrow;
      } on PageMessage {
        client.evictHtml(url);
        rethrow;
      } catch (_) {
        // 用不了的页不能留在缓存里,否则重试和「继续入藏」读到的还是它。
        client.evictHtml(url);
        if (++failures > 1) rethrow;
      }
    }
  }

  /// 和上一页至少隔 [pageInterval]。
  Future<void> _pace(_Run? run) async {
    while (run?.cancelled != true) {
      final last = _lastRead;
      if (last == null) return;
      final remaining = pageInterval - DateTime.now().difference(last);
      if (remaining <= Duration.zero) return;
      await _sleep(remaining, run);
    }
  }

  static Future<void> _sleep(Duration duration, _Run? run) async {
    final done = Completer<void>();
    final timer = Timer(duration, done.complete);
    await (run == null
        ? done.future
        : Future.any([done.future, run.stopped.future]));
    timer.cancel();
  }

  Future<void> _waitOutBlock(_Run run) async {
    final until = _blockedUntil;
    if (until == null) return;
    final remaining = until.difference(DateTime.now());
    if (remaining > Duration.zero) await _sleep(remaining, run);
  }

  void _blocked(int tid, int page) {
    final delay =
        blockedBackoff[math.min(_blockedCount, blockedBackoff.length - 1)];
    _blockedCount++;
    _blockedUntil = DateTime.now().add(delay);
    _waiting = tid;
    AppLog.i('MUSEUM', '被拦 tid=$tid page=$page');
    AppLog.i('MUSEUM', '开始等待 ${delay.inSeconds} 秒 tid=$tid page=$page');
    notifyListeners();
  }

  void _unblocked() {
    _blockedUntil = null;
    _blockedCount = 0;
    if (_waiting == null) return;
    _waiting = null;
    notifyListeners();
  }

  /// 读第 1 页估大小;失败时抛异常。正在读同一帖时返回 null。
  Future<MuseumPlan?> plan(int tid) async {
    if (!_planning.add(tid)) return null;
    notifyListeners();
    try {
      final (html, detail) = await _read(tid, 1, null);
      final estimate = MuseumEstimate.fromFirstPage(
        pages: museumPageCount(html, current: 1, hasNext: detail.page.hasNext),
        firstPage: detail,
      );
      MuseumEstimate? authorEstimate;
      final author = detail.posts.where(museumIsOpening).firstOrNull?.authorUid;
      if (estimate.isLarge && author != null) {
        final (authorHtml, authorDetail) = await _read(tid, 1, author);
        authorEstimate = MuseumEstimate.fromFirstPage(
          pages: museumPageCount(
            authorHtml,
            current: 1,
            hasNext: authorDetail.page.hasNext,
          ),
          firstPage: authorDetail,
        );
      }
      return MuseumPlan(
        tid: tid,
        detail: detail,
        estimate: estimate,
        authorEstimate: authorEstimate,
      );
    } finally {
      _planning.remove(tid);
      notifyListeners();
    }
  }

  Future<void> start(
    MuseumPlan plan, {
    MuseumScope scope = MuseumScope.all,
  }) async {
    if (!store.available || store[plan.tid] != null) return;
    final opening = plan.opening;
    if (scope == MuseumScope.author && opening?.authorUid == null) return;
    final detail = plan.detail;
    final estimate = scope == MuseumScope.author
        ? plan.authorEstimate ?? plan.estimate
        : plan.estimate;
    await store.create(
      MuseumEntry(
        tid: plan.tid,
        title: detail.title,
        fid: detail.fid,
        forumName: detail.forumName,
        author: opening?.author ?? '',
        authorUid: opening?.authorUid,
        postedAt: opening?.time,
        archivedAt: now(),
        scope: scope,
        excerpt: opening == null ? null : museumExcerpt(opening.content),
        excerptRule: museumExcerptRule,
      ),
      MuseumJob(totalPages: estimate.pages),
    );
    _enqueue(plan.tid);
  }

  /// 启动后接着下上次没下完的。
  Future<void> restore() async {
    for (final entry in store.recent.reversed) {
      // 没下完的(含停下的)和排着队的都要能显示「第几页 / 共几页」。
      if (entry.job == MuseumJobState.done && !entry.supplementing) continue;
      await store.job(entry.tid);
      if (entry.active || entry.supplementing) _enqueue(entry.tid);
    }
    notifyListeners();
  }

  /// 「继续入藏」和「重试」:失败的图重新排上。
  Future<void> retry(int tid) async {
    final entry = store[tid];
    if (entry == null || entry.active || entry.supplementing) return;
    final job = await store.job(tid);
    for (final image in job.images.values) {
      if (image.state == MuseumImageState.failed) {
        image.state = MuseumImageState.pending;
      }
    }
    entry
      ..job = MuseumJobState.running
      ..missingImages = 0;
    store.touch(tid);
    _enqueue(tid);
  }

  /// 取消入藏和移出馆藏是同一件事:连下好的部分一起删。
  Future<void> remove(int tid) async {
    _queue.remove(tid);
    if (_waiting == tid) _waiting = null;
    if (_run?.tid == tid) _run!.cancel();
    await store.remove(tid);
  }

  /// App 退到后台。
  Future<void> suspend() async {
    if (_suspended) return;
    _suspended = true;
    _generation++;
    for (final check in _checks) {
      check.cancel();
    }
    final run = _run;
    if (run != null && !run.cancelled) {
      run.cancel();
      if (!_queue.contains(run.tid)) _queue.insert(0, run.tid);
    }
    for (final tid in _queue) {
      final entry = store[tid];
      if (entry == null) continue;
      if (entry.active) entry.job = MuseumJobState.paused;
      AppLog.i('MUSEUM', '暂停 tid=$tid page=${entry.pages + 1}');
      store.touch(tid);
    }
    await store.flush();
  }

  void resume() {
    if (!_suspended) return;
    _suspended = false;
    for (final tid in _queue) {
      final entry = store[tid];
      if (entry == null) continue;
      if (entry.active) entry.job = MuseumJobState.running;
      AppLog.i('MUSEUM', '继续 tid=$tid page=${entry.pages + 1}');
      store.touch(tid);
    }
    _pump();
  }

  void _enqueue(int tid) {
    if (!_queue.contains(tid) && (_run?.tid != tid || _run!.cancelled)) {
      _queue.add(tid);
    }
    // 后台时点的「继续」只排队,回前台再读。
    if (_suspended && store[tid]?.active == true) {
      store[tid]!.job = MuseumJobState.paused;
      store.touch(tid);
    }
    _pump();
  }

  void _pump() {
    if (_suspended || _active != null || _queue.isEmpty) return;
    final run = _run = _Run(_queue.removeAt(0));
    final work = store[run.tid]?.supplementing == true
        ? _supplement(run)
        : _download(run);
    _active = work.whenComplete(() {
      _run = null;
      _active = null;
      _pump();
    });
  }

  Future<void> _download(_Run run) async {
    final entry = store[run.tid];
    if (entry == null) return;
    bool live() => !run.cancelled && store[run.tid] == entry;
    try {
      final job = await store.job(run.tid);
      if (!live()) return;
      entry.job = MuseumJobState.running;
      final pool = _pool(entry, job, live);
      pool.pending.addAll([
        for (final e in job.images.entries)
          if (e.value.state == MuseumImageState.pending) e.key,
      ]);
      pool.drain();
      var pagesFailed = false;
      try {
        while (live() && !job.pagesComplete) {
          final page = job.savedPages + 1;
          await _waitOutBlock(run);
          if (!live()) break;
          final String html;
          final ThreadDetail detail;
          try {
            (html, detail) = await _read(
              run.tid,
              page,
              entry.scope == MuseumScope.author ? entry.authorUid : null,
              run,
            );
          } on ChhAllBlockedError {
            if (!live()) break;
            _blocked(run.tid, page);
            continue;
          }
          _unblocked();
          if (!live()) break;
          final packed = await store.writePage(entry, page, html, at: now());
          if (!live()) break;
          _record(entry, job, page, html, detail, packed, pool.pending);
          await _markCaptured(entry, detail);
          pool.drain();
        }
      } on ThreadReadCancelled {
        if (live()) pagesFailed = true;
      } catch (error) {
        AppLog.w(
          'MUSEUM',
          '读页失败 tid=${run.tid} page=${job.savedPages + 1} '
              '${error.runtimeType}',
        );
        if (live()) {
          pagesFailed = true;
          _unblocked();
        }
      }
      await pool.done();
      if (!live()) return;
      await _finish(entry, job, pagesFailed: pagesFailed);
    } catch (error) {
      AppLog.e('MUSEUM', '入藏失败 tid=${run.tid} ${error.runtimeType}');
      if (!live()) return;
      entry.job = MuseumJobState.failed;
      store.touch(run.tid);
      await store.flush();
    }
  }

  void _record(
    MuseumEntry entry,
    MuseumJob job,
    int page,
    String html,
    ThreadDetail detail,
    int packed,
    Queue<String> pending,
  ) {
    job.savedPages = page;
    if (detail.page.hasNext) {
      final counted = museumPageCount(html, current: page, hasNext: true);
      if (counted > job.totalPages || page >= job.totalPages) {
        job.totalPages = counted;
      }
    } else {
      job.totalPages = page;
      job.pagesComplete = true;
    }
    if (page == 1) entry.replyCount = detail.replyCount;
    job.floors.addAll(detail.posts.map((post) => post.pid));
    _queueImages(entry, job, detail, pending);
    entry
      ..pages = page
      ..floors = job.floors.length
      ..images = job.contentDone
      ..pageBytes = entry.pageBytes + packed;
    store.touch(entry.tid);
  }

  _Pool _pool(MuseumEntry entry, MuseumJob job, bool Function() live) =>
      _Pool(imageWorkers, live, (url) => _downloadImage(entry, job, url, live));

  /// 这些楼里的图:存过的记一次引用,没存过的排队。
  void _queueImages(
    MuseumEntry entry,
    MuseumJob job,
    ThreadDetail detail,
    Queue<String> pending,
  ) {
    for (final url in museumCoverCandidates(detail, entry.authorUid)) {
      if (!job.covers.contains(url)) job.covers.add(url);
    }
    for (final e in museumPageImages(detail).entries) {
      final known = job.images[e.key];
      if (known != null) {
        known.content = known.content || e.value;
        continue;
      }
      final image = job.images[e.key] = MuseumImage(content: e.value);
      final key = store.linkMedia(job, e.key);
      if (key != null) {
        image
          ..key = key
          ..state = MuseumImageState.done;
        entry.imageBytes += store.mediaBytes(key);
      } else {
        pending.add(e.key);
      }
    }
  }

  Future<void> _downloadImage(
    MuseumEntry entry,
    MuseumJob job,
    String url,
    bool Function() live,
  ) async {
    final image = job.images[url]!;
    var key = store.linkMedia(job, url);
    for (var attempt = 0; key == null && attempt < 2; attempt++) {
      // 暂停后不再发新的下载,这张留着下次下。
      if (!live()) return;
      File? temporary;
      try {
        temporary = await store.temporaryFile();
        await images.download(url, temporary);
        key = await store.addMedia(
          entry,
          job,
          url,
          temporary,
          ext: await museumImageExtension(temporary),
        );
      } catch (_) {
        try {
          await temporary?.delete();
        } on FileSystemException {
          // 没建出来。
        }
      }
    }
    if (store[entry.tid] != entry) return;
    if (key == null) {
      image.state = MuseumImageState.failed;
    } else {
      image
        ..key = key
        ..state = MuseumImageState.done;
      entry.imageBytes += store.mediaBytes(key);
      if (image.content) entry.images = job.contentDone;
    }
    store.touch(entry.tid);
  }

  Future<void> _finish(
    MuseumEntry entry,
    MuseumJob job, {
    required bool pagesFailed,
  }) async {
    final cover = await _pickCover(job);
    if (store[entry.tid] != entry) return;
    entry
      ..cover = cover
      ..images = job.contentDone
      ..missingImages = job.contentFailed
      ..job = pagesFailed ? MuseumJobState.failed : MuseumJobState.done;
    store.touch(entry.tid);
    await store.flush();
    if (!pagesFailed && store[entry.tid] == entry) _finished.add(entry);
    await _writeText(entry);
  }

  /// 抽字失败不算事,搜索时会再补。
  Future<void> _writeText(MuseumEntry entry) async {
    try {
      await buildMuseumText(store, entry, client.dispatchParser);
    } catch (error) {
      AppLog.w('MUSEUM', '抽字失败 tid=${entry.tid} ${error.runtimeType}');
    }
  }

  Future<String?> _pickCover(MuseumJob job) async {
    final sizes = <String, ({int width, int height})>{};
    for (final url in job.covers) {
      final key = job.images[url]?.key;
      final file = key == null ? null : store.imageFile(url);
      if (file == null) continue;
      final size = await museumImageSize(file);
      if (size != null) sizes[url] = size;
      if (museumPickCover([url], (u) => sizes[u]) != null) {
        return store.mediaPath(key!);
      }
    }
    return null;
  }

  /// 入藏时就是屏蔽提示的楼记一笔。
  Future<void> _markCaptured(MuseumEntry entry, ThreadDetail detail) async {
    final captured = <int, String>{
      for (final post in detail.posts) post.pid: ?postSuppression(post),
    };
    if (captured.isEmpty) return;
    final marks = {...await store.marks(entry.tid)};
    for (final e in captured.entries) {
      marks[e.key] ??= MuseumMark(
        kind: MuseumMarkKind.suppressed,
        reason: e.value,
        foundAt: now(),
        atCapture: true,
      );
    }
    await store.writeMarks(entry, marks);
  }

  // ---- 补存 ----

  /// 点了才补:读第 1 页和上次存到的末页往后,按楼并进去。
  Future<void> supplement(int tid) async {
    final entry = store[tid];
    if (entry == null ||
        entry.job != MuseumJobState.done ||
        entry.supplementing ||
        entry.status.state == MuseumStatusState.gone) {
      return;
    }
    entry.supplementing = true;
    store.touch(tid);
    _enqueue(tid);
  }

  /// 被拦就按退避等着重来;任务停了返回 null。
  Future<T?> _patiently<T>(
    _Run run,
    int page,
    Future<T> Function() work,
  ) async {
    while (true) {
      await _waitOutBlock(run);
      if (run.cancelled) return null;
      try {
        final result = await work();
        _unblocked();
        return result;
      } on ChhAllBlockedError {
        if (run.cancelled) return null;
        _blocked(run.tid, page);
      }
    }
  }

  Future<void> _supplement(_Run run) async {
    final entry = store[run.tid];
    if (entry == null) return;
    bool live() => !run.cancelled && store[run.tid] == entry;
    final pages = <int, (String, ThreadDetail)>{};
    final author = entry.scope == MuseumScope.author ? entry.authorUid : null;
    Future<ThreadDetail?> read(int page) async {
      if (pages[page] case final known?) return known.$2;
      final result = await _patiently(
        run,
        page,
        () => _read(run.tid, page, author, run, true),
      );
      if (result == null || !live()) return null;
      pages[page] = result;
      return result.$2;
    }

    try {
      final job = await store.job(run.tid);
      final manifest = await store.floors(run.tid);
      final saved = manifest?.posts ?? await _savedFloors(entry, entry.pages);
      final savedPids = {for (final floor in saved) floor.pid};
      final first = await read(1);
      if (first == null) return;
      final total = museumPageCount(
        pages[1]!.$1,
        current: 1,
        hasNext: first.page.hasNext,
      );
      var start = math.max(1, math.min(job.savedPages, total));
      var end = start;
      while (true) {
        final detail = await read(end);
        if (detail == null) return;
        if (!detail.page.hasNext) break;
        end++;
      }
      // 删楼会让新楼往前挪:这一页开头不是存过的楼,就再往前读一页。
      while (start > 2 &&
          !savedPids.contains(pages[start]!.$2.posts.first.pid)) {
        if (await read(--start) == null) return;
      }
      final pool = await _commit(
        (entry, job, live),
        manifest,
        saved,
        pages,
        start,
        end,
      );
      if (pool == null || !live()) return;
      pool.drain();
      await pool.done();
      if (!live()) return;
      final cover = entry.cover ?? await _pickCover(job);
      if (!live()) return;
      entry
        ..cover = cover
        ..images = job.contentDone
        ..missingImages = job.contentFailed
        ..supplementing = false;
      store.touch(run.tid);
      await store.flush();
      await _writeText(entry);
    } on PageMessage catch (message) {
      if (!live()) return;
      final gone = pages.isEmpty ? _verdict(message) : null;
      entry.supplementing = false;
      if (gone == null) {
        store.touch(run.tid);
        _supplementFailed.add(run.tid);
      } else {
        await _applyCheck(entry, null, gone);
      }
    } catch (error) {
      AppLog.w('MUSEUM', '补存失败 tid=${run.tid} ${error.runtimeType}');
      if (!live()) return;
      _unblocked();
      entry.supplementing = false;
      store.touch(run.tid);
      _supplementFailed.add(run.tid);
    }
  }

  /// 读存下的前 [count] 页,列出每楼在哪。
  Future<List<MuseumFloor>> _savedFloors(MuseumEntry entry, int count) async {
    final out = <MuseumFloor>[];
    final seen = <int>{};
    for (var page = 1; page <= count; page++) {
      final file = museumPageFile(page);
      for (final post in (await _savedDetail(entry.tid, file)).posts) {
        if (!seen.add(post.pid)) continue;
        out.add(
          MuseumFloor(
            pid: post.pid,
            floor: post.floorIsKnown ? post.floor : null,
            authorUid: post.authorUid,
            file: file,
          ),
        );
      }
    }
    return out;
  }

  Future<ThreadDetail> _savedDetail(int tid, String file) async =>
      parseThreadAsync(
        await store.readPageFile(tid, file),
        tid: tid,
        fallbackPage: int.tryParse(file.split('/').last) ?? 1,
        dispatch: client.dispatchParser,
      );

  /// 把读到的页并进藏品。新页写进 `pages/v<n>/`,旧页原地不动,最后换清单。
  Future<_Pool?> _commit(
    (MuseumEntry, MuseumJob, bool Function()) task,
    MuseumFloors? manifest,
    List<MuseumFloor> saved,
    Map<int, (String, ThreadDetail)> pages,
    int start,
    int end,
  ) async {
    final (entry, job, live) = task;
    final tid = entry.tid;
    final revision = (manifest?.revision ?? 0) + 1;
    String file(int page) => 'v$revision/${museumPageFile(page)}';
    List<MuseumFetched> posts(int page) => [
      for (final post in pages[page]!.$2.posts) MuseumFetched(post, file(page)),
    ];
    final tail = [for (var page = start; page <= end; page++) ...posts(page)];
    final runs = start <= 2
        ? [
            [if (start == 2) ...posts(1), ...tail],
          ]
        : [posts(1), tail];

    final wanted = {
      for (final run in runs)
        for (final fetched in run) fetched.post.pid,
    };
    final old = <int, Post>{};
    final parsed = <String, ThreadDetail>{};
    for (final floor in saved) {
      if (!wanted.contains(floor.pid)) continue;
      final detail = parsed[floor.file] ??= await _savedDetail(tid, floor.file);
      final post = detail.posts.where((p) => p.pid == floor.pid).firstOrNull;
      if (post != null) old[floor.pid] = post;
    }
    final merged = museumMerge(
      saved: saved,
      old: old,
      runs: runs,
      marks: await store.marks(tid),
      now: now(),
    );
    var packed = 0;
    for (final MapEntry(key: page, value: (html, _)) in pages.entries) {
      packed += await store.writePageFile(entry, file(page), html, at: now());
    }
    if (store[tid] != entry) return null;
    await store.writeFloors(entry, MuseumFloors(revision, merged.floors));

    final first = pages[1]!.$2;
    job
      ..savedPages = end
      ..totalPages = end
      ..pagesComplete = true
      ..floors.addAll(merged.floors.map((floor) => floor.pid));
    final pool = _pool(entry, job, live);
    _queueImages(
      entry,
      job,
      ThreadDetail(
        tid: tid,
        title: first.title,
        posts: merged.accepted,
        page: const PageInfo(current: 1, hasNext: false),
      ),
      pool.pending,
    );
    // 上次没下完的也接着下。
    for (final e in job.images.entries) {
      if (e.value.state == MuseumImageState.pending &&
          !pool.pending.contains(e.key)) {
        pool.pending.add(e.key);
      }
    }
    entry
      ..pages = end
      ..floors = merged.floors.length
      ..images = job.contentDone
      ..pageBytes = entry.pageBytes + packed
      ..replyCount = first.replyCount ?? entry.replyCount
      ..newReplies = 0
      ..revision = revision
      ..savedAt = now()
      ..status = museumStatusFrom(
        entry.status,
        merged.marks,
        openingPid: _openingPid(merged.floors),
        now: now(),
      );
    store.touch(tid);
    await store.writeMarks(entry, merged.marks);
    await store.flush();
    return pool;
  }

  static int? _openingPid(List<MuseumFloor> floors) =>
      floors.where((floor) => floor.floor == 1).firstOrNull?.pid;

  // ---- 核对 ----

  /// 打不开的提示能不能当现状记下:要登录的不算,没权限要登录着才算。
  String? _verdict(PageMessage message) {
    if (message.kind == PageMessageKind.loginRequired) return null;
    final reason = museumGoneReason(message);
    return reason == 'noperm' && !loggedIn() ? null : reason;
  }

  /// 读一次第 1 页,只记现状,不改内容。被拦、断网时不出声,返回 false。
  Future<bool> check(int tid, {bool force = false}) async {
    final entry = store[tid];
    if (entry == null ||
        entry.active ||
        entry.supplementing ||
        entry.pages == 0 ||
        _suspended ||
        _waiting != null ||
        !loggedIn()) {
      return true;
    }
    if (!force) {
      final last = _attempted[tid] ?? entry.status.checkedAt;
      if (last != null && now().difference(last) < museumCheckInterval) {
        return true;
      }
    }
    _attempted[tid] = now();
    final run = _Run(tid);
    _checks.add(run);
    try {
      ThreadDetail? detail;
      String? gone;
      try {
        (_, detail) = await _read(
          tid,
          1,
          entry.scope == MuseumScope.author ? entry.authorUid : null,
          run,
          true,
        );
      } on PageMessage catch (message) {
        gone = _verdict(message);
        if (gone == null) return true;
      }
      if (run.cancelled || store[tid] != entry) return true;
      await _applyCheck(entry, detail, gone);
      return true;
    } catch (error) {
      AppLog.i('MUSEUM', '核对跳过 tid=$tid ${error.runtimeType}');
      return false;
    } finally {
      _checks.remove(run);
    }
  }

  /// 开头一句的规则换过了,从存下的主楼重挑一遍。
  Future<void> refreshExcerpt(int tid) async {
    final entry = store[tid];
    if (entry == null ||
        entry.excerptRule >= museumExcerptRule ||
        entry.pages == 0) {
      return;
    }
    try {
      final opening = (await _savedDetail(
        tid,
        museumPageFile(1),
      )).posts.where(museumIsOpening).firstOrNull;
      if (store[tid] != entry || opening == null) return;
      entry.excerptRule = museumExcerptRule;
      // 主楼后来被屏蔽的,第 1 页里还是入藏时的原文。
      if (postSuppression(opening) == null) {
        entry.excerpt = museumExcerpt(opening.content);
      }
      store.touch(tid);
    } catch (error) {
      AppLog.w('MUSEUM', '开头一句重算失败 tid=$tid ${error.runtimeType}');
    }
  }

  Future<void> _applyCheck(
    MuseumEntry entry,
    ThreadDetail? detail,
    String? gone,
  ) async {
    final tid = entry.tid;
    await refreshExcerpt(tid);
    final marks = {...await store.marks(tid)};
    final manifest = await store.floors(tid);
    final saved =
        manifest?.posts ?? await _savedFloors(entry, math.min(2, entry.pages));
    var newReplies = 0;
    if (detail != null) {
      final refs = {for (final floor in saved) floor.pid: floor};
      final parsed = <String, ThreadDetail>{};
      for (final post in detail.posts) {
        final ref = refs[post.pid];
        if (ref == null) continue;
        final reason = postSuppression(post);
        final mark = marks[post.pid];
        final suppressedMark = mark?.kind == MuseumMarkKind.suppressed;
        if (reason == null) {
          if (suppressedMark && !mark!.atCapture) marks.remove(post.pid);
          continue;
        }
        if (suppressedMark) continue;
        final stored = (parsed[ref.file] ??= await _savedDetail(
          tid,
          ref.file,
        )).posts.where((p) => p.pid == post.pid).firstOrNull;
        marks[post.pid] = MuseumMark(
          kind: MuseumMarkKind.suppressed,
          reason: reason,
          foundAt: now(),
          atCapture: stored == null || postSuppression(stored) != null,
        );
      }
      // 只存楼主时看不出楼主说了几条新的,不报数。
      if (entry.scope == MuseumScope.all) {
        final replies = detail.replyCount;
        final baseline =
            entry.replyCount ??
            (await _savedDetail(tid, museumPageFile(1))).replyCount;
        if (replies != null && baseline != null) {
          newReplies = math.max(0, replies - baseline);
        } else if (!detail.page.hasNext) {
          newReplies = detail.posts
              .where((post) => !refs.containsKey(post.pid))
              .length;
        }
      }
    }
    if (store[tid] != entry) return;
    entry
      ..status = museumStatusFrom(
        entry.status,
        marks,
        openingPid: _openingPid(saved),
        gone: gone,
        now: now(),
      )
      ..newReplies = newReplies;
    store.touch(tid);
    await store.writeMarks(entry, marks);
  }

  /// 逐件核对,节奏由读页间隔管;退到后台就停。走完返回 true。
  Future<bool> checkAll() async {
    if (_checkingAll || _suspended || !loggedIn()) return false;
    _checkingAll = true;
    final generation = _generation;
    var failures = 0;
    try {
      for (final tid in [for (final entry in store.recent) entry.tid]) {
        if (generation != _generation || !loggedIn()) return false;
        failures = await check(tid, force: true) ? 0 : failures + 1;
        // 连着读不到就是被拦或断网了,别再一件件撞。
        if (failures >= 3) return false;
      }
      return generation == _generation;
    } finally {
      _checkingAll = false;
    }
  }
}
