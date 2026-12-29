import 'dart:io';

import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/museum_fixture.dart';

MuseumEntry _entry(int tid, {int? fid = 290, String? forum = '桌搭'}) =>
    MuseumEntry(
      tid: tid,
      title: '藏品 $tid',
      fid: fid,
      forumName: forum,
      archivedAt: DateTime(2026, 12, 28, 10, tid),
    );

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('museum-'));
  tearDown(() => dir.delete(recursive: true));

  Future<MuseumStore> open() async {
    final store = MuseumStore(compute: inlineCompute);
    await store.attach(dir);
    return store;
  }

  test('读写往返:索引、页面、清单和 marks.json', () async {
    final store = await open();
    final entry = await store.create(_entry(1), MuseumJob(totalPages: 3));
    final packed = await store.writePage(entry, 1, '<html>第一页</html>');
    expect(packed, greaterThan(0));
    entry
      ..pages = 1
      ..pageBytes = packed
      ..excerpt = '开头一句'
      ..job = MuseumJobState.done;
    (await store.job(1)).savedPages = 1;
    store.touch(1);
    await store.flush();

    expect(await File('${dir.path}/t1/marks.json').readAsString(), '{}');
    expect(File('${dir.path}/t1/pages/0001.html.gz').existsSync(), isTrue);
    final again = await open();
    final read = again[1]!;
    expect(read.no, 1);
    expect(read.excerpt, '开头一句');
    expect(read.job, MuseumJobState.done);
    expect(read.status.state, MuseumStatusState.ok);
    expect(read.bytes, packed);
    expect(again.totalBytes, packed);
    expect(await again.readPage(1, 1), '<html>第一页</html>');
    expect((await again.job(1)).savedPages, 1);
  });

  test('编号移出后不复用,重开也接着往后', () async {
    var store = await open();
    expect((await store.create(_entry(1), MuseumJob())).no, 1);
    expect((await store.create(_entry(2), MuseumJob())).no, 2);
    await store.remove(2);
    expect(Directory('${dir.path}/t2').existsSync(), isFalse);
    store = await open();
    expect((await store.create(_entry(3), MuseumJob())).no, 3);
    await store.remove(3);
    await store.remove(1);
    store = await open();
    expect((await store.create(_entry(4), MuseumJob())).no, 4);
  });

  test('展厅按 fid 归属,没有就用版块名新建', () async {
    final store = await open();
    final a = await store.create(_entry(1), MuseumJob());
    final b = await store.create(_entry(2, forum: '改了名'), MuseumJob());
    final c = await store.create(
      _entry(3, fid: 80, forum: '电脑讨论'),
      MuseumJob(),
    );
    final d = await store.create(
      _entry(4, fid: null, forum: null),
      MuseumJob(),
    );
    expect(b.hallId, a.hallId);
    expect(c.hallId, isNot(a.hallId));
    expect(store.hallName(a.hallId), '桌搭');
    expect(store.hallName(c.hallId), '电脑讨论');
    expect(store.hallName(d.hallId), '其他');
    store.moveTo(1, c.hallId);
    await store.flush();
    expect((await open())[1]!.hallId, c.hallId);
  });

  test('图片按网址去重并记引用,最后一件移出才删文件', () async {
    final store = await open();
    final url = imageUrl('shared.jpg');
    Future<MuseumJob> add(int tid) async {
      final job = MuseumJob();
      final entry = await store.create(_entry(tid), job);
      final image = job.images[url] = MuseumImage(content: true);
      image.key = store.linkMedia(job, url);
      if (image.key == null) {
        final file = await store.temporaryFile();
        await file.writeAsBytes(fakePng(400, 400));
        image.key = await store.addMedia(entry, job, url, file, ext: 'png');
      }
      // 同一件重复记不多算。
      store.linkMedia(job, url);
      store.touch(tid);
      return job;
    }

    await add(1);
    await add(2);
    await store.flush();
    expect(store.media.values.single.refs, 2);
    final file = store.imageFile(url)!;
    expect(file.existsSync(), isTrue);
    expect(store.imageFile(imageUrl('nope.jpg')), isNull);
    expect(store.totalBytes, 64);

    final reopened = await open();
    await reopened.remove(1);
    expect(file.existsSync(), isTrue);
    expect(reopened.media.values.single.refs, 1);
    await reopened.remove(2);
    expect(file.existsSync(), isFalse);
    expect(reopened.media, isEmpty);
  });

  test('默认走后台 isolate 也能写能读', () async {
    var store = MuseumStore();
    await store.attach(dir);
    final entry = await store.create(_entry(1), MuseumJob());
    // 超过 64 KB 的索引读回来时也走后台。
    entry.excerpt = '长' * 40000;
    await store.writePage(entry, 1, '<html>页</html>');
    store.touch(1);
    await store.flush();
    store = MuseumStore();
    await store.attach(dir);
    expect(store[1]!.excerpt, hasLength(40000));
    expect(await store.readPage(1, 1), '<html>页</html>');
  });

  test('别的藏品清单读不出来时,移出不删任何图', () async {
    var store = await open();
    final url = imageUrl('kept.jpg');
    final job = MuseumJob();
    final entry = await store.create(_entry(1), job);
    final file = await store.temporaryFile();
    await file.writeAsBytes(fakePng(400, 400));
    job.images[url] = MuseumImage(content: true)
      ..key = await store.addMedia(entry, job, url, file, ext: 'png');
    await store.create(_entry(2), MuseumJob());
    store.touch(1);
    await store.flush();
    await File('${dir.path}/t1/job.json').writeAsString('{broken');

    store = await open();
    await store.remove(2);
    expect(store.imageFile(url)!.existsSync(), isTrue);
  });

  test('索引读不懂时整个停用,不覆盖原文件', () async {
    final index = File('${dir.path}/index.json');
    await index.writeAsString('{broken');
    final store = await open();
    expect(store.available, isFalse);
    await store.flush();
    expect(await index.readAsString(), '{broken');
  });
}
