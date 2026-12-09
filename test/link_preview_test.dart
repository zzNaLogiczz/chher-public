import 'dart:async';
import 'dart:io';

import 'package:chh_app/core/display_time.dart';
import 'package:chh_app/core/link_target.dart';
import 'package:chh_app/data/link_preview_repository.dart';
import 'package:chh_app/data/portal_repository.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/parser/archiver_parser.dart';
import 'package:flutter_test/flutter_test.dart';

final _archiver = File('test_data/archiver_synthetic.html').readAsStringSync();

const _nav = '''
<div id="nav"><a href="./">社区</a> › <a href="?fid-312.html">自由水世界2024</a></div>''';

const _findPost = '''
<div id="pt" class="bm cl"><div class="z"><a href="./" title="首页">首页</a><em>»</em>
<a href="forum-312-1.html">自由水世界2024</a><em>›</em>
<a href="thread-42-1-1.html">合成楼层标题</a></div></div>
<span id="thread_subject">合成楼层标题</span>
<div id="post_97"><div class="authi"><a href="space-uid-9000.html"><img src="https://example.invalid/op.png" class="user_avatar"></a><a href="space-uid-9000.html" class="xw1">合成楼主</a></div>
<a id="postnum97"> <em>1</em><sup>#</sup></a>
<em id="authorposton97">发表于 2026-12-07 10:00</em></div>
<div id="post_99"><div class="authi"><a href="space-uid-9001.html"><img src="https://example.invalid/reply.png" class="user_avatar"></a><a href="space-uid-9001.html" class="xw1">回复作者</a></div>
<a id="postnum99"> <em>2</em><sup>#</sup></a>
<em id="authorposton99">发表于 2026-12-07 10:20</em></div>''';

final _fullFindPost = '''
<title>合成楼层标题 - Chiphell - 分享与交流用户体验</title>
<div id="thread_subject">合成楼层标题</div>
<div id="pt" class="bm cl"><div class="z"><a href="./" title="首页">首页</a><em>»</em>
<a href="forum-312-1.html">自由水世界2024</a></div></div>
<div id="post_99"><table id="pid99"><a id="postnum99"> <em>2</em><sup>#</sup></a>
<a href="space-uid-9001.html">回复作者</a>
<em id="authorposton99">发表于 2026-12-07 10:20</em></table></div>''';

ThreadLink _thread(int tid, [int? pid]) => pid == null
    ? classifyLink('thread-$tid-1-1.html')! as ThreadLink
    : classifyLink('forum.php?mod=redirect&goto=findpost&ptid=$tid&pid=$pid')!
          as ThreadLink;

class _Fetcher extends ChhFetcher {
  @override
  final String name;
  final ChhResponse response;
  final calls = <Uri>[];
  _Fetcher(this.name, this.response);

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    calls.add(url);
    return response;
  }
}

