/// 馆藏仓库:内存里一份索引,磁盘写入全部排在一条串行队列上。
///
/// ```
/// filesDir/archive/
///   index.json            藏品、展厅、media 引用计数
///   t<tid>/pages/*.html.gz  旁边的 .at 记这页存下的时刻
///   t<tid>/job.json       断点续传
///   t<tid>/text.json.gz   每楼抽出的文字(馆内搜索)
///   t<tid>/marks.json     屏蔽记录(核对功能用)
///   media/ab/cd/<sha1>.<ext>
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../design/display_text.dart';
import 'museum_marks.dart';
import 'museum_models.dart';

/// 压缩、解压、解码放到后台;widget 测试换成同步执行。
typedef MuseumCompute = Future<R> Function<R>(R Function() work);

Future<R> _isolate<R>(R Function() work) => Isolate.run(work);

// 顶层函数:送进 isolate 的闭包不能带上仓库本身。
Future<List<int>> _zip(MuseumCompute compute, String text) =>
    compute(() => gzip.encode(utf8.encode(text)));

Future<String> _unzip(MuseumCompute compute, List<int> bytes) =>
    compute(() => utf8.decode(gzip.decode(bytes)));

Future<Object?> _decodeJson(MuseumCompute compute, String text) =>
    text.length < 64 * 1024
    ? Future.value(jsonDecode(text))
    : compute(() => jsonDecode(text));

// 索引和清单会长到几万项,编码不能占着 UI 线程。
Future<List<int>> _encodeJson(MuseumCompute compute, Object data) =>
    compute(() => utf8.encode(jsonEncode(data)));

Future<List<int>> _zipJson(MuseumCompute compute, Object data) =>
    compute(() => gzip.encode(utf8.encode(jsonEncode(data))));

String museumMediaKey(String url) => sha1.convert(utf8.encode(url)).toString();

class MuseumStore extends ChangeNotifier {
  MuseumStore({
    MuseumCompute? compute,
    this.saveDelay = const Duration(seconds: 2),
  }) : _compute = compute ?? _isolate;

  MuseumCompute _compute;
  final Duration saveDelay;

  Directory? _dir;
  bool get available => _dir != null;

  int _nextNo = 1;
  final _entries = <int, MuseumEntry>{};
  final _halls = <String, MuseumHall>{};
  final _media = <String, MuseumMedia>{};
  final _jobs = <int, MuseumJob>{};
  final _dirtyJobs = <int>{};
  final _unreadable = <int>{};
  bool _dirtyIndex = false;
  Timer? _timer;
  Future<void> _io = Future<void>.value();
  List<MuseumEntry>? _recent;
  int? _totalBytes;

  MuseumEntry? operator [](int tid) => _entries[tid];
  int get length => _entries.length;

  /// 新的在前。
  List<MuseumEntry> get recent => _recent ??= List.unmodifiable(
    _entries.values.toList()..sort((a, b) {
      final at = b.archivedAt.compareTo(a.archivedAt);
      return at != 0 ? at : b.no.compareTo(a.no);
    }),
  );

  List<MuseumHall> get halls =>
      _halls.values.toList()..sort((a, b) => a.order.compareTo(b.order));

  String hallName(String id) => _halls[id]?.name ?? '';

  /// 论坛上整帖看不到的件数。
  int get goneCount => _entries.values.where((e) => e.status.lost).length;

  List<MuseumEntry> inHall(String id) => [
    for (final entry in recent)
      if (entry.hallId == id) entry,
  ];

  MuseumHall? hall(String id) => _halls[id];

  /// 版块号对应的版块名,从藏品里认。
  Map<int, String> get forumNames => {
    for (final e in _entries.values)
      if (e.fid != null && e.forumName != null)
        e.fid!: formatForumName(e.forumName!),
  };

  int get totalBytes => _totalBytes ??=
      _media.values.fold<int>(0, (sum, m) => sum + m.bytes) +
      _entries.values.fold<int>(0, (sum, e) => sum + e.pageBytes);

  @visibleForTesting
  Map<String, MuseumMedia> get media => _media;

