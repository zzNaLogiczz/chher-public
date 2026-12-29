// 馆藏测试用的合成论坛和图片,不联网。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chh_app/museum/museum_downloader.dart';
import 'package:chh_app/museum/museum_media.dart';
import 'package:chh_app/museum/museum_store.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';

import 'inline_forum_parser.dart';

Future<R> inlineCompute<R>(R Function() work) async => work();

const opUid = '1001';

String imageUrl(String name) => 'https://img.example.invalid/$name';

class FakePost {
  const FakePost(
    this.pid,
    this.floor, {
    this.uid = opUid,
    this.author = '示例作者甲',
    this.text = '这是一段足够长的合成正文内容。',
    this.images = const [],
    this.notice,
  });

  /// 有它时这一楼只剩站点的提示,没有正文。
  final String? notice;
  final int pid, floor;
  final String uid, author, text;
  final List<String> images;

  String get _body =>
      '<td id="postmessage_$pid"><p>$text</p>'
      '${images.map((url) => '<img src="$url" zoomfile="$url">').join()}'
      '</td>';

  String get html =>
      '''
<div id="post_$pid"><table id="pid$pid"><tr>
<td><div class="authi"><strong><a href="space-uid-$uid.html">$author</a></strong></div>
<div class="avatar"><img src="${imageUrl('avatar-$uid.png')}"></div>
<em id="authorposton$pid">发表于 2026-12-06 21:14</em>
<a id="postnum$pid">$floor#</a></td>
${notice == null ? _body : '<td class="pct"><div class="locked">提示: <em>$notice</em></div></td>'}</tr></table></div>''';
}

String fakePage({
  required int tid,
  required int page,
  required int totalPages,
  required List<FakePost> posts,
  int? replies,
}) {
  final pager = totalPages <= 1
      ? '<strong>1</strong>'
      : [
          for (var i = 1; i <= totalPages && i <= 10; i++)
            i == page ? '<strong>$i</strong>' : '<a href="#">$i</a>',
          '<label><span title="共 $totalPages 页"> / $totalPages 页</span></label>',
          if (page < totalPages) '<a href="#" class="nxt">下一页</a>',
        ].join();
  return '''
<!doctype html><html><head><meta charset="utf-8"><title>示例论坛</title></head><body>
<div id="pt"><a href="forum-290-1.html">桌搭</a><a href="thread-$tid-1-1.html">合成帖子</a></div>
<h1 id="thread_subject">合成藏品 $tid</h1>
<div id="postlist">${replies == null ? '' : '<div class="hm">查看: 100 | 回复: $replies</div>'}${posts.map((post) => post.html).join()}</div>
<form id="fastpostform" action="forum.php?mod=post&amp;action=reply&amp;tid=$tid&amp;fid=290">
<input type="hidden" name="formhash" value="synthetic"><textarea name="message"></textarea></form>
<div class="pgs"><div class="pg">$pager</div></div>
</body></html>''';
}

/// 按网址里的帖号、页号、作者回页面;记录请求时间和并发。
class FakeForum extends ChhFetcher {
  FakeForum(this.threads);

  /// tid -> 每页的楼。
  final Map<int, List<List<FakePost>>> threads;
  final requests = <Uri>[];
  final times = <DateTime>[];
  int active = 0, peak = 0;

  /// 返回 false 时这一次请求被拦(质询页)。
  bool Function(int tid, int page)? allow;

  /// 返回 true 时给一页认得出是论坛、但读不出楼层的内容。
  bool Function(int tid, int page)? broken;

  /// tid -> 站点的提示页(帖子看不到了)。
  final messages = <int, String>{};
  final replies = <int, int>{};

  /// 某一页要等它放行。
  Future<void>? Function(int tid, int page)? gate;

  @override
  String get name => 'fake-museum';

