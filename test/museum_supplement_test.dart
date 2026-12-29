import 'dart:async';
import 'dart:io';

import 'package:chh_app/museum/museum_marks.dart';
import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';
import 'support/museum_fixture.dart';

const _author = '作者被禁止或删除 内容自动屏蔽';

FakePost _post(int n, {String? notice, String? text}) => FakePost(
  n,
  n,
  uid: n.isOdd ? opUid : '2002',
  text: text ?? '第 $n 楼的正文,写得足够长一点,好看出有没有被改短。',
  notice: notice,
);

List<List<FakePost>> _thread(int posts) => [
  for (var start = 1; start <= posts; start += 3)
    [for (var n = start; n < start + 3 && n <= posts; n++) _post(n)],
];

void main() {
  late MuseumHarness h;
  Future<void> open(List<List<FakePost>> pages, {int? replies}) async {
    h = await MuseumHarness.open({1: pages});
    addTearDown(h.close);
    if (replies != null) h.forum.replies[1] = replies;
    await h.archive(1);
    h.forum.requests.clear();
  }

  List<int> pagesRead() => [
    for (final url in h.forum.requests) FakeForum.parse(url).$2,
  ];

  Future<List<String>> texts() async {
    final reader = MuseumReader(
      store: h.store,
      tid: 1,
      dispatch: parseForumInline,
    );
    final detail = await reader.loadPage(1, null, false);
    return [
      for (final post in detail.posts)
        '${post.pid}:${post.lock?.text ?? post.content.length}',
    ];
  }

  Future<void> supplement() async {
    await h.downloader.supplement(1);
    await h.downloader.idle;
  }

  test('核对只记现状:第 1 页,不写页面;屏蔽和新回复记下来', () async {
    await open(_thread(8), replies: 7);
    final before = File(
      '${h.dir.path}/t1/pages/0001.html.gz',
    ).readAsBytesSync();
    h.forum.threads[1]![0][1] = _post(2, notice: _author);
    h.forum.replies[1] = 10;
    await h.downloader.check(1);
    final entry = h.store[1]!;
    expect(pagesRead(), [1]);
    expect(entry.status.state, MuseumStatusState.part);
    expect(entry.status.blocked, 1);
    expect(entry.newReplies, 3);
    expect((await h.store.marks(1))[2]!.reason, 'author');
    expect(
      File('${h.dir.path}/t1/pages/0001.html.gz').readAsBytesSync(),
      before,
    );
    expect(await h.store.floors(1), isNull);
    // 10 分钟内不再读;「核对全部」照读。
    await h.downloader.check(1);
    expect(pagesRead(), [1]);
    expect(await h.downloader.checkAll(), isTrue);
    expect(pagesRead(), [1, 1]);
  });

  test('主楼屏蔽算整帖;看不到了算消失;被拦时不出声', () async {
    await open(_thread(3));
    h.forum.threads[1]![0][0] = _post(1, notice: '该帖被管理员或版主屏蔽');
    await h.downloader.check(1);
    expect(h.store[1]!.status.state, MuseumStatusState.banned);
    expect(h.store.goneCount, 1);

    h.forum.allow = (tid, page) => false;
    final checked = h.store[1]!.status.checkedAt;
    expect(await h.downloader.check(1, force: true), isFalse);
    expect(h.store[1]!.status.state, MuseumStatusState.banned);
    expect(h.store[1]!.status.checkedAt, checked);
    expect(h.downloader.isWaiting(1), isFalse);

    h.forum
      ..allow = null
      ..messages[1] = '抱歉，指定的主题不存在或已被删除';
    await h.downloader.check(1, force: true);
    expect(h.store[1]!.status.state, MuseumStatusState.gone);
    expect(h.store[1]!.status.reason, 'deleted');
    expect(await texts(), hasLength(3));
  });

  test('没登录不核对;要登录、没权限的提示不记消失', () async {
    await open(_thread(3));
    h.loggedIn = false;
    await h.downloader.check(1);
    expect(await h.downloader.checkAll(), isFalse);
    expect(h.forum.requests, isEmpty);
    expect(h.store[1]!.status.checkedAt, isNull);

    // 登录着却弹出登录墙:跳过。
    h.loggedIn = true;
    h.forum.messages[1] = '您需要先登录才能继续本操作';
    await h.downloader.check(1, force: true);
    expect(pagesRead(), [1]);
    expect(h.store[1]!.status.state, MuseumStatusState.ok);
    expect(h.store[1]!.status.checkedAt, isNull);
    expect(await h.store.marks(1), isEmpty);

    h.client.clearCache();
    h.forum.messages[1] = '抱歉，您没有权限访问该版块';
    // 读到提示时已经掉线:不算数。
    h.forum.gate = (tid, page) async => h.loggedIn = false;
    await h.downloader.check(1, force: true);
    expect(h.store[1]!.status.state, MuseumStatusState.ok);
    expect(h.store[1]!.status.checkedAt, isNull);

    h.loggedIn = true;
    h.forum.gate = null;
    h.client.clearCache();
    await h.downloader.check(1, force: true);
    expect(h.store[1]!.status.state, MuseumStatusState.gone);
    expect(h.store[1]!.status.reason, 'noperm');
  });

  test('补存:读第 1 页和末页往后,新楼接上,屏蔽的保留原文,旧页不动', () async {
    await open(_thread(8), replies: 7);
    h.forum.threads[1] = _thread(11);
    h.forum.threads[1]![2][0] = _post(7, notice: _author);
    h.forum.replies[1] = 10;
    final page3 = File('${h.dir.path}/t1/pages/0003.html.gz').readAsBytesSync();
    await supplement();
    final entry = h.store[1]!;
    expect(pagesRead(), [1, 3, 4]);
    expect(entry.supplementing, isFalse);
    expect(entry.job, MuseumJobState.done);
    expect((entry.pages, entry.floors, entry.revision), (4, 11, 1));
    expect(entry.status.state, MuseumStatusState.part);
    expect(entry.newReplies, 0);
    // 第 7 楼被屏蔽了,藏品里还是原文。
    expect(await texts(), [for (var n = 1; n <= 11; n++) '$n:1']);
    expect(
      File('${h.dir.path}/t1/pages/0003.html.gz').readAsBytesSync(),
      page3,
    );
    expect(File('${h.dir.path}/t1/pages/v1/0003.html.gz').existsSync(), isTrue);

    // 再补一次,上一次的页也还在;中间页不重读,屏蔽记录不变。
    h.client.clearCache();
    h.forum.requests.clear();
    await supplement();
    expect(pagesRead(), [1, 4]);
    expect(h.store[1]!.revision, 2);
    expect(h.store[1]!.status.state, MuseumStatusState.part);
    expect(await texts(), hasLength(11));
    expect(File('${h.dir.path}/t1/pages/v1/0003.html.gz').existsSync(), isTrue);
  });

  test('删楼页数变少:往前读到接得上为止,删掉的楼还在', () async {
    await open(_thread(12));
    final all = _thread(
      14,
    ).expand((p) => p).where((p) => p.pid > 6 || p.pid < 2);
    h.forum.threads[1] = [
      for (var i = 0; i < all.length; i += 3) all.skip(i).take(3).toList(),
    ];
    await supplement();
    final reader = MuseumReader(
      store: h.store,
      tid: 1,
      dispatch: parseForumInline,
    );
    final detail = await reader.loadPage(1, null, false);
    expect(detail.posts.map((p) => p.pid), [for (var n = 1; n <= 14; n++) n]);
    final marks = await h.store.marks(1);
    expect(marks[2]!.kind, MuseumMarkKind.deleted);
  });

  test('补存被拦就等着;暂停后不再读,回前台做完', () async {
    await open(_thread(6));
    h.forum.threads[1] = _thread(9);
    var blocks = 0;
    h.forum.allow = (tid, page) => ++blocks > 1;
    final hold = Completer<void>();
    h.forum.gate = (tid, page) => page == 3 ? hold.future : null;
    await h.downloader.supplement(1);
    for (var i = 0; i < 1000 && !pagesRead().contains(3); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await h.downloader.suspend();
    hold.complete();
    await h.downloader.idle;
    final count = h.forum.requests.length;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.forum.requests, hasLength(count));
    expect(h.store[1]!.supplementing, isTrue);
    expect(h.store[1]!.job, MuseumJobState.done);
    expect(h.store[1]!.floors, 6);

    h.forum.gate = null;
    // 像重启一样:从索引里接着做。
    await h.restart();
    await h.downloader.restore();
    await h.downloader.idle;
    expect(h.store[1]!.supplementing, isFalse);
    expect(h.store[1]!.floors, 9);
  });

  test('只存楼主的补存读楼主分页,不报新回复数', () async {
    h = await MuseumHarness.open({1: _thread(6)});
    addTearDown(h.close);
    h.forum.replies[1] = 5;
    await h.downloader.start(
      (await h.downloader.plan(1))!,
      scope: MuseumScope.author,
    );
    await h.downloader.idle;
    h.forum
      ..threads[1] = _thread(9)
      ..replies[1] = 8
      ..requests.clear();
    h.client.clearCache();
    await h.downloader.check(1);
    expect(h.store[1]!.newReplies, 0);
    await supplement();
    expect(
      h.forum.requests.every((u) => u.queryParameters['authorid'] == opUid),
      isTrue,
    );
    expect(h.store[1]!.floors, 5);
  });

  test('失败停下后重启,总页数还在', () async {
    h = await MuseumHarness.open({1: _thread(12)});
    addTearDown(h.close);
    h.forum.broken = (tid, page) => page == 4;
    await h.archive(1);
    await h.restart();
    await h.downloader.restore();
    final job = h.store.jobInMemory(1)!;
    expect((job.savedPages, job.totalPages), (3, 4));
    expect(h.store[1]!.job, MuseumJobState.failed);
  });

  test('展厅:新建、改名、合并带着版块走、排序、只删空的', () async {
    await open(_thread(3));
    final store = h.store;
    final auto = store.halls.single;
    final mine = store.createHall('装机参考');
    store.renameHall(mine.id, '参考');
    store.mergeHalls(auto.id, mine.id);
    expect(store.halls.single.name, '参考');
    expect(store.halls.single.forums, [290]);
    expect(store[1]!.hallId, mine.id);
    store.deleteHall(mine.id);
    expect(store.halls, hasLength(1));
    final other = store.createHall('杂谈');
    store.reorderHalls([other.id, mine.id]);
    await store.flush();
    await h.restart();
    expect(h.store.halls.map((hall) => hall.name), ['杂谈', '参考']);
    h.store.deleteHall(other.id);
    expect(h.store.halls, hasLength(1));
  });
}