  Future<void> attach(Directory dir) async {
    final file = File('${dir.path}/index.json');
    if (await file.exists()) {
      try {
        final data =
            await _decodeJson(_compute, await file.readAsString()) as Map;
        _nextNo = data['nextNo'] as int;
        for (final item in data['items'] as List) {
          final entry = MuseumEntry.fromJson(
            (item as Map).cast<String, Object?>(),
          );
          _entries[entry.tid] = entry;
        }
        for (final item in data['halls'] as List) {
          final hall = MuseumHall.fromJson(
            (item as Map).cast<String, Object?>(),
          );
          _halls[hall.id] = hall;
        }
        for (final e in (data['media'] as Map).entries) {
          _media[e.key as String] = MuseumMedia.fromJson(
            (e.value as Map).cast<String, Object?>(),
          );
        }
      } catch (error) {
        // 读不懂就整个停用:宁可不显示,也不能用空索引盖掉它、重发编号。
        AppLog.e('MUSEUM', '索引读取失败 ${error.runtimeType}');
        _clearMemory();
        return;
      }
    }
    // 上次下到一半被杀掉留下的临时文件。
    await _delete(Directory('${dir.path}/media/tmp'));
    _dir = dir;
    _changed();
  }

  /// 相对 media/ 的路径对应的文件。
  File? mediaAt(String? path) =>
      _dir == null || path == null ? null : File('${_dir!.path}/media/$path');

  int mediaBytes(String key) => _media[key]?.bytes ?? 0;

  /// archive 目录;导出时后台直接读里面的文件。
  String get path => _dir!.path;

  /// 全部图:键到 media/ 下的相对路径。
  Map<String, String> mediaPaths() => {
    for (final e in _media.entries)
      e.key: MuseumMedia.pathOf(e.key, e.value.ext),
  };

  /// media/ 下的相对路径。
  String? mediaPath(String key) {
    final media = _media[key];
    return media == null ? null : MuseumMedia.pathOf(key, media.ext);
  }

  /// 读图时先查这里。只查内存,不碰磁盘。
  File? imageFile(String url) {
    if (_dir == null || _media.isEmpty) return null;
    final key = museumMediaKey(url);
    final media = _media[key];
    return media == null ? null : mediaAt(MuseumMedia.pathOf(key, media.ext));
  }

  /// 编号在这里发出并立刻落盘,移出后也不复用。
  Future<MuseumEntry> create(MuseumEntry entry, MuseumJob job) async {
    final dir = _dir!;
    entry
      ..no = _nextNo++
      ..hallId = _hallFor(entry.fid, entry.forumName);
    _entries[entry.tid] = entry;
    _jobs[entry.tid] = job;
    _dirtyIndex = true;
    _dirtyJobs.add(entry.tid);
    _changed();
    await _enqueue(() async {
      if (_entries[entry.tid] != entry) return;
      final home = Directory('${dir.path}/t${entry.tid}');
      await Directory('${home.path}/pages').create(recursive: true);
      await File('${home.path}/marks.json').writeAsString('{}');
    });
    await flush();
    return entry;
  }

  /// 从备份包收进一件:编号没被发过就沿用,展厅按名字认。
  Future<void> adopt(MuseumEntry entry, MuseumJob job, MuseumHall? from) async {
    final dir = _dir!;
    if (entry.no < _nextNo) entry.no = _nextNo;
    _nextNo = entry.no + 1;
    final same = _halls.values.where((h) => h.name == from?.name).firstOrNull;
    if (from != null && same == null) {
      final hall = createHall(from.name);
      hall.forums.addAll(from.forums);
      entry.hallId = hall.id;
    } else {
      entry.hallId = same?.id ?? _hallFor(entry.fid, entry.forumName);
    }
    _entries[entry.tid] = entry;
    _jobs[entry.tid] = job;
    _dirtyIndex = true;
    _dirtyJobs.add(entry.tid);
    _changed();
    await _enqueue(() async {
      if (_entries[entry.tid] != entry) return;
      final home = Directory('${dir.path}/t${entry.tid}');
      await Directory('${home.path}/pages').create(recursive: true);
      await File('${home.path}/marks.json').writeAsString('{}');
    }, rethrowErrors: true);
  }

  String _hallFor(int? fid, String? forumName) {
    final formatted = formatForumName(forumName ?? '');
    final name = formatted.isEmpty ? '其他' : formatted;
    for (final hall in _halls.values) {
      if (fid != null && hall.forums.contains(fid)) return hall.id;
    }
    for (final hall in _halls.values) {
      if (hall.name == name) {
        if (fid != null) hall.forums.add(fid);
        return hall.id;
      }
    }
    var next = _halls.length + 1;
    while (_halls.containsKey('h$next')) {
      next++;
    }
    final hall = MuseumHall(
      id: 'h$next',
      name: name,
      forums: [?fid],
      order: _halls.length,
    );
    _halls[hall.id] = hall;
    return hall.id;
  }

