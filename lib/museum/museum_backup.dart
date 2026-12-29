/// 单个网页和备份包(.chhers)的导出,备份包的导入合并。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/app_log.dart';
import '../models/models.dart';
import '../parser/background_parser.dart';
import '../parser/image_dimensions.dart';
import '../parser/post_note_parser.dart';
import 'museum_export_data.dart';
import 'museum_marks.dart';
import 'museum_models.dart';
import 'museum_rules.dart';
import 'museum_sanitize.dart';
import 'museum_store.dart';
import 'museum_text.dart';
import 'museum_web.dart';
import 'museum_zip.dart';

const museumBackupFormat = 'chhers';
const museumBackupVersion = 1;

/// 送进后台的全部输入:只有路径和纯数据。
class MuseumExportInput {
  const MuseumExportInput({
    required this.root,
    required this.entries,
    required this.halls,
    required this.media,
    required this.target,
    required this.now,
    this.replaced = const {},
  });

  /// archive 目录。
  final String root;
  final List<MuseumEntry> entries;
  final List<MuseumHall> halls;

  /// media 键到相对路径。
  final Map<String, String> media;
  final String target;
  final DateTime now;

  /// 网页用的压缩图:原图路径到压好的那一份。
  final Map<String, String> replaced;

  String? mediaFile(String url) {
    final path = media[museumMediaKey(url)];
    return path == null ? null : '$root/media/$path';
  }

  MuseumExportInput compressed(Map<String, String> replaced) =>
      MuseumExportInput(
        root: root,
        entries: entries,
        halls: halls,
        media: media,
        target: target,
        now: now,
        replaced: replaced,
      );
}

String _mime(String path) => switch (path.split('.').last) {
  'jpg' => 'image/jpeg',
  'png' => 'image/png',
  'gif' => 'image/gif',
  'webp' => 'image/webp',
  _ => 'application/octet-stream',
};

MuseumWebDoc _webDoc(
  MuseumExportInput input,
  MuseumEntry entry,
  MuseumSaved saved,
) => MuseumWebDoc(
  entry: entry,
  posts: saved.posts,
  poll: saved.poll,
  marks: museumReadMarks('${input.root}/t${entry.tid}'),
  exportedAt: input.now,
);

/// 单个 .html:图片内嵌。边生成边写,不在内存里攒整页。返回内嵌了几张图。
int museumWriteWeb(MuseumExportInput input) {
  final entry = input.entries.single;
  final saved = museumReadSaved('${input.root}/t${entry.tid}', entry);
  final file = File(input.target).openSync(mode: FileMode.write);
  final used = <String>{};
  try {
    writeMuseumWeb(file.writeStringSync, _webDoc(input, entry, saved), (url) {
      final original = input.mediaFile(url);
      if (original == null) return null;
      final path = input.replaced[original] ?? original;
      try {
        final data = base64.encode(File(path).readAsBytesSync());
        used.add(original);
        return 'data:${_mime(path)};base64,$data';
      } on FileSystemException {
        return null;
      }
    });
  } finally {
    file.closeSync();
  }
  return used.length;
}

/// 网页会内嵌哪些图:空跑一遍,只记路径。
List<String> museumWebImages(MuseumExportInput input) {
  final entry = input.entries.single;
  final saved = museumReadSaved('${input.root}/t${entry.tid}', entry);
  final used = <String>{};
  writeMuseumWeb((_) {}, _webDoc(input, entry, saved), (url) {
    final path = input.mediaFile(url);
    if (path != null && File(path).existsSync()) used.add(path);
    return null;
  });
  return used.toList();
}

/// 网页里的图最长这么多像素、这个质量;本来就小的原样带。
const museumWebImageEdge = 1280;
const museumWebImageQuality = 75;
const _smallEnough = 200 << 10;

/// 动图和本来就小的不重新编码。
bool museumKeepsOriginal(String path, int bytes, int? longEdge) =>
    path.endsWith('.gif') ||
    (longEdge != null &&
        longEdge <= museumWebImageEdge &&
        bytes <= _smallEnough);

ImageDimensions? _dimensionsOf(File file) {
  final handle = file.openSync();
  try {
    return readImageDimensions(handle.readSync(256 * 1024));
  } finally {
    handle.closeSync();
  }
}

/// 压缩以后每像素大约这么多字节。
const _webBytesPerPixel = .15;