  static (int, int, String?) parse(Uri url) {
    final path = RegExp(r'thread-(\d+)-(\d+)-').firstMatch(url.path);
    if (path != null) {
      return (int.parse(path[1]!), int.parse(path[2]!), null);
    }
    return (
      int.parse(url.queryParameters['tid']!),
      int.parse(url.queryParameters['page']!),
      url.queryParameters['authorid'],
    );
  }

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    requests.add(url);
    times.add(DateTime.now());
    active++;
    if (active > peak) peak = active;
    try {
      final (tid, page, author) = parse(url);
      await gate?.call(tid, page);
      if (allow?.call(tid, page) == false) {
        return const ChhResponse(
          200,
          '<html><head><title></title></head>'
          '<body><script>EO_Bot_Ssid</script></body></html>',
        );
      }
      if (broken?.call(tid, page) == true) {
        return const ChhResponse(
          200,
          '<html><head><title>x</title></head>'
          '<body><div id="wp"></div></body></html>',
        );
      }
      if (messages[tid] case final message?) {
        return ChhResponse(
          200,
          '<html><head><title>提示信息</title></head><body><div id="wp">'
          '<div id="messagetext"><p>$message</p></div></div></body></html>',
        );
      }
      var pages = threads[tid]!;
      if (author != null) {
        pages = [
          for (final posts in pages)
            if (posts.any((p) => p.uid == author))
              [...posts.where((p) => p.uid == author)],
        ];
      }
      return ChhResponse(
        200,
        fakePage(
          tid: tid,
          page: math.min(page, pages.length),
          totalPages: pages.length,
          // 超出末页时论坛给末页。
          posts: pages[math.min(page, pages.length) - 1],
          replies: replies[tid],
        ),
      );
    } finally {
      active--;
    }
  }
}

/// 只有文件头的 PNG,够认格式和尺寸。
Uint8List fakePng(int width, int height) {
  final bytes = ByteData(64);
  const head = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82];
  for (var i = 0; i < head.length; i++) {
    bytes.setUint8(i, head[i]);
  }
  bytes
    ..setUint32(16, width)
    ..setUint32(20, height);
  return bytes.buffer.asUint8List();
}

class FakeImages implements MuseumImageFetcher {
  final requests = <String>[];
  final sizes = <String, (int, int)>{};

  /// 要真能解码的图时,给它整个文件内容。
  final bytes = <String, Uint8List>{};
  int active = 0, peak = 0;

  /// 返回 false 时这一次下载失败。
  bool Function(String url)? allow;
  Future<void>? Function(String url)? gate;

  @override
  Future<void> download(String url, File target) async {
    requests.add(url);
    active++;
    if (active > peak) peak = active;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await gate?.call(url);
      if (allow?.call(url) == false) throw const HttpException('offline');
      final (width, height) = sizes[url] ?? (800, 600);
      await target.writeAsBytes(bytes[url] ?? fakePng(width, height));
    } finally {
      active--;
    }
  }
}

class MuseumHarness {
  MuseumHarness._(this.dir, this.forum, this.images);

  final Directory dir;
  final FakeForum forum;
  final FakeImages images;

  /// 直连之后的通道;入藏不该用到。
  final fallbacks = <ChhFetcher>[];
  List<Duration> backoff = const [Duration(milliseconds: 20)];
  late MuseumStore store;
  late MuseumDownloader downloader;
  late ChhClient client;
  bool loggedIn = true;

  static Future<MuseumHarness> open(
    Map<int, List<List<FakePost>>> threads, {
    Duration interval = Duration.zero,
  }) async {
    final harness = MuseumHarness._(
      await Directory.systemTemp.createTemp('museum-test-'),
      FakeForum(threads),
      FakeImages(),
    );
    await harness.restart(interval: interval);
    return harness;
  }

  /// 像进程重启那样:新的仓库和任务,同一个目录。
  Future<void> restart({Duration interval = Duration.zero}) async {
    client = ChhClient(
      fetchers: [forum, ...fallbacks],
      threadRequestInterval: Duration.zero,
      dispatchParser: parseForumInline,
    );
    store = MuseumStore(compute: inlineCompute);
    await store.attach(dir);
    downloader = MuseumDownloader(
      store: store,
      client: client,
      images: images,
      now: () => DateTime(2026, 12, 28, 21, 40),
      pageInterval: interval,
      blockedBackoff: backoff,
      loggedIn: () => loggedIn,
    );
  }

  Future<void> archive(int tid) async {
    await downloader.start((await downloader.plan(tid))!);
    await downloader.idle;
  }

  Future<void> close() async {
    await downloader.idle;
    await store.flush();
    await dir.delete(recursive: true);
  }
}

/// 一页:主楼两张图,一个回帖。
List<List<FakePost>> simpleThread(int tid, {int pages = 1}) => [
  for (var page = 1; page <= pages; page++)
    [
      if (page == 1)
        FakePost(
          tid * 100 + 1,
          1,
          images: [imageUrl('$tid-a.jpg'), imageUrl('$tid-b.jpg')],
        )
      else
        FakePost(
          tid * 100 + page * 10,
          page * 10,
          images: [imageUrl('$tid-p$page.jpg')],
        ),
      FakePost(
        tid * 100 + page * 10 + 1,
        page * 10 + 1,
        uid: '2002',
        author: '示例回复者',
      ),
    ],
];
