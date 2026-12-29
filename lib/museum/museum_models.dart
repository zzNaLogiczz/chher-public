/// 馆藏的落盘结构:index.json 的藏品与展厅、每件的 job.json。
library;

/// 只存楼主时读的是楼主分页。
enum MuseumScope { all, author }

/// 入藏进度。paused 只因为 App 退到后台,下次照样接着下。
enum MuseumJobState { running, paused, failed, done }

/// 论坛上的现状;M1 只会写 ok,其余留给核对功能。
enum MuseumStatusState { ok, part, banned, gone }

T _named<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.where((v) => v.name == name).firstOrNull ?? fallback;

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

int _int(Object? value, [int fallback = 0]) => value is int ? value : fallback;

class MuseumStatus {
  const MuseumStatus({
    this.state = MuseumStatusState.ok,
    this.reason,
    this.foundAt,
    this.checkedAt,
    this.blocked = 0,
  });

  final MuseumStatusState state;

  /// 入藏后被屏蔽的楼数。
  final int blocked;

  /// 整帖看不到了,进特展。
  bool get lost =>
      state == MuseumStatusState.banned || state == MuseumStatusState.gone;

  /// author / admin / deleted / noperm
  final String? reason;
  final DateTime? foundAt, checkedAt;

  Map<String, Object?> toJson() => {
    'state': state.name,
    'reason': reason,
    'foundAt': foundAt?.toIso8601String(),
    'checkedAt': checkedAt?.toIso8601String(),
    'blocked': blocked,
  };

  factory MuseumStatus.fromJson(Object? json) => json is! Map
      ? const MuseumStatus()
      : MuseumStatus(
          state: _named(
            MuseumStatusState.values,
            json['state'],
            MuseumStatusState.ok,
          ),
          reason: json['reason'] as String?,
          foundAt: _date(json['foundAt']),
          checkedAt: _date(json['checkedAt']),
          blocked: _int(json['blocked']),
        );
}

class MuseumHall {
  MuseumHall({
    required this.id,
    required this.name,
    required this.forums,
    required this.order,
  });

  final String id;
  String name;
  final List<int> forums;
  int order;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'forums': forums,
    'order': order,
  };

  factory MuseumHall.fromJson(Map<String, Object?> json) => MuseumHall(
    id: json['id'] as String,
    name: json['name'] as String,
    forums: [
      for (final fid in json['forums'] as List? ?? const [])
        if (fid is int) fid,
    ],
    order: _int(json['order']),
  );
}

/// 一件藏品。
class MuseumEntry {
  MuseumEntry({
    required this.tid,
    this.no = 0,
    required this.title,
    this.fid,
    this.forumName,
    this.author = '',
    this.authorUid,
    this.postedAt,
    required this.archivedAt,
    this.scope = MuseumScope.all,
    this.pages = 0,
    this.floors = 0,
    this.images = 0,
    this.pageBytes = 0,
    this.imageBytes = 0,
    this.cover,
    this.excerpt,
    this.excerptRule = 1,
    this.hallId = '',
    this.status = const MuseumStatus(),
    this.newReplies = 0,
    this.job = MuseumJobState.running,
    this.missingImages = 0,
    this.replyCount,
    this.supplementing = false,
    this.revision = 0,
    this.savedAt,
  });

  final int tid;

  /// 入藏编号,移出后不复用。
  int no;
  String title;
  int? fid;
  String? forumName;
  String author;
  String? authorUid;
  DateTime? postedAt;
  final DateTime archivedAt;
  final MuseumScope scope;
  int pages, floors, images, pageBytes, imageBytes;

  /// 相对 media/ 的路径。
  String? cover;
  String? excerpt;

  /// [excerpt] 是按哪版规则挑的。
  int excerptRule;
  String hallId;
  MuseumStatus status;
  int newReplies;
  MuseumJobState job;
  int missingImages;

  /// 存下内容时论坛上的回复数,算「多了几条」用。
  int? replyCount;

  /// 正在补存;重启后接着做。
  bool supplementing;

  /// 补存过几次;藏品页据此重开。
  int revision;

  /// 最后一次补存的时间。
  DateTime? savedAt;

  int get bytes => pageBytes + imageBytes;

  /// 还在下或排着队。
  bool get active =>
      job == MuseumJobState.running || job == MuseumJobState.paused;

  Map<String, Object?> toJson() => {
    'tid': tid,
    'no': no,
    'title': title,
    'fid': fid,
    'forumName': forumName,
    'author': author,
    'authorUid': authorUid,
    'postedAt': postedAt?.toIso8601String(),
    'archivedAt': archivedAt.toIso8601String(),
    'scope': scope.name,
    'pages': pages,
    'floors': floors,
    'images': images,
    'bytes': bytes,
    'pageBytes': pageBytes,
    'imageBytes': imageBytes,
    'cover': cover,
    'excerpt': excerpt,
    'excerptRule': excerptRule,
    'hallId': hallId,
    'status': status.toJson(),
    'newReplies': newReplies,
    'job': job.name,
    'missingImages': missingImages,
    'replyCount': replyCount,
    'supplementing': supplementing,
    'revision': revision,
    'savedAt': savedAt?.toIso8601String(),
  };

