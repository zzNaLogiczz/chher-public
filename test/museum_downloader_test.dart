import 'dart:async';
import 'dart:io';

import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_reader.dart';
import 'package:chh_app/museum/museum_media.dart';
import 'package:chh_app/core/chh_urls.dart';
import 'package:chh_app/museum/museum_downloader.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';
import 'support/museum_fixture.dart';

Future<void> _until(bool Function() ready) async {
  for (var i = 0; i < 1000 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(ready(), isTrue);
}

void main() {
  late MuseumHarness h;
  Future<MuseumHarness> open(
    Map<int, List<List<FakePost>>> threads, {
    Duration interval = Duration.zero,
  }) async {
    final harness = await MuseumHarness.open(threads, interval: interval);
    addTearDown(harness.close);
    return harness;
  }

  test('页面串行读、间隔够,图片两路,存下页面和图', () async {
    const interval = Duration(milliseconds: 40);
    h = await open({1: simpleThread(1, pages: 3)}, interval: interval);
    final done = <int>[];
    h.downloader.finished.listen((entry) => done.add(entry.tid));
    await h.archive(1);

    expect(h.forum.peak, 1);
    expect(h.forum.requests, hasLength(3));
    for (var i = 1; i < h.forum.times.length; i++) {
      expect(
        h.forum.times[i].difference(h.forum.times[i - 1]),
        greaterThanOrEqualTo(interval - const Duration(milliseconds: 5)),
      );
    }
    expect(h.images.peak, 2);
    final entry = h.store[1]!;
    expect(done, [1]);
    expect(entry.job, MuseumJobState.done);
    expect((entry.pages, entry.floors, entry.images), (3, 6, 4));
    expect(entry.title, '合成藏品 1');
    expect(entry.author, '示例作者甲');
    expect(entry.authorUid, opUid);
    expect(entry.fid, 290);
    expect(entry.excerpt, '这是一段足够长的合成正文内容。');
    expect(entry.cover, isNotNull);
    expect(h.store.mediaAt(entry.cover)!.existsSync(), isTrue);
    expect(h.store.imageFile(imageUrl('avatar-2002.png')), isNotNull);
    expect(entry.missingImages, 0);
    // 图按网址去重,一张只下一次。
    expect(h.images.requests.toSet(), hasLength(h.images.requests.length));
  });

  test('封面跳过短边太小的图', () async {
    h = await open({1: simpleThread(1)});
    h.images.sizes[imageUrl('1-a.jpg')] = (2000, 100);
    await h.archive(1);
    expect(
      h.store.imageFile(imageUrl('1-b.jpg'))!.path,
      h.store.mediaAt(h.store[1]!.cover)!.path,
    );
  });

  test('进程重启后接着下,存过的页不再读', () async {
    h = await open({1: simpleThread(1, pages: 3)});
    final hold = Completer<void>();
    h.forum.gate = (tid, page) => page == 3 ? hold.future : null;
    await h.downloader.start((await h.downloader.plan(1))!);
    await _until(() => h.store[1]!.pages == 2);
    await h.downloader.suspend();
    expect(h.store[1]!.job, MuseumJobState.paused);
    hold.complete();
    await h.downloader.idle;
    expect(h.store[1]!.pages, 2);

    h.forum
      ..gate = null
      ..requests.clear();
    await h.restart();
    await h.downloader.restore();
    await h.downloader.idle;
    expect(h.forum.requests.map((u) => FakeForum.parse(u).$2), [3]);
    expect(h.store[1]!.job, MuseumJobState.done);
    expect(h.store[1]!.images, 4);
  });

  test('回到前台接着下', () async {
    h = await open({1: simpleThread(1, pages: 2)});
    final hold = Completer<void>();
    h.forum.gate = (tid, page) => page == 2 ? hold.future : null;
    await h.downloader.start((await h.downloader.plan(1))!);
    await _until(() => h.store[1]!.pages == 1);
    await h.downloader.suspend();
    h.downloader.resume();
    hold.complete();
    await h.downloader.idle;
    expect(h.store[1]!.job, MuseumJobState.done);
    expect(h.store[1]!.pages, 2);
  });

  test('图失败自动重试一次;还失败记下来,点重试补齐', () async {
    h = await open({1: simpleThread(1)});
    var flaky = 0;
    h.images.allow = (url) => switch (url) {
      _ when url.endsWith('1-a.jpg') => ++flaky > 1,
      _ => !url.endsWith('1-b.jpg'),
    };
    await h.archive(1);
    var entry = h.store[1]!;
    expect(entry.job, MuseumJobState.done);
    expect((entry.images, entry.missingImages), (1, 1));
    expect(h.images.requests.where((u) => u.endsWith('1-b.jpg')), hasLength(2));
    await h.restart();
    expect(h.store[1]!.missingImages, 1);

    h.images.allow = null;
    await h.downloader.retry(1);
    await h.downloader.idle;
    entry = h.store[1]!;
    expect((entry.images, entry.missingImages), (2, 0));
  });

  test('页读失败重试一次,还失败停成 failed,可以继续', () async {
    h = await open({1: simpleThread(1, pages: 2)});
    h.forum.broken = (tid, page) => page == 2;
    await h.archive(1);
    expect(h.store[1]!.job, MuseumJobState.failed);
    expect(h.store[1]!.pages, 1);
    expect(
      h.forum.requests.where((u) => FakeForum.parse(u).$2 == 2),
      hasLength(2),
    );
    // 用不了的页没留在缓存里,继续时真的重新请求。
    h.forum
      ..broken = null
      ..requests.clear();
    await h.downloader.retry(1);
    await h.downloader.idle;
    expect(h.forum.requests, hasLength(1));
    expect(h.store[1]!.job, MuseumJobState.done);
    expect(h.store[1]!.pages, 2);
  });

  test('缓存里备用通道换回来的坏页会丢掉,只走直连重读', () async {
    h = await open({1: simpleThread(1, pages: 2)});
    final web = FakeForum({1: simpleThread(1, pages: 2)})
      ..broken = (tid, page) => true;
    h.fallbacks.add(web);
    await h.restart();
    // 阅读时直连被拦、降级换回来的页进了会话缓存。
    h.forum.allow = (tid, page) => false;
    await h.client.getThreadHtml(ChhUrls.thread(1, page: 2), refresh: false);
    expect(web.requests, hasLength(1));
    h.forum
      ..allow = null
      ..requests.clear();
    await h.archive(1);
    expect(h.store[1]!.job, MuseumJobState.done);
    expect(h.store[1]!.pages, 2);
    expect(web.requests, hasLength(1));
  });

  test('被拦不算失败:不碰备用通道,按退避等着接着读', () async {
    h = await open({1: simpleThread(1, pages: 2)});
    final web = FakeForum({1: simpleThread(1, pages: 2)});
    h.fallbacks.add(web);
    h.backoff = const [Duration(milliseconds: 30), Duration(milliseconds: 60)];
    await h.restart();
    var blocks = 0;
    h.forum.allow = (tid, page) => page != 2 || ++blocks > 3;
    final waiting = <bool>[];
    h.downloader.addListener(() => waiting.add(h.downloader.isWaiting(1)));
    await h.archive(1);
    expect(h.store[1]!.job, MuseumJobState.done);
    expect(web.requests, isEmpty);
    expect(waiting, contains(true));
    expect(h.downloader.isWaiting(1), isFalse);
    final times = [
      for (final (i, url) in h.forum.requests.indexed)
        if (FakeForum.parse(url).$2 == 2) h.forum.times[i],
    ];
    expect(times, hasLength(4));
    Duration gap(int i) => times[i + 1].difference(times[i]);
    expect(gap(0), greaterThanOrEqualTo(const Duration(milliseconds: 25)));
    expect(gap(1), greaterThanOrEqualTo(const Duration(milliseconds: 55)));
    expect(gap(2), greaterThanOrEqualTo(const Duration(milliseconds: 55)));
  });

  test('默认节奏:页间隔 1 秒,退避 1、2、5 分钟', () async {
    h = await open({1: simpleThread(1)});
    final downloader = MuseumDownloader(
      store: h.store,
      client: h.client,
      images: h.images,
    );
    expect(downloader.pageInterval, const Duration(seconds: 1));
    expect(downloader.blockedBackoff.map((d) => d.inMinutes), [1, 2, 5]);
    expect(
      ChhClient.defaultThreadRequestInterval,
      const Duration(milliseconds: 300),
    );
  });

  test('等退避时暂停和取消都立刻生效,回前台接着等', () async {
    h = await open({1: simpleThread(1, pages: 2)});
    h.backoff = const [Duration(milliseconds: 80)];
    await h.restart();
    h.forum.allow = (tid, page) => page != 2;
    await h.downloader.start((await h.downloader.plan(1))!);
    await _until(() => h.downloader.isWaiting(1));
    await h.downloader.suspend();
    await h.downloader.idle;
    h.forum
      ..allow = null
      ..requests.clear();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(h.forum.requests, isEmpty);
    h.downloader.resume();
    await h.downloader.idle;
    expect(h.store[1]!.job, MuseumJobState.done);

    h.backoff = const [Duration(minutes: 5)];
    await h.downloader.remove(1);
    await h.restart();
    h.forum.allow = (tid, page) => page != 2;
    h.client.clearCache();
    await h.downloader.start((await h.downloader.plan(1))!);
    await _until(() => h.downloader.isWaiting(1));
    await h.downloader.remove(1);
    await h.downloader.idle.timeout(const Duration(seconds: 2));
  });

  test('暂停后回前台前没有任何新请求,图也不再开下', () async {
    h = await open({
      1: simpleThread(1, pages: 4),
    }, interval: const Duration(milliseconds: 60));
    final hold = Completer<void>();
    h.images
      ..gate = ((url) => hold.future)
      ..allow = ((url) => false);
    await h.downloader.start((await h.downloader.plan(1))!);
    // 第 1 页存好,正在等间隔读第 2 页;两路图都在下。
    await _until(() => h.store[1]!.pages == 1 && h.images.active == 2);
    final pages = h.forum.requests.length;
    final pictures = h.images.requests.length;
    await h.downloader.suspend();
    // 暂停期间这些入口都不能把任务跑起来。
    await h.downloader.restore();
    await h.downloader.retry(1);
    await h.downloader.suspend();
    hold.complete();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await h.downloader.idle;
    expect(h.forum.requests, hasLength(pages));
    expect(h.images.requests, hasLength(pictures));
    expect(h.store[1]!.job, MuseumJobState.paused);
    expect(h.store[1]!.missingImages, 0);

    h.images
      ..gate = null
      ..allow = null;
    h.downloader.resume();
    await h.downloader.idle;
    expect(h.store[1]!.job, MuseumJobState.done);
    expect((h.store[1]!.pages, h.store[1]!.missingImages), (4, 0));
  });

  test('一次一件,后来的排队;取消会删掉已存的部分', () async {
    h = await open({1: simpleThread(1, pages: 2), 2: simpleThread(2)});
    final hold = Completer<void>();
    h.forum.gate = (tid, page) => tid == 1 && page == 2 ? hold.future : null;
    final first = (await h.downloader.plan(1))!;
    final second = (await h.downloader.plan(2))!;
    await h.downloader.start(first);
    await h.downloader.start(second);
    await _until(() => h.store[1]!.pages == 1);
    expect(h.store[2]!.pages, 0);
    expect(h.store[2]!.active, isTrue);

    await _until(() => h.store.imageFile(imageUrl('1-a.jpg')) != null);
    final file = h.store.imageFile(imageUrl('1-a.jpg'))!;
    await h.downloader.remove(1);
    hold.complete();
    await h.downloader.idle;
    expect(file.existsSync(), isFalse);
    expect(h.store[1], isNull);
    expect(Directory('${h.dir.path}/t1').existsSync(), isFalse);
    expect(h.store.imageFile(imageUrl('1-a.jpg')), isNull);
    expect(h.store[2]!.job, MuseumJobState.done);
  });

  test('只存楼主:读楼主分页,本地读得出', () async {
    h = await open({1: simpleThread(1, pages: 2)});
    await h.downloader.start(
      (await h.downloader.plan(1))!,
      scope: MuseumScope.author,
    );
    await h.downloader.idle;
    final entry = h.store[1]!;
    expect(entry.scope, MuseumScope.author);
    expect((entry.pages, entry.floors), (2, 2));
    expect(h.forum.requests.skip(1).map((u) => u.queryParameters['authorid']), [
      opUid,
      opUid,
    ]);
    expect(h.store.imageFile(imageUrl('avatar-2002.png')), isNull);
    final reader = MuseumReader(
      store: h.store,
      tid: 1,
      dispatch: parseForumInline,
    );
    final detail = await reader.loadPage(1, opUid, false);
    expect(detail.posts.map((p) => p.authorUid), [opUid]);
    expect(detail.page.hasNext, isTrue);
  });

  test('超过 50 页算大帖,另估只存楼主', () async {
    h = await open({
      1: [
        simpleThread(1).first,
        for (var i = 2; i <= 51; i++)
          [FakePost(1000 + i, i, uid: '2002', author: '回复者')],
      ],
    });
    final plan = (await h.downloader.plan(1))!;
    expect(plan.estimate.pages, 51);
    // 主楼 2 张单算,回帖没有图。
    expect(plan.estimate.images, 2);
    expect(plan.estimate.isLarge, isTrue);
    expect(plan.authorEstimate!.pages, 1);
    expect(h.store[1], isNull);
  });

  test('本地阅读:只看楼主在本地过滤分页,跳楼按 pid 找页', () async {
    h = await open({
      1: [
        [
          for (var i = 1; i <= 30; i++)
            FakePost(i, i, uid: i.isOdd ? opUid : '2002'),
        ],
        [for (var i = 31; i <= 60; i++) FakePost(i, i, uid: opUid)],
      ],
    });
    await h.archive(1);
    h.forum.requests.clear();
    final reader = MuseumReader(
      store: h.store,
      tid: 1,
      dispatch: parseForumInline,
    );
    final all = await reader.loadPage(2, null, false);
    expect(all.posts.first.floor, 31);
    expect((all.page.current, all.page.hasNext), (2, false));
    final first = await reader.loadPage(1, opUid, false);
    expect(first.posts, hasLength(30));
    expect(first.posts.every((p) => p.authorUid == opUid), isTrue);
    expect(first.page.hasNext, isTrue);
    final second = await reader.loadPage(2, opUid, false);
    expect(second.posts.map((p) => p.floor), [
      for (var i = 46; i <= 60; i++) i,
    ]);
    expect(second.page.hasNext, isFalse);
    await expectLater(reader.loadPage(3, null, false), throwsA(anything));
    final jumped = await reader.loadGoto(
      'https://www.chiphell.com/forum.php?mod=redirect&goto=findpost&ptid=1&pid=45',
    );
    expect(jumped.page.current, 2);
    expect(h.forum.requests, isEmpty);
  });

  test('登录 Cookie 只发给本站的 https 地址', () {
    bool sends(String url) =>
        HttpMuseumImageFetcher.sendsCookieTo(Uri.parse(url));
    expect(sends('https://www.chiphell.com/a.jpg'), isTrue);
    expect(sends('https://static.chiphell.com/a.jpg'), isTrue);
    expect(sends('http://static.chiphell.com/a.jpg'), isFalse);
    expect(sends('https://evilchiphell.com/a.jpg'), isFalse);
    expect(sends('https://img.example.invalid/a.jpg'), isFalse);
  });
}