int _webImageBytes(String path) {
  final file = File(path);
  final length = file.lengthSync();
  final size = _dimensionsOf(file);
  if (size == null || museumKeepsOriginal(path, length, size.longEdge)) {
    return length;
  }
  final scale = math.min(1.0, museumWebImageEdge / size.longEdge);
  final pixels = size.width * size.height * scale * scale;
  return math.min(length, (pixels * _webBytesPerPixel).round());
}

/// 弹层上的两个「约 N MB」:按实际要带的东西算。[web] 只在单件时有。
({int web, int backup}) museumExportSizes(MuseumExportInput input) {
  var web = 0;
  if (input.entries.length == 1) {
    for (final path in museumWebImages(input)) {
      web += _webImageBytes(path) * 4 ~/ 3;
    }
    web += input.entries.single.pageBytes;
  }
  final counted = <String>{};
  var backup = 0;
  for (final entry in input.entries) {
    // 页面带一份原文和一份网页。
    backup += entry.pageBytes * 2;
    final home = '${input.root}/t${entry.tid}';
    for (final url in _packedImages(home, entry, _readJob(home)).keys) {
      final file = input.mediaFile(url);
      if (file == null || !counted.add(file)) continue;
      try {
        backup += File(file).lengthSync();
      } on FileSystemException {
        // 文件不在就不带。
      }
    }
  }
  return (web: web, backup: backup);
}

MuseumJob _readJob(String home) {
  try {
    return MuseumJob.fromJson(
      (jsonDecode(File('$home/job.json').readAsStringSync()) as Map)
          .cast<String, Object?>(),
    );
  } catch (_) {
    // 清单丢了:带不走图,正文照样在。
    return MuseumJob();
  }
}

/// 清单里要带走的图:现在存着的楼还在用的,和封面。补存换掉的旧版本
/// 才用过的那些不带。
Map<String, MuseumImage> _packedImages(
  String home,
  MuseumEntry entry,
  MuseumJob job,
) {
  // 没补存过也没并过别的包,就没有换下来的楼,不用解析一遍。
  if (entry.revision == 0) return job.images;
  final used = {
    for (final url in museumPageImages(
      ThreadDetail(
        tid: entry.tid,
        title: entry.title,
        posts: museumReadSaved(home, entry).posts,
        page: const PageInfo(current: 1, hasNext: false),
      ),
    ).keys)
      museumCleanText(url),
    for (final url in job.covers) museumCleanText(url),
  };
  return {
    for (final e in job.images.entries)
      if (used.contains(museumCleanText(e.key)) ||
          (entry.cover != null &&
              e.value.key != null &&
              entry.cover!.contains(e.value.key!)))
        e.key: e.value,
  };
}

/// 备份包里的图按剥过账号信息的网址重新起名。
String _packedPath(String cleanUrl, String path) {
  final key = museumMediaKey(cleanUrl);
  return MuseumMedia.pathOf(key, path.split('.').last);
}