void main() {
  group('LinkPreviewRepository', () {
    late List<Uri> fetched;
    late Map<String, Completer<String>> pending;
    late DateTime now;
    late LinkPreviewRepository repo;

    setUp(() {
      fetched = [];
      pending = {};
      now = DateTime(2026, 12, 8);
      repo = LinkPreviewRepository(
        fetchHtml: (uri) {
          fetched.add(uri);
          return (pending[uri.toString()] = Completer<String>()).future;
        },
        openArticle: (aid) async => ArticleContent(
          ArticleDetail(
            aid: aid,
            title: '秋季散热器横评',
            categoryName: '散热器',
            metaRaw: '2026-9-30 10:00',
            content: const [],
            page: const PageInfo(current: 1, hasNext: false),
          ),
        ),
        now: () => now,
      );
    });

    test('普通帖读取 Archiver 页并解析版块', () async {
      final future = repo.preview(_thread(900001));
      await Future<void>.delayed(Duration.zero);
      expect(fetched.single.toString(), contains('archiver'));
      pending.values.single.complete('$_nav$_archiver');
      final preview = (await future)!;
      expect(preview.title, startsWith('[ITX]'));
      expect(preview.forum, '自由水世界2024');
      expect(preview.time, DateTime(2026, 1, 2, 3, 4));
      expect(preview.isThread, isTrue);
      expect(preview.author, '示例作者甲');
      expect(preview.floor, isNull);
    });

    test('楼层链接只请求一次 findpost', () async {
      final future = repo.preview(_thread(900001, 99));
      await Future<void>.delayed(Duration.zero);
      expect(fetched.single.queryParameters, {
        'mod': 'redirect',
        'goto': 'findpost',
        'ptid': '900001',
        'pid': '99',
      });
      pending.values.single.complete(_findPost);
      final preview = (await future)!;
      expect(preview.title, '合成楼层标题');
      expect(preview.forum, '自由水世界2024');
      expect(preview.floor, 2);
      expect(preview.author, '合成楼主');
      expect(preview.floorAuthor, '回复作者');
      expect(preview.floorTime, DateTime(2026, 12, 7, 10, 20));
      expect(preview.source(now: now), '昨天');
    });

    test('同时最多 2 个请求，其余排队', () async {
      final futures = [for (var i = 1; i <= 5; i++) repo.preview(_thread(i))];
      await Future<void>.delayed(Duration.zero);
      expect(fetched, hasLength(2));
      pending.values.first.complete(_archiver);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(fetched, hasLength(3));
      for (final completer in pending.values) {
        if (!completer.isCompleted) completer.complete(_archiver);
      }
      await Future<void>.delayed(Duration.zero);
      for (final completer in pending.values) {
        if (!completer.isCompleted) completer.complete(_archiver);
      }
      await Future.wait(futures);
      expect(fetched, hasLength(5));
    });

    test('同一目标并发和重复请求只读一次，结果走缓存', () async {
      final first = repo.preview(_thread(7));
      final second = repo.preview(_thread(7));
      await Future<void>.delayed(Duration.zero);
      pending.values.single.complete(_archiver);
      expect((await first)!.title, (await second)!.title);
      await repo.preview(_thread(7));
      expect(fetched, hasLength(1));
    });

    test('失败结果缓存 5 分钟，之后再试', () async {
      final first = repo.preview(_thread(8));
      await Future<void>.delayed(Duration.zero);
      pending.values.single.completeError(StateError('登录墙'));
      expect(await first, isNull);
      expect(await repo.preview(_thread(8)), isNull);
      expect(fetched, hasLength(1));

      now = now.add(const Duration(minutes: 5, seconds: 1));
      final retry = repo.preview(_thread(8));
      await Future<void>.delayed(Duration.zero);
      expect(fetched, hasLength(2));
      pending.values.last.complete(_archiver);
      expect(await retry, isNotNull);
    });

    test('页面结构不对算失败', () async {
      final future = repo.preview(_thread(9));
      await Future<void>.delayed(Duration.zero);
      pending.values.single.complete('<html><body>抱歉，帖子不存在</body></html>');
      expect(await future, isNull);
    });

    test('文章读取栏目与日期', () async {
      final preview = (await repo.preview(
        classifyLink('article-50001-1.html')!,
      ))!;
      expect(preview.title, '秋季散热器横评');
      expect(preview.category, '散热器');
      expect(preview.time, DateTime(2026, 9, 30, 10));
      expect(preview.isThread, isFalse);
      expect(preview.source(now: now), '9月30日');
    });

    test('文章其实是论坛帖时类型改为帖子', () async {
      final repository = LinkPreviewRepository(
        fetchHtml: (_) async => _archiver,
        openArticle: (_) async => const ThreadContent(900001, '其实是帖子'),
        now: () => now,
      );
      final preview = (await repository.preview(
        classifyLink('article-50002-1.html')!,
      ))!;
      expect(preview.title, '其实是帖子');
      expect(preview.isThread, isTrue);
    });

    test('缓存最多保留 200 个，最久没用的先淘汰', () async {
      final repository = LinkPreviewRepository(
        fetchHtml: (_) async => _archiver,
        openArticle: (_) async => throw UnimplementedError(),
        now: () => now,
      );
      for (var i = 1; i <= 201; i++) {
        await repository.preview(_thread(i));
      }
      expect(repository.cached(_thread(1)), isNull);
      expect(repository.cached(_thread(201)), isNotNull);
    });
  });

  group('只走直连', () {
    late _Fetcher direct;
    late _Fetcher webview;
    late LinkPreviewRepository repository;

    setUp(() {
      direct = _Fetcher('direct', const ChhResponse(567, 'blocked'));
      webview = _Fetcher('webview', ChhResponse(200, _archiver));
      final client = ChhClient(fetchers: [direct, webview]);
      repository = LinkPreviewRepository.live(client, PortalRepository(client));
    });

    test('帖子预览被拦就算失败，不降级到 WebView', () async {
      expect(await repository.preview(_thread(1)), isNull);
      expect(direct.calls, hasLength(1));
      expect(webview.calls, isEmpty);
    });

    test('文章预览同样不降级', () async {
      expect(
        await repository.preview(classifyLink('article-50001-1.html')!),
        isNull,
      );
      expect(webview.calls, isEmpty);
    });
  });

  test('Archiver 和 findpost 解析帖子头数据', () {
    final meta = parseArchiverThread('$_nav$_archiver')!;
    expect(meta.title, startsWith('[ITX]'));
    expect(meta.forum, '自由水世界2024');
    expect(meta.author, '示例作者甲');
    expect(meta.time, DateTime(2026, 1, 2, 3, 4));

    final floor = parseFindPostThread(_findPost, pid: 99)!;
    expect(floor.title, '合成楼层标题');
    expect(floor.forum, '自由水世界2024');
    expect(floor.floor, 2);
    expect(floor.floorAuthor, '回复作者');
    expect(floor.floorTime, DateTime(2026, 12, 7, 10, 20));
    final full = parseFindPostThread(_fullFindPost, pid: 99)!;
    expect(full.title, '合成楼层标题');
    expect(full.forum, '自由水世界2024');
    expect(full.floor, 2);
  });

  test('链接卡出处时间只写到天', () {
    final now = DateTime(2026, 12, 8, 12);
    DateTime format(String raw) => DateTime.parse(raw);
    expect(
      formatDisplayTime(
        at: format('2026-12-08T11:00:00'),
        now: now,
        style: DisplayTimeStyle.yearOnly,
      ),
      '今天',
    );
    expect(
      formatDisplayTime(
        at: format('2026-12-07T11:00:00'),
        now: now,
        style: DisplayTimeStyle.yearOnly,
      ),
      '昨天',
    );
    expect(
      formatDisplayTime(
        at: format('2026-01-06T11:00:00'),
        now: now,
        style: DisplayTimeStyle.yearOnly,
      ),
      '1月6日',
    );
    expect(
      formatDisplayTime(
        at: format('2025-01-06T11:00:00'),
        now: now,
        style: DisplayTimeStyle.yearOnly,
      ),
      '2025年',
    );
  });
}