  MuseumHall createHall(String name) {
    var next = _halls.length + 1;
    while (_halls.containsKey('h$next')) {
      next++;
    }
    final order = _halls.values.fold(
      0,
      (m, h) => h.order >= m ? h.order + 1 : m,
    );
    final hall = MuseumHall(id: 'h$next', name: name, forums: [], order: order);
    _halls[hall.id] = hall;
    _changedHalls();
    return hall;
  }

  void renameHall(String id, String name) {
    final hall = _halls[id];
    if (hall == null || name.isEmpty) return;
    hall.name = name;
    _changedHalls();
  }

  /// 合并就是合并 forums:藏品跟过去,以后这些版块的帖子也归那边。
  void mergeHalls(String from, String into) {
    final source = _halls[from], target = _halls[into];
    if (source == null || target == null || from == into) return;
    for (final fid in source.forums) {
      if (!target.forums.contains(fid)) target.forums.add(fid);
    }
    for (final entry in _entries.values) {
      if (entry.hallId == from) entry.hallId = into;
    }
    _halls.remove(from);
    _changedHalls();
  }

  void reorderHalls(List<String> ids) {
    for (final (index, id) in ids.indexed) {
      _halls[id]?.order = index;
    }
    _changedHalls();
  }

  /// 只删空展厅。
  void deleteHall(String id) {
    if (_entries.values.any((e) => e.hallId == id)) return;
    if (_halls.remove(id) != null) _changedHalls();
  }

  void _changedHalls() {
    _dirtyIndex = true;
    _changed();
    _timer ??= Timer(saveDelay, () => unawaited(flush()));
  }

  final _marks = <int, Map<int, MuseumMark>>{};

  /// 读过一次才有;界面只查这里。
  Map<int, MuseumMark> marksInMemory(int tid) => _marks[tid] ?? const {};

  Future<Map<int, MuseumMark>> marks(int tid) async {
    if (_marks[tid] case final marks?) return marks;
    final out = <int, MuseumMark>{};
    try {
      final text = await File('${_dir!.path}/t$tid/marks.json').readAsString();
      for (final e in (jsonDecode(text) as Map).entries) {
        final pid = int.tryParse(e.key as String);
        final mark = MuseumMark.fromJson(e.value);
        if (pid != null && mark != null) out[pid] = mark;
      }
    } catch (_) {
      // 记录丢了只少几行说明,下次核对再记。
    }
    return _marks[tid] ??= out;
  }

  /// 读进内存后告诉界面。
  Future<void> loadMarks(int tid) async {
    if (_marks.containsKey(tid) || _entries[tid] == null) return;
    if ((await marks(tid)).isNotEmpty) notifyListeners();
  }

  /// 屏蔽记录和整帖现状一起写;`thread` 项给导出用。
  Future<void> writeMarks(MuseumEntry entry, Map<int, MuseumMark> marks) async {
    if (_entries[entry.tid] != entry) return;
    _marks[entry.tid] = marks;
    final data = {
      for (final e in marks.entries) '${e.key}': e.value.toJson(),
      'thread': entry.status.toJson(),
    };
    await _enqueue(() async {
      if (_entries[entry.tid] != entry) return;
      await _writeAtomic(
        File('${_dir!.path}/t${entry.tid}/marks.json'),
        utf8.encode(jsonEncode(data)),
      );
    });
  }

  /// 搜索在后台直接读这个文件。
  String textPath(int tid) => '${_dir!.path}/t$tid/text.json.gz';

  Future<void> writeText(MuseumEntry entry, Object data) async {
    final packed = await _zipJson(_compute, data);
    await _enqueue(() async {
      if (_entries[entry.tid] != entry) return;
      await _writeAtomic(File(textPath(entry.tid)), packed);
    }, rethrowErrors: true);
  }

  /// 在后台跑;[work] 不能带上仓库本身。
  Future<R> compute<R>(R Function() work) => _compute(work);

  Future<MuseumFloors?> floors(int tid) async {
    final file = File('${_dir!.path}/t$tid/floors.json');
    if (!await file.exists()) return null;
    return MuseumFloors.fromJson(
      (await _decodeJson(_compute, await file.readAsString()) as Map)
          .cast<String, Object?>(),
    );
  }