void museumWriteBackup(MuseumExportInput input) {
  final zip = MuseumZipWriter(File(input.target));
  void text(String name, String value) => zip.add(name, utf8.encode(value));
  // 剥过的网址到包里的文件名;内容一样的图只放一份。
  final packed = <String, String>{};
  final bySize = <int, List<(String, File)>>{};
  String pack(String cleanUrl, String path) {
    final name = _packedPath(cleanUrl, path);
    final file = File('${input.root}/media/$path');
    if (!file.existsSync()) return name;
    final bytes = file.readAsBytesSync();
    final same = bySize.putIfAbsent(bytes.length, () => []);
    for (final (other, packedFile) in same) {
      if (_same(packedFile.readAsBytesSync(), bytes)) return other;
    }
    same.add((name, file));
    zip.add('media/$name', bytes, store: true);
    return name;
  }

  final entries = <Map<String, Object?>>[];
  final index = <(MuseumEntry, String, String)>[];
  for (final entry in input.entries) {
    final dir = 't${entry.tid}';
    final home = '${input.root}/$dir';

    final pages = Directory('$home/pages');
    final names = [
      for (final file in pages.listSync(recursive: true))
        if (file is File && file.path.endsWith('.html.gz'))
          file.path.substring(pages.path.length + 1, file.path.length - 8),
    ]..sort();
    for (final name in names) {
      final html = museumSanitizePage(museumPageHtml(home, name));
      zip.add(
        '$dir/pages/$name.html.gz',
        gzip.encode(utf8.encode(html)),
        store: true,
      );
      text(
        '$dir/pages/$name.at',
        museumPageTime(home, name, entry.archivedAt).toIso8601String(),
      );
    }
    for (final name in const ['floors.json', 'marks.json']) {
      final file = File('$home/$name');
      if (file.existsSync()) {
        text('$dir/$name', museumCleanText(file.readAsStringSync()));
      }
    }

    // 清单里的网址就是图的名字,和页面用同一条清理规则。
    var cover = entry.cover;
    final job = _readJob(home);
    final images = <String, MuseumImage>{};
    for (final MapEntry(key: url, value: image) in _packedImages(
      home,
      entry,
      job,
    ).entries) {
      final clean = museumCleanText(url);
      final path = image.key == null ? null : input.media[image.key];
      final next = path == null ? null : packed[clean] ??= pack(clean, path);
      images[clean] = MuseumImage(
        state: image.state,
        content: image.content,
        key: next?.split('/').last.split('.').first,
      );
      if (next != null && path == entry.cover) cover = next;
    }
    text(
      '$dir/job.json',
      jsonEncode(
        MuseumJob(
          totalPages: job.totalPages,
          savedPages: job.savedPages,
          pagesComplete: job.pagesComplete,
          floors: job.floors,
          covers: [for (final url in job.covers) museumCleanText(url)],
          images: images,
        ).toJson(),
      ),
    );
    entries.add({...entry.toJson(), 'cover': cover});

    final saved = museumReadSaved(home, entry);
    final html = StringBuffer();
    writeMuseumWeb(html.write, _webDoc(input, entry, saved), (url) {
      final name = packed[museumCleanText(url)];
      return name == null ? null : '../media/$name';
    });
    text('web/${entry.tid}.html', html.toString());
    final hall = input.halls.where((h) => h.id == entry.hallId).firstOrNull;
    index.add((entry, hall?.name ?? '', 'web/${entry.tid}.html'));
  }
  text(
    'index.json',
    jsonEncode({
      'format': museumBackupFormat,
      'version': museumBackupVersion,
      'exportedAt': input.now.toIso8601String(),
      'halls': [for (final hall in input.halls) hall.toJson()],
      'entries': entries,
    }),
  );
  text('index.html', museumWebIndex(index));
  zip.close();
}

bool _same(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return a.length == b.length;
}

/// 导入时只认这些名字,别的(包括带 .. 的)一概不解。
final _wanted = RegExp(
  r'^(?:index\.json'
  r'|t\d+/(?:pages/(?:[vi]\d+/)?\d{4}\.(?:html\.gz|at)'
  r'|floors\.json|marks\.json|job\.json)'
  r'|media/[0-9a-f]{2}/[0-9a-f]{2}/[0-9a-f]{40}\.[a-z]{3,4})$',
);

/// 解到 [staging],返回 index.json。
Map<String, Object?> museumUnpackBackup(String source, String staging) {
  final zip = MuseumZipReader(File(source));
  try {
    final raw = zip.read('index.json');
    if (raw == null) throw const MuseumZipBroken('no index');
    final index = (jsonDecode(utf8.decode(raw)) as Map).cast<String, Object?>();
    if (index['format'] != museumBackupFormat) {
      throw const MuseumZipBroken('format');
    }
    if ((index['version'] as int) > museumBackupVersion) {
      throw const MuseumZipBroken('version');
    }
    for (final name in zip.names) {
      if (!_wanted.hasMatch(name)) continue;
      File('$staging/$name')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(zip.read(name)!);
    }
    return index;
  } finally {
    zip.close();
  }
}

/// 两份同一帖按楼并起来:本机存着的原文一律不换,只补本机没有的楼,
/// 和本机只剩屏蔽提示、对面还有原文的楼。
({List<MuseumFloor> floors, Set<int> taken}) museumMergeImport(
  MuseumSaved local,
  MuseumSaved incoming,
) {
  final floors = [...local.floors];
  final taken = <int>{};
  final known = {for (final (i, floor) in floors.indexed) floor.pid: i};
  final added = <MuseumFloor>[];
  for (final (i, floor) in incoming.floors.indexed) {
    final at = known[floor.pid];
    if (at == null) {
      added.add(floor);
      taken.add(floor.pid);
    } else if (postSuppression(local.posts[at]) != null &&
        postSuppression(incoming.posts[i]) == null) {
      floors[at] = floor;
      taken.add(floor.pid);
    }
  }
  for (final floor in added) {
    final number = floor.floor;
    final at = number == null
        ? -1
        : floors.indexWhere((f) => f.floor != null && f.floor! > number);
    floors.insert(at < 0 ? floors.length : at, floor);
  }
  return (floors: floors, taken: taken);
}

class MuseumImportResult {
  int added = 0, merged = 0, skipped = 0, failed = 0;
}

