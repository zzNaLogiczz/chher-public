/// 导出用到的纯函数:在后台读藏品、文件名。
library;

import 'dart:convert';
import 'dart:io';

import '../models/models.dart';
import '../models/poll.dart';
import '../parser/thread_parser.dart';
import 'museum_marks.dart';
import 'museum_models.dart';

/// 一件藏品存下的楼,连同每楼所在的页面文件。
class MuseumSaved {
  const MuseumSaved(this.floors, this.posts, this.poll);

  final List<MuseumFloor> floors;

  /// 和 [floors] 一一对应。
  final List<Post> posts;
  final ThreadPoll? poll;
}

DateTime museumPageTime(String home, String name, DateTime fallback) {
  try {
    final at = DateTime.tryParse(
      File('$home/pages/$name.at').readAsStringSync(),
    );
    if (at != null) return at;
  } on FileSystemException {
    // 早先入藏的没有这个记录。
  }
  try {
    return File('$home/pages/$name.html.gz').lastModifiedSync();
  } on FileSystemException {
    return fallback;
  }
}

String museumPageHtml(String home, String name) => utf8.decode(
  gzip.decode(File('$home/pages/$name.html.gz').readAsBytesSync()),
);

/// [home] 是藏品目录 `t<tid>`。同步读和解析,放在后台跑。
MuseumSaved museumReadSaved(String home, MuseumEntry entry) {
  final parsed = <String, ThreadDetail>{};
  ThreadDetail open(String name) => parsed[name] ??= parseThread(
    museumPageHtml(home, name),
    tid: entry.tid,
    fallbackPage: int.tryParse(name.split('/').last) ?? 1,
    savedAt: museumPageTime(home, name, entry.archivedAt),
  );
  final floors = <MuseumFloor>[];
  final posts = <Post>[];
  final manifest = File('$home/floors.json');
  if (manifest.existsSync()) {
    final saved = MuseumFloors.fromJson(
      (jsonDecode(manifest.readAsStringSync()) as Map).cast<String, Object?>(),
    );
    for (final floor in saved.posts) {
      final post = open(
        floor.file,
      ).posts.where((p) => p.pid == floor.pid).firstOrNull;
      if (post == null) continue;
      floors.add(floor);
      posts.add(post);
    }
  } else {
    final seen = <int>{};
    for (var page = 1; page <= entry.pages; page++) {
      final name = museumPageFile(page);
      for (final post in open(name).posts) {
        if (!seen.add(post.pid)) continue;
        floors.add(
          MuseumFloor(
            pid: post.pid,
            floor: post.floorIsKnown ? post.floor : null,
            authorUid: post.authorUid,
            file: name,
          ),
        );
        posts.add(post);
      }
    }
  }
  final first = floors.isEmpty ? null : parsed[floors.first.file];
  return MuseumSaved(floors, posts, first?.poll);
}

Map<int, MuseumMark> museumReadMarks(String home) {
  final out = <int, MuseumMark>{};
  try {
    final data = jsonDecode(File('$home/marks.json').readAsStringSync()) as Map;
    for (final e in data.entries) {
      final pid = int.tryParse(e.key as String);
      final mark = MuseumMark.fromJson(e.value);
      if (pid != null && mark != null) out[pid] = mark;
    }
  } catch (_) {
    // 记录没了只少几行说明。
  }
  return out;
}

final _unsafeName = RegExp(r'[\\/:*?"<>|\x00-\x1f]+');

/// 「馆藏-No.0129-标题.jpg」;[suffix] 不受标题长度截断。
String museumFileName(String stem, String extension, {String suffix = ''}) {
  final clean = stem.replaceAll(_unsafeName, ' ').trim();
  // 文件名有字节上限,中文按三字节算。
  final short = String.fromCharCodes(clean.runes.take(40)).trim();
  return '${short.isEmpty ? '馆藏' : short}$suffix.$extension';
}