  factory MuseumEntry.fromJson(Map<String, Object?> json) => MuseumEntry(
    tid: json['tid'] as int,
    no: _int(json['no']),
    title: json['title'] as String? ?? '',
    fid: json['fid'] as int?,
    forumName: json['forumName'] as String?,
    author: json['author'] as String? ?? '',
    authorUid: json['authorUid'] as String?,
    postedAt: _date(json['postedAt']),
    archivedAt: _date(json['archivedAt']) ?? DateTime(1970),
    scope: _named(MuseumScope.values, json['scope'], MuseumScope.all),
    pages: _int(json['pages']),
    floors: _int(json['floors']),
    images: _int(json['images']),
    pageBytes: _int(json['pageBytes']),
    imageBytes: _int(json['imageBytes']),
    cover: json['cover'] as String?,
    excerpt: json['excerpt'] as String?,
    excerptRule: _int(json['excerptRule'], 1),
    hallId: json['hallId'] as String? ?? '',
    status: MuseumStatus.fromJson(json['status']),
    newReplies: _int(json['newReplies']),
    job: _named(MuseumJobState.values, json['job'], MuseumJobState.failed),
    missingImages: _int(json['missingImages']),
    replyCount: json['replyCount'] as int?,
    supplementing: json['supplementing'] == true,
    revision: _int(json['revision']),
    savedAt: _date(json['savedAt']),
  );
}

/// 去重后的一张图:多件共用,refs 归零才删。
class MuseumMedia {
  MuseumMedia({required this.ext, required this.bytes, this.refs = 0});

  final String ext;
  final int bytes;
  int refs;

  static String pathOf(String key, String ext) =>
      '${key.substring(0, 2)}/${key.substring(2, 4)}/$key.$ext';

  Map<String, Object?> toJson() => {'ext': ext, 'bytes': bytes, 'refs': refs};

  factory MuseumMedia.fromJson(Map<String, Object?> json) => MuseumMedia(
    ext: json['ext'] as String? ?? 'img',
    bytes: _int(json['bytes']),
    refs: _int(json['refs']),
  );
}

enum MuseumImageState { pending, done, failed }

class MuseumImage {
  MuseumImage({
    this.state = MuseumImageState.pending,
    this.content = false,
    this.key,
  });

  MuseumImageState state;

  /// 正文图;头像和表情不计入「图」数。
  bool content;

  /// media 里的键,下到了才有。
  String? key;

  Map<String, Object?> toJson() => {
    's': state.name,
    if (content) 'c': true,
    'k': ?key,
  };

  factory MuseumImage.fromJson(Map<String, Object?> json) => MuseumImage(
    state: _named(MuseumImageState.values, json['s'], MuseumImageState.pending),
    content: json['c'] == true,
    key: json['k'] as String?,
  );
}

/// job.json:断点续传需要的一切。
class MuseumJob {
  MuseumJob({
    this.totalPages = 1,
    this.savedPages = 0,
    this.pagesComplete = false,
    Set<int>? floors,
    List<String>? covers,
    Map<String, MuseumImage>? images,
  }) : floors = floors ?? {},
       covers = covers ?? [],
       images = images ?? {};

  int totalPages;

  /// 从第 1 页起连续存好的页数。
  int savedPages;
  bool pagesComplete;

  /// 存到的楼(pid)。
  final Set<int> floors;

  /// 封面候选,按「主楼在前、楼主后面的楼在后」排列。
  final List<String> covers;
  final Map<String, MuseumImage> images;

  int get contentImages => images.values.where((i) => i.content).length;
  int get contentDone => images.values
      .where((i) => i.content && i.state == MuseumImageState.done)
      .length;
  int get contentFailed => images.values
      .where((i) => i.content && i.state == MuseumImageState.failed)
      .length;

  Iterable<String> get mediaKeys => images.values.map((i) => i.key).nonNulls;

  /// 这一件已经记过引用的键。
  late final Set<String> linked = mediaKeys.toSet();

  Map<String, Object?> toJson() => {
    'totalPages': totalPages,
    'savedPages': savedPages,
    'pagesComplete': pagesComplete,
    'floors': floors.toList(),
    'covers': covers,
    'images': {for (final e in images.entries) e.key: e.value.toJson()},
  };

  factory MuseumJob.fromJson(Map<String, Object?> json) => MuseumJob(
    totalPages: _int(json['totalPages'], 1),
    savedPages: _int(json['savedPages']),
    pagesComplete: json['pagesComplete'] == true,
    floors: {
      for (final pid in json['floors'] as List? ?? const [])
        if (pid is int) pid,
    },
    covers: [
      for (final url in json['covers'] as List? ?? const [])
        if (url is String) url,
    ],
    images: {
      for (final e in (json['images'] as Map? ?? const {}).entries)
        e.key as String: MuseumImage.fromJson(
          (e.value as Map).cast<String, Object?>(),
        ),
    },
  );
}