// 顶层函数:送进后台的闭包只带路径。
Future<Map<String, Object?>> _unpack(
  MuseumStore store,
  String source,
  String staging,
) {
  final work = _unpackWork(source, staging);
  return store.compute(work);
}

Map<String, Object?> Function() _unpackWork(String source, String staging) =>
    () => museumUnpackBackup(source, staging);

MuseumSaved Function() _readWork(String home, MuseumEntry entry) =>
    () => museumReadSaved(home, entry);

/// 一件藏品存下的全部楼。
Future<MuseumSaved> museumLoadSaved(MuseumStore store, MuseumEntry entry) =>
    store.compute(_readWork('${store.path}/t${entry.tid}', entry));

/// 把备份包并进馆藏。[staging] 是一个用完就删的空目录。
Future<MuseumImportResult> museumImportBackup(
  MuseumStore store,
  File source,
  Directory staging, {
  ParserDispatch? dispatch,
}) async {
  final result = MuseumImportResult();
  final changed = <MuseumEntry>[];
  try {
    final index = await _unpack(store, source.path, staging.path);
    final halls = {
      for (final item in index['halls'] as List)
        (item as Map)['id'] as String: MuseumHall.fromJson(
          item.cast<String, Object?>(),
        ),
    };
    final entries = [
      for (final item in index['entries'] as List)
        MuseumEntry.fromJson((item as Map).cast<String, Object?>()),
    ]..sort((a, b) => a.no.compareTo(b.no));
    for (final entry in entries) {
      final local = store[entry.tid];
      if (local != null && (local.active || local.supplementing)) {
        result.skipped++;
        continue;
      }
      try {
        if (local == null) {
          await _adopt(store, staging.path, entry, halls[entry.hallId]);
          result.added++;
          changed.add(entry);
        } else if (await _merge(store, staging.path, local, entry)) {
          result.merged++;
          changed.add(local);
        } else {
          result.skipped++;
        }
      } catch (_) {
        if (local == null) await store.remove(entry.tid);
        result.failed++;
      }
    }
    await store.flush();
    // 搜索用的文字不随包走,这里重抽;抽不成,搜到它时会再补。
    if (dispatch != null) {
      for (final entry in changed) {
        try {
          await buildMuseumText(store, entry, dispatch);
        } catch (error) {
          AppLog.w('MUSEUM', '抽字失败 tid=${entry.tid} ${error.runtimeType}');
        }
      }
    }
  } finally {
    try {
      await staging.delete(recursive: true);
    } on FileSystemException {
      // 留给系统清缓存。
    }
  }
  return result;
}

Future<MuseumJob> _stagedJob(String home) async {
  final file = File('$home/job.json');
  if (!await file.exists()) return MuseumJob();
  return MuseumJob.fromJson(
    (jsonDecode(await file.readAsString()) as Map).cast<String, Object?>(),
  );
}

/// 把包里这件用到的图收进 media,记上引用。
Future<void> _takeImages(
  MuseumStore store,
  String staging,
  MuseumEntry entry,
  MuseumJob into,
  MuseumJob from, {
  required bool Function(String url) wanted,
}) async {
  for (final MapEntry(key: url, value: image) in from.images.entries) {
    if (!wanted(url)) continue;
    final existing = into.images[url];
    if (existing?.key != null) continue;
    final next = MuseumImage(content: image.content);
    into.images[url] = next;
    next.key = store.linkMedia(into, url);
    final key = image.key;
    if (next.key == null && key != null) {
      final directory = Directory(
        '$staging/media/${key.substring(0, 2)}/${key.substring(2, 4)}',
      );
      final packed = await directory.exists()
          ? await directory
                .list()
                .where((f) => f is File && f.path.contains('/$key.'))
                .cast<File>()
                .toList()
          : const <File>[];
      if (packed.isNotEmpty) {
        final temporary = await packed.first.copy(
          (await store.temporaryFile()).path,
        );
        next.key = await store.addMedia(
          entry,
          into,
          url,
          temporary,
          ext: packed.first.path.split('.').last,
        );
      }
    }
    next.state = next.key == null
        ? MuseumImageState.failed
        : MuseumImageState.done;
  }
  entry
    ..images = into.contentImages
    ..missingImages = into.contentFailed
    ..imageBytes = into.mediaKeys.toSet().fold(
      0,
      (sum, key) => sum + store.mediaBytes(key),
    );
}