  Future<void> writeFloors(MuseumEntry entry, MuseumFloors floors) =>
      _enqueue(() async {
        if (_entries[entry.tid] != entry) return;
        await _writeAtomic(
          File('${_dir!.path}/t${entry.tid}/floors.json'),
          await _encodeJson(_compute, floors.toJson()),
        );
      }, rethrowErrors: true);

  /// 已经读进内存的清单,界面算进度用。
  MuseumJob? jobInMemory(int tid) => _jobs[tid];

  void moveTo(int tid, String hallId) {
    final entry = _entries[tid];
    if (entry == null || !_halls.containsKey(hallId)) return;
    entry.hallId = hallId;
    touch(tid);
  }

  Future<MuseumJob> job(int tid) async {
    if (_jobs[tid] case final job?) return job;
    var job = MuseumJob();
    try {
      final text = await File('${_dir!.path}/t$tid/job.json').readAsString();
      job = MuseumJob.fromJson(
        (await _decodeJson(_compute, text) as Map).cast<String, Object?>(),
      );
    } catch (_) {
      // 丢了进度就从头来;已下到的图按网址对得上,不会重下。
      _unreadable.add(tid);
    }
    return _jobs[tid] ??= job;
  }

  /// 藏品还是当初那一件时才写;返回压缩后的大小。
  Future<int> writePage(
    MuseumEntry entry,
    int page,
    String html, {
    DateTime? at,
  }) => writePageFile(entry, museumPageFile(page), html, at: at);

  Future<int> writePageFile(
    MuseumEntry entry,
    String name,
    String html, {
    DateTime? at,
  }) async {
    final saved = (at ?? DateTime.now()).toIso8601String();
    final packed = await _zip(_compute, html);
    await _enqueue(() async {
      if (_entries[entry.tid] != entry) return;
      await _writeAtomic(_pageFile(entry.tid, name), packed);
      await _writeAtomic(_pageTime(entry.tid, name), utf8.encode(saved));
    }, rethrowErrors: true);
    return packed.length;
  }

  File _pageFile(int tid, String name) =>
      File('${_dir!.path}/t$tid/pages/$name.html.gz');

  File _pageTime(int tid, String name) =>
      File('${_dir!.path}/t$tid/pages/$name.at');

  /// 这一页是什么时候存下的:没记过的看文件时间,再不行算入藏那天。
  Future<DateTime?> pageSavedAt(int tid, String name) async {
    try {
      final at = DateTime.tryParse(await _pageTime(tid, name).readAsString());
      if (at != null) return at;
    } on FileSystemException {
      // 早先入藏的没有这个记录。
    }
    try {
      return await _pageFile(tid, name).lastModified();
    } on FileSystemException {
      return _entries[tid]?.archivedAt;
    }
  }

  Future<String> readPage(int tid, int page) =>
      readPageFile(tid, museumPageFile(page));

  Future<String> readPageFile(int tid, String name) async =>
      _unzip(_compute, await _pageFile(tid, name).readAsBytes());

  /// 已经有这张图就直接记一次引用。
  String? linkMedia(MuseumJob job, String url) {
    final key = museumMediaKey(url);
    final media = _media[key];
    if (media == null) return null;
    if (job.linked.add(key)) {
      media.refs++;
      _dirtyIndex = true;
    }
    return key;
  }

  /// 把下好的临时文件收进 media。藏品已移出时丢掉临时文件,返回 null。
  Future<String?> addMedia(
    MuseumEntry entry,
    MuseumJob job,
    String url,
    File temporary, {
    required String ext,
  }) async {
    String? key;
    await _enqueue(() async {
      if (_entries[entry.tid] != entry) {
        await _delete(temporary);
        return;
      }
      key = linkMedia(job, url);
      if (key != null) {
        await _delete(temporary);
        return;
      }
      final next = museumMediaKey(url);
      job.linked.add(next);
      final target = mediaAt(MuseumMedia.pathOf(next, ext))!;
      await target.parent.create(recursive: true);
      final length = await temporary.length();
      await temporary.rename(target.path);
      _media[next] = MuseumMedia(ext: ext, bytes: length, refs: 1);
      _dirtyIndex = true;
      _totalBytes = null;
      key = next;
    });
    return key;
  }

  var _temporaries = 0;

