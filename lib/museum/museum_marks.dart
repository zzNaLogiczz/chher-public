/// marks.json 和 floors.json:每楼的屏蔽记录,补存之后按楼阅读的清单。
library;

enum MuseumMarkKind { suppressed, deleted, shortened }

/// 某一楼在论坛上变了。只记下来,不改已经存的内容。
class MuseumMark {
  const MuseumMark({
    required this.kind,
    this.reason,
    required this.foundAt,
    this.atCapture = false,
  });

  final MuseumMarkKind kind;

  /// author / admin
  final String? reason;
  final DateTime foundAt;

  /// 入藏时就是这样,没存下原文。
  final bool atCapture;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'reason': reason,
    'foundAt': foundAt.toIso8601String(),
    'atCapture': atCapture,
  };

  static MuseumMark? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = MuseumMarkKind.values
        .where((k) => k.name == json['kind'])
        .firstOrNull;
    if (kind == null) return null;
    return MuseumMark(
      kind: kind,
      reason: json['reason'] as String?,
      foundAt:
          DateTime.tryParse(json['foundAt'] as String? ?? '') ?? DateTime(1970),
      atCapture: json['atCapture'] == true,
    );
  }
}

/// 一楼存在哪个页面文件里。
class MuseumFloor {
  const MuseumFloor({
    required this.pid,
    this.floor,
    this.authorUid,
    required this.file,
  });

  final int pid;
  final int? floor;
  final String? authorUid;

  /// pages/ 下的名字,不带扩展名:0001、v1/0003。
  final String file;

  MuseumFloor inFile(String file) =>
      MuseumFloor(pid: pid, floor: floor, authorUid: authorUid, file: file);

  List<Object?> toJson() => [pid, floor, authorUid, file];

  factory MuseumFloor.fromJson(List<Object?> json) => MuseumFloor(
    pid: json[0] as int,
    floor: json[1] as int?,
    authorUid: json[2] as String?,
    file: json[3] as String,
  );
}

/// floors.json。没有它时藏品就按 pages/ 一页页读。
class MuseumFloors {
  const MuseumFloors(this.revision, this.posts);

  /// 第几次补存。
  final int revision;
  final List<MuseumFloor> posts;

  Map<String, Object?> toJson() => {
    'revision': revision,
    'posts': [for (final post in posts) post.toJson()],
  };

  factory MuseumFloors.fromJson(Map<String, Object?> json) =>
      MuseumFloors(json['revision'] as int, [
        for (final post in json['posts'] as List)
          MuseumFloor.fromJson((post as List).cast<Object?>()),
      ]);
}

String museumPageFile(int page) => '$page'.padLeft(4, '0');