Future<void> _adopt(
  MuseumStore store,
  String staging,
  MuseumEntry entry,
  MuseumHall? hall,
) async {
  final home = '$staging/t${entry.tid}';
  final saved = await _stagedJob(home);
  final job = MuseumJob(
    totalPages: saved.totalPages,
    savedPages: saved.savedPages,
    pagesComplete: saved.pagesComplete,
    floors: saved.floors,
    covers: saved.covers,
  );
  final cover = entry.cover;
  entry
    ..job = entry.job == MuseumJobState.failed
        ? MuseumJobState.failed
        : MuseumJobState.done
    ..supplementing = false
    ..cover = null
    ..pageBytes = 0;
  await store.adopt(entry, job, hall);
  final pages = Directory('$home/pages');
  await for (final file in pages.list(recursive: true)) {
    if (file is! File || !file.path.endsWith('.html.gz')) continue;
    final name = file.path.substring(
      pages.path.length + 1,
      file.path.length - 8,
    );
    entry.pageBytes += await store.writePageFile(
      entry,
      name,
      museumPageHtml(home, name),
      at: museumPageTime(home, name, entry.archivedAt),
    );
  }
  final floors = File('$home/floors.json');
  if (await floors.exists()) {
    await store.writeFloors(
      entry,
      MuseumFloors.fromJson(
        (jsonDecode(await floors.readAsString()) as Map)
            .cast<String, Object?>(),
      ),
    );
  }
  final marks = museumReadMarks(home);
  if (marks.isNotEmpty) await store.writeMarks(entry, marks);
  await _takeImages(store, staging, entry, job, saved, wanted: (_) => true);
  final key = cover?.split('/').last.split('.').first;
  if (key != null) entry.cover = store.mediaPath(key);
  store.touch(entry.tid);
}

/// 有东西补进来返回 true。
Future<bool> _merge(
  MuseumStore store,
  String staging,
  MuseumEntry local,
  MuseumEntry incoming,
) async {
  final tid = local.tid;
  final home = '${store.path}/t$tid';
  final from = '$staging/t$tid';
  final mine = await store.compute(_readWork(home, local));
  final theirs = await store.compute(_readWork(from, incoming));
  final merged = museumMergeImport(mine, theirs);
  if (merged.taken.isEmpty) return false;

  final revision = local.revision + 1;
  final names = <String, String>{};
  final floors = <MuseumFloor>[];
  for (final floor in merged.floors) {
    if (!merged.taken.contains(floor.pid)) {
      floors.add(floor);
      continue;
    }
    var name = names[floor.file];
    if (name == null) {
      name = names[floor.file] =
          'v$revision/${museumPageFile(names.length + 1)}';
      local.pageBytes += await store.writePageFile(
        local,
        name,
        museumPageHtml(from, floor.file),
        at: museumPageTime(from, floor.file, incoming.archivedAt),
      );
    }
    floors.add(floor.inFile(name));
  }
  await store.writeFloors(local, MuseumFloors(revision, floors));

  final marks = {...await store.marks(tid)};
  final theirMarks = museumReadMarks(from);
  for (final pid in merged.taken) {
    final mark = theirMarks[pid];
    if (mark == null) {
      marks.remove(pid);
    } else {
      marks[pid] = mark;
    }
  }
  await store.writeMarks(local, marks);

  final urls = <String>{};
  for (final (i, post) in theirs.posts.indexed) {
    if (merged.taken.contains(theirs.floors[i].pid)) {
      urls.addAll(_imagesOf(post));
    }
  }
  final job = await store.job(tid);
  await _takeImages(
    store,
    staging,
    local,
    job,
    await _stagedJob(from),
    wanted: urls.contains,
  );
  job.floors.addAll(floors.map((floor) => floor.pid));
  local
    ..revision = revision
    ..floors = floors.length;
  store.touch(tid);
  return true;
}

/// 一楼里用到的图:正文、引用、表情、头像。
Iterable<String> _imagesOf(Post post) sync* {
  if (post.avatarUrl case final url?) yield url;
  Iterable<String> blocks(List<ContentBlock> content) sync* {
    for (final block in content) {
      switch (block) {
        case ImageBlock(:final url):
          yield url;
        case QuoteBlock(:final children):
          yield* blocks(children);
        case TextBlock(:final nodes):
          yield* nodes.whereType<InlineSmiley>().map((n) => n.url);
        case DividerBlock() || SiteLinkBlock() || BilibiliBlock():
          break;
      }
    }
  }

  yield* blocks(post.content);
  yield* post.comments.map((c) => c.avatarUrl).nonNulls;
  yield* post.rating?.entries.map((r) => r.avatarUrl).nonNulls ?? const [];
}