  /// 下载中的临时文件;和 media 同一个文件系统,改名即可收进去。
  Future<File> temporaryFile() async {
    final dir = await Directory(
      '${_dir!.path}/media/tmp',
    ).create(recursive: true);
    return File(
      '${dir.path}/${DateTime.now().microsecondsSinceEpoch}-${_temporaries++}',
    );
  }

  /// 移出:删这一件,引用归零的图一起删。
  Future<void> remove(int tid) async {
    if (_entries.remove(tid) == null) return;
    _jobs.remove(tid);
    _marks.remove(tid);
    _dirtyJobs.remove(tid);
    _dirtyIndex = true;
    _changed();
    await _enqueue(() async {
      // 引用数按剩下各件的清单重算,中途被杀过也不会删错。
      final used = <String, int>{};
      for (final other in _entries.keys.toList()) {
        for (final key in (await job(other)).mediaKeys.toSet()) {
          used[key] = (used[key] ?? 0) + 1;
        }
      }
      // 有一件的清单读不出来,就不知道它用了哪些图:宁可留着占地方。
      final complete = !_unreadable.any(_entries.containsKey);
      for (final key in complete ? _media.keys.toList() : const <String>[]) {
        final media = _media[key]!;
        media.refs = used[key] ?? 0;
        if (media.refs > 0) continue;
        _media.remove(key);
        await _delete(mediaAt(MuseumMedia.pathOf(key, media.ext))!);
      }
      // 同一帖马上又入藏时,新的那件不能被一起删掉。
      if (!_entries.containsKey(tid)) {
        await _delete(Directory('${_dir!.path}/t$tid'));
      }
      _totalBytes = null;
    });
    await flush();
  }

  /// 藏品或清单改过了;索引延后合并写。
  void touch(int tid, {bool notify = true}) {
    _dirtyIndex = true;
    if (_jobs.containsKey(tid)) _dirtyJobs.add(tid);
    if (notify) {
      _changed();
    } else {
      _totalBytes = null;
    }
    _timer ??= Timer(saveDelay, () => unawaited(flush()));
  }

  void _changed() {
    _recent = null;
    _totalBytes = null;
    notifyListeners();
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _enqueue(() async {
      final dir = _dir;
      if (dir == null) return;
      // 先索引后清单:清单里记成下好的图,索引里一定已经有。
      if (_dirtyIndex) {
        _dirtyIndex = false;
        await _writeAtomic(
          File('${dir.path}/index.json'),
          await _encodeJson(_compute, {
            'version': 1,
            'nextNo': _nextNo,
            'items': [for (final e in _entries.values) e.toJson()],
            'halls': [for (final h in _halls.values) h.toJson()],
            'media': {for (final e in _media.entries) e.key: e.value.toJson()},
          }),
        );
      }
      for (final tid in _dirtyJobs.toList()) {
        _dirtyJobs.remove(tid);
        final job = _jobs[tid];
        if (job == null || !_entries.containsKey(tid)) continue;
        await _writeAtomic(
          File('${dir.path}/t$tid/job.json'),
          await _encodeJson(_compute, job.toJson()),
        );
      }
    });
  }

  Future<void> _enqueue(
    Future<void> Function() work, {
    bool rethrowErrors = false,
  }) {
    final done = _io.then((_) => work());
    _io = done.catchError((Object error) {
      // 磁盘满或目录被清掉:记下来,队列继续走。
      AppLog.e('MUSEUM', '写入失败 ${error.runtimeType}');
    });
    return rethrowErrors ? done : _io;
  }

  static Future<void> _writeAtomic(File file, List<int> bytes) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
  }

  static Future<void> _delete(FileSystemEntity target) async {
    try {
      await target.delete(recursive: true);
    } on FileSystemException {
      // 已经不在了。
    }
  }

  void _clearMemory() {
    _dir = null;
    _nextNo = 1;
    _entries.clear();
    _halls.clear();
    _media.clear();
    _jobs.clear();
    _marks.clear();
    _dirtyJobs.clear();
    _unreadable.clear();
    _dirtyIndex = false;
    _timer?.cancel();
    _timer = null;
    _recent = null;
    _totalBytes = null;
  }

  @visibleForTesting
  void resetForTesting({MuseumCompute? compute}) {
    _clearMemory();
    _io = Future<void>.value();
    if (compute != null) _compute = compute;
    notifyListeners();
  }
}
