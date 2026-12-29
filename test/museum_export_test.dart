import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/museum/museum_backup.dart';
import 'package:chh_app/museum/museum_export_data.dart';
import 'package:chh_app/museum/museum_exporter.dart';
import 'package:chh_app/museum/museum_search.dart';
import 'package:chh_app/museum/museum_jpeg.dart';
import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/museum/museum_sanitize.dart';
import 'package:chh_app/museum/museum_store.dart';
import 'package:chh_app/museum/museum_zip.dart';
import 'package:chh_app/parser/thread_parser.dart';
import 'package:chh_app/widgets/museum_long_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:chh_app/core/app_log.dart';
import 'package:chh_app/core/app_paths.dart';
import 'package:chh_app/pages/museum_pick_floors_page.dart';
import 'package:chh_app/ui/app_button.dart';
import 'package:chh_app/ui/segmented.dart';
import 'package:chh_app/widgets/museum_share_sheet.dart';

import 'support/inline_forum_parser.dart';
import 'support/museum_fixture.dart';

const _tid = 920001;
const _me = '登录用户丙';
const _myUid = '777777';
const _hash = 'a1b2c3d4';
final _aid = base64.encode(
  utf8.encode('123|deadbeef|1766000000|$_myUid|$_tid'),
);

/// 在合成页面外面套上登录后才有的那些东西。
String _loggedIn(String html) => html
    .replaceFirst(
      '<body>',
      '<body><div id="toptb"><a href="home.php?mod=space&amp;uid=$_myUid">'
          '$_me</a></div><div id="hd"><div id="um">$_me 积分</div></div>'
          '<div id="wp"><script>var discuz_uid = "$_myUid";</script>'
          '<a href="member.php?mod=logging&amp;action=logout&amp;formhash=$_hash">退出</a>'
          '<div id="g_upmine_menu"><a href="home.php?uid=$_myUid">$_me</a></div>',
    )
    .replaceFirst(
      '<div id="postlist">',
      '<div id="postlist"><a href="forum.php?mod=attachment&amp;aid=${Uri.encodeComponent(_aid)}'
          '&amp;nothumb=yes">附件</a>',
    )
    .replaceFirst(
      '</body>',
      '<input type="hidden" name="formhash" value="$_hash"></div>'
          '<div id="ft">$_me</div></body>',
    );

void _expectNoAccount(String text, {required String where}) {
  for (final secret in [_me, _myUid, _hash, _aid]) {
    expect(text.contains(secret), isFalse, reason: '$where 里有 $secret');
  }
}

/// 备份包里能读成文字的全部内容。
List<(String, String)> _texts(File package) {
  final zip = MuseumZipReader(package);
  final out = <(String, String)>[];
  for (final name in zip.names) {
    if (name.startsWith('media/')) continue;
    var bytes = zip.read(name)!;
    if (name.endsWith('.gz')) bytes = Uint8List.fromList(gzip.decode(bytes));
    out.add((name, utf8.decode(bytes)));
  }
  zip.close();
  return out;
}

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('export-'));
  tearDown(() => temp.delete(recursive: true));

  group('zip', () {
    test('存储和 deflate 往返,中文文件名', () {
      final file = File('${temp.path}/a.zip');
      final text = utf8.encode('重复的一行。\n' * 500);
      final raw = Uint8List.fromList(List.generate(1000, (i) => i % 251));
      MuseumZipWriter(file)
        ..add('网页/合成藏品 标题.html', text)
        ..add('media/raw.bin', raw, store: true)
        ..add('empty', const [])
        ..close();
      expect(file.lengthSync(), lessThan(text.length), reason: 'deflate 生效');
      final zip = MuseumZipReader(file);
      expect(zip.names, ['网页/合成藏品 标题.html', 'media/raw.bin', 'empty']);
      expect(zip.read('网页/合成藏品 标题.html'), text);
      expect(zip.read('media/raw.bin'), raw);
      expect(zip.read('empty'), isEmpty);
      expect(zip.read('没有'), isNull);
      zip.close();
    });

    test('内容坏了和不是 zip 都报错', () {
      final file = File('${temp.path}/b.zip');
      MuseumZipWriter(file)
        ..add('a', utf8.encode('abcdef'), store: true)
        ..close();
      final bytes = file.readAsBytesSync();
      bytes[31] ^= 1;
      file.writeAsBytesSync(bytes);
      final zip = MuseumZipReader(file);
      expect(() => zip.read('a'), throwsA(isA<MuseumZipBroken>()));
      zip.close();
      file.writeAsStringSync('not a zip');
      expect(() => MuseumZipReader(file), throwsA(isA<MuseumZipBroken>()));
    });
  });

  test('剥账号信息:页头、formhash、附件里的 UID 都去掉,楼层照样读得出', () {
    final plain = fakePage(
      tid: _tid,
      page: 1,
      totalPages: 2,
      posts: const [
        FakePost(1, 1, text: '正文第一段。'),
        FakePost(2, 2, uid: '2002'),
      ],
    );
    final clean = museumSanitizePage(_loggedIn(plain));
    _expectNoAccount(clean, where: '页面');
    final detail = parseThread(clean, tid: _tid, fallbackPage: 1);
    expect([for (final post in detail.posts) post.pid], [1, 2]);
    expect(detail.title, '合成藏品 $_tid');
    expect(detail.page.hasNext, isTrue);
    final cleanAid = base64.encode(utf8.encode('123|||0|$_tid'));
    expect(clean, contains(Uri.encodeComponent(cleanAid)));
  });

  test('JPEG 解得开,颜色对得上,宽高不是 16 的倍数也行', () async {
    const width = 37;
    Uint8List band(int height, List<int> rgb) => Uint8List.fromList([
      for (var i = 0; i < width * height; i++) ...[...rgb, 255],
    ]);
    final file = File('${temp.path}/c.jpg');
    encodeMuseumJpeg(file, width, [
      band(20, [200, 40, 40]),
      band(23, [20, 120, 220]),
    ]);
    final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (width, 43));
    final data = (await image.toByteData())!;
    void near(int x, int y, List<int> rgb) {
      for (var c = 0; c < 3; c++) {
        expect(data.getUint8((y * width + x) * 4 + c), closeTo(rgb[c], 8));
      }
    }

    near(4, 4, [200, 40, 40]);
    near(36, 42, [20, 120, 220]);
    image.dispose();
    codec.dispose();
  });

  test('文件名不带张数,非法字符换掉', () {
    expect(museumFileName('馆藏-No.0001-a/b:c', 'jpg'), '馆藏-No.0001-a b c.jpg');
  });

  test('像素比:两倍起步,太高往下降,一倍半也装不下就不出', () {
    expect(museumImageRatio(10000, 0), 2);
    expect(museumImageRatio(32767, 0), 2);
    final lower = museumImageRatio(40000, 10)!;
    expect(lower, lessThan(2));
    expect(lower, greaterThanOrEqualTo(1.5));
    expect(40000 * lower + 20, lessThanOrEqualTo(museumJpegMaxHeight));
    expect((lower * 360) % 1, closeTo(0, 1e-9));
    expect(museumImageRatio(43690, 0), 1.5);
    expect(museumImageRatio(43700, 0), isNull);
  });

  test('JPEG 分段写和一次写完全一样,720×5000 解得开', () async {
    const width = 720, height = 5000;
    final pixels = Uint8List(width * height * 4);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final p = (y * width + x) * 4;
        pixels[p] = y < 2500 ? 200 : 20;
        pixels[p + 1] = x % 256;
        pixels[p + 2] = 90;
        pixels[p + 3] = 255;
      }
    }
    final whole = File('${temp.path}/whole.jpg');
    encodeMuseumJpeg(whole, width, [pixels], quality: 80);
    final parts = File('${temp.path}/parts.jpg');
    var state = startMuseumJpeg(parts, width, quality: 80);
    var row = 0;
    // 不按 16 行对齐,有比一组还短的。
    for (final rows in [1, 7, 30, 3, 1000, 15, 3944]) {
      state = appendMuseumJpeg(
        parts,
        state,
        Uint8List.sublistView(
          pixels,
          row * width * 4,
          (row + rows) * width * 4,
        ),
      );
      row += rows;
    }
    expect(row, height);
    finishMuseumJpeg(parts, state);
    expect(parts.readAsBytesSync(), whole.readAsBytesSync());
    final codec = await ui.instantiateImageCodec(parts.readAsBytesSync());
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (width, height));
    final data = (await image.toByteData())!;
    expect(data.getUint8((100 * width + 40) * 4), closeTo(200, 8));
    expect(data.getUint8((4990 * width + 40) * 4), closeTo(20, 8));
    image.dispose();
    codec.dispose();
  });

  group('长图范围', () {
    Post post(int pid, int floor, String uid, {int? quote}) => Post(
      pid: pid,
      floor: floor,
      author: 'u$uid',
      authorUid: uid,
      timeRaw: '',
      content: [
        if (quote != null)
          QuoteBlock(const [
            TextBlock('引'),
          ], reference: PostReference(tid: _tid, pid: quote, url: '')),
        const TextBlock('字'),
      ],
    );
    final entry = MuseumEntry(
      tid: _tid,
      title: 't',
      authorUid: '1',
      archivedAt: DateTime(2026, 12, 28),
    );
    final posts = [
      post(1, 1, '1'),
      post(2, 2, '2'),
      post(3, 3, '1'),
      post(4, 4, '3', quote: 2),
      post(5, 5, '1', quote: 4),
    ];
    List<int> pids(MuseumImageScope scope) => [
      for (final floor in museumImageFloors(entry, posts, scope))
        floor.post.pid,
    ];

    test('各种范围', () {
      expect(pids(const MuseumOpeningScope()), [1]);
      expect(pids(const MuseumAuthorScope()), [1, 3, 5]);
      expect(pids(const MuseumThreadScope()), [1, 2, 4, 5, 3]);
      expect(pids(const MuseumPickedScope({4, 2})), [2, 4]);
      expect(pids(const MuseumFloorScope(2)), [2, 4, 5]);
      expect(pids(const MuseumFloorScope(3)), [3]);
      final floor = museumImageFloors(entry, posts, const MuseumFloorScope(2));
      expect(museumScopeLine(const MuseumFloorScope(2), floor), 'u2 · 含 2 条回复');
    });
  });

  group('导出和导入', () {
    late MuseumHarness harness;

    setUp(() async {
      harness = await MuseumHarness.open({_tid: simpleThread(_tid, pages: 2)});
      await harness.archive(_tid);
      // 换成带登录信息的页面,看导出会不会带出去。
      final store = harness.store;
      await store.writePage(
        store[_tid]!,
        1,
        _loggedIn(await store.readPage(_tid, 1)),
      );
      await store.flush();
    });
    tearDown(() => harness.close());

    MuseumExportInput input(String name) => MuseumExportInput(
      root: harness.store.path,
      entries: [harness.store[_tid]!],
      halls: harness.store.halls,
      media: harness.store.mediaPaths(),
      target: '${temp.path}/$name',
      now: DateTime(2026, 12, 28, 22),
    );

    Future<MuseumStore> emptyStore() async {
      final store = MuseumStore(compute: inlineCompute);
      await store.attach(await Directory('${temp.path}/other').create());
      return store;
    }

    Future<Directory> staging() =>
        Directory('${temp.path}/staging').create(recursive: true);

    test('网页和备份包里都没有账号信息', () {
      museumWriteWeb(input('a.html'));
      final html = File('${temp.path}/a.html').readAsStringSync();
      _expectNoAccount(html, where: '网页');
      expect(html, contains('合成藏品 $_tid'));
      expect(html, contains('data:image/'));
      expect(html, isNot(contains('img.example.invalid')));
      expect(html, contains('chiphell.com/thread-$_tid-1-1.html'));

      museumWriteBackup(input('a.chhers'));
      final names = <String>[];
      for (final (name, text) in _texts(File('${temp.path}/a.chhers'))) {
        names.add(name);
        _expectNoAccount(text, where: name);
      }
      expect(
        names,
        containsAll([
          'index.json',
          'index.html',
          'web/$_tid.html',
          't$_tid/pages/0001.html.gz',
          't$_tid/job.json',
        ]),
      );
    });

    test('备份包不带搜索用的文字,导进来以后重抽、能搜到', () async {
      museumWriteBackup(input('a.chhers'));
      final zip = MuseumZipReader(File('${temp.path}/a.chhers'));
      expect(zip.names.where((n) => n.contains('text.json')), isEmpty);
      final media = zip.names.where((n) => n.startsWith('media/')).toList();
      expect(media.toSet().length, media.length);
      final bytes = [for (final name in media) zip.read(name)!.join(',')];
      expect(bytes.toSet().length, bytes.length, reason: '一样的图只放一份');
      zip.close();

      final store = await emptyStore();
      await museumImportBackup(
        store,
        File('${temp.path}/a.chhers'),
        await staging(),
        dispatch: parseForumInline,
      );
      expect(File(store.textPath(_tid)).existsSync(), isTrue);
      final search = MuseumSearch(store: store, dispatch: parseForumInline);
      await search.search('合成正文');
      expect(search.results.single.tid, _tid);
      // 内容一样、网址不同的图,导进来各自都还在。
      for (final name in ['a', 'b', 'p2']) {
        expect(
          store.imageFile(imageUrl('$_tid-$name.jpg'))?.existsSync(),
          isTrue,
        );
      }
      await store.flush();
    });

    test('导进空馆藏:楼、页面、图都在;再导一次什么都不变', () async {
      museumWriteBackup(input('a.chhers'));
      final store = await emptyStore();
      final package = File('${temp.path}/a.chhers');
      var result = await museumImportBackup(store, package, await staging());
      expect((result.added, result.failed), (1, 0));
      final original = harness.store[_tid]!;
      final entry = store[_tid]!;
      expect(entry.title, original.title);
      expect(entry.floors, original.floors);
      expect(entry.images, original.images);
      expect(entry.missingImages, 0);
      expect(entry.imageBytes, original.imageBytes);
      expect(entry.job, MuseumJobState.done);
      expect(
        store.hallName(entry.hallId),
        harness.store.hallName(original.hallId),
      );
      expect(store.imageFile(imageUrl('$_tid-a.jpg'))?.existsSync(), isTrue);
      expect(entry.cover == null, original.cover == null);
      if (entry.cover case final cover?) {
        expect(File('${store.path}/media/$cover').existsSync(), isTrue);
      }
      final saved = await museumLoadSaved(store, entry);
      expect(saved.posts.length, original.floors);

      result = await museumImportBackup(store, package, await staging());
      expect((result.added, result.merged, result.skipped), (0, 0, 1));
      expect(store[_tid]!.revision, 0);
      await store.flush();
    });

    test('同一帖按楼合并:本机原文不换,缺的楼补上,屏蔽提示换回原文', () async {
      museumWriteBackup(input('full.chhers'));
      // 本机那份:第 1 页有一楼只剩屏蔽提示,第 2 页的楼没有存到,
      // 主楼正文和包里不一样。
      final mine = await MuseumHarness.open({
        _tid: [
          [
            const FakePost(_tid * 100 + 1, 1, text: '本机存的主楼。'),
            const FakePost(
              _tid * 100 + 11,
              11,
              uid: '2002',
              notice: '作者被禁止或删除 内容自动屏蔽',
            ),
          ],
        ],
      });
      await mine.archive(_tid);
      final result = await museumImportBackup(
        mine.store,
        File('${temp.path}/full.chhers'),
        await staging(),
      );
      expect((result.merged, result.failed), (1, 0));
      final entry = mine.store[_tid]!;
      final saved = await museumLoadSaved(mine.store, entry);
      expect(
        [for (final post in saved.posts) post.pid],
        [_tid * 100 + 1, _tid * 100 + 11, _tid * 100 + 20, _tid * 100 + 21],
      );
      String text(Post post) =>
          post.content.whereType<TextBlock>().map((b) => b.text).join();
      expect(text(saved.posts.first), '本机存的主楼。');
      expect(text(saved.posts[1]), contains('合成正文'));
      expect(entry.floors, 4);
      expect(entry.revision, 1);
      await mine.close();
    });

    test('读不了的包抛错,暂存目录清掉', () async {
      final bad = File('${temp.path}/bad.chhers')..writeAsStringSync('x');
      final store = await emptyStore();
      final directory = await staging();
      await expectLater(
        museumImportBackup(store, bad, directory),
        throwsA(isA<MuseumZipBroken>()),
      );
      expect(directory.existsSync(), isFalse);
      expect(store.length, 0);
    });
  });

  testWidgets('长图:原来会拆三张的长度,现在一张,宽 720', (tester) async {
    final context = await _stage(tester);
    final posts = _longPosts(40);
    final progress = <double>[];
    final file = await _render(
      tester,
      context,
      posts,
      temp,
      progress: progress,
    );
    expect(progress.last, 1);
    expect(file!.path.split('/').last, '馆藏-No.0007-合成标题.jpg');
    expect(temp.listSync().whereType<File>(), hasLength(1));
    final (width, height) = await _sizeOf(tester, file);
    expect(width, 720);
    // 原来三倍像素、每张最高 20000:高过两张就得拆成三张。
    expect(height * 1.5, greaterThan(40000));
  });

  testWidgets('长图:超高时像素比回落', (tester) async {
    final context = await _stage(tester);
    final posts = _longPosts(8);
    final full = await _render(tester, context, posts, temp);
    final (_, height) = await _sizeOf(tester, full!);
    museumImageMaxRows = (height * .85).round();
    addTearDown(() => museumImageMaxRows = museumJpegMaxHeight);
    final file = await _render(tester, context, posts, temp);
    final (width, lower) = await _sizeOf(tester, file!);
    expect(width, lessThan(720));
    expect(width, greaterThanOrEqualTo(540));
    expect(lower, lessThanOrEqualTo(museumImageMaxRows));
  });

  testWidgets('长图:一倍半也放不下就不出图', (tester) async {
    final context = await _stage(tester);
    museumImageMaxRows = 1500;
    addTearDown(() => museumImageMaxRows = museumJpegMaxHeight);
    Object? failure;
    try {
      await _render(tester, context, _longPosts(8), temp);
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<MuseumImageTooLong>());
    expect(temp.listSync(), isEmpty);
  });

  test('网页里的图压到长边 1280,透明的铺白;小图和动图原样', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    _mockPaths(binding.defaultBinaryMessenger, temp);
    final big = File('${temp.path}/big.jpg');
    final noise = math.Random(1);
    encodeMuseumJpeg(big, 2560, [
      Uint8List.fromList([
        for (var i = 0; i < 2560 * 1920; i++) ...[
          noise.nextInt(256),
          (i ~/ 2560) % 256,
          90,
          255,
        ],
      ]),
    ], quality: 95);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 100, 100),
      Paint()..color = const Color(0xff00ff00),
    );
    final picture = await recorder.endRecording().toImage(2000, 1000);
    final transparent = (await picture.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    picture.dispose();

    final h = await MuseumHarness.open({
      _tid: [
        [
          FakePost(
            1,
            1,
            images: [
              imageUrl('big.jpg'),
              imageUrl('clear.png'),
              imageUrl('small.png'),
            ],
          ),
        ],
      ],
    });
    addTearDown(h.close);
    h.images.bytes[imageUrl('big.jpg')] = big.readAsBytesSync();
    h.images.bytes[imageUrl('clear.png')] = transparent;
    await h.archive(_tid);

    final progress = <double>[];
    final file = await exportMuseumWeb(
      h.store,
      h.store[_tid]!,
      onProgress: progress.add,
    );
    expect(progress, isNotEmpty);
    final html = file.readAsStringSync();
    final sizes = <(int, int)>[];
    for (final match in RegExp(
      'data:image/jpeg;base64,([A-Za-z0-9+/=]+)',
    ).allMatches(html)) {
      final codec = await ui.instantiateImageCodec(base64.decode(match[1]!));
      final image = (await codec.getNextFrame()).image;
      sizes.add((image.width, image.height));
      if (image.width == 1280 && image.height == 640) {
        final data = (await image.toByteData())!;
        expect(data.getUint8((600 * 1280 + 1200) * 4), greaterThan(245));
      }
      image.dispose();
      codec.dispose();
    }
    expect(sizes.toSet(), {(1280, 960), (1280, 640)});
    expect(html.length, lessThan(big.lengthSync()));
    // 本来就小的那张(和头像)原样带。
    final original = h.store.imageFile(imageUrl('small.png'))!;
    expect(html, contains(base64.encode(original.readAsBytesSync())));
  });

  test('缺结束标记、尾部截掉的 JPEG 也压得成;解不开的原样带,日志认得出', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    _mockPaths(binding.defaultBinaryMessenger, temp);
    final whole = File('${temp.path}/whole.jpg');
    final noise = math.Random(2);
    encodeMuseumJpeg(whole, 1920, [
      Uint8List.fromList([
        for (var i = 0; i < 1920 * 1440; i++) ...[
          noise.nextInt(256),
          (i ~/ 1920) % 256,
          90,
          255,
        ],
      ]),
    ], quality: 90);
    final bytes = whole.readAsBytesSync();
    final junk = Uint8List(300 << 10)..fillRange(0, 300 << 10, 7);

    final h = await MuseumHarness.open({
      _tid: [
        [
          FakePost(
            1,
            1,
            images: [
              imageUrl('open.jpg'),
              imageUrl('cut.jpg'),
              imageUrl('junk.jpg'),
            ],
          ),
        ],
      ],
    });
    addTearDown(h.close);
    h.images.bytes[imageUrl('open.jpg')] = Uint8List.sublistView(
      bytes,
      0,
      bytes.length - 2,
    );
    h.images.bytes[imageUrl('cut.jpg')] = Uint8List.sublistView(
      bytes,
      0,
      bytes.length * 2 ~/ 3,
    );
    h.images.bytes[imageUrl('junk.jpg')] = junk;
    await h.archive(_tid);

    final file = await exportMuseumWeb(h.store, h.store[_tid]!);
    final html = file.readAsStringSync();
    var shrunk = 0;
    for (final match in RegExp(
      'data:image/jpeg;base64,([A-Za-z0-9+/=]+)',
    ).allMatches(html)) {
      final codec = await ui.instantiateImageCodec(base64.decode(match[1]!));
      final image = (await codec.getNextFrame()).image;
      if (image.width == 1280) shrunk++;
      image.dispose();
      codec.dispose();
    }
    expect(shrunk, 2);
    expect(html, contains(base64.encode(junk)));
    final name = h.store.imageFile(imageUrl('junk.jpg'))!.path.split('/').last;
    final lines = [
      for (final entry in AppLog.instance.entries)
        if (entry.message.startsWith('网页图没压成') &&
            entry.message.contains('junk.jpg'))
          entry.message,
    ];
    expect(lines, hasLength(1));
    expect(lines.single, contains(name));
    expect(lines.single, contains('ext=img ${junk.length}B'));
    expect(lines.single, contains('Invalid image data'));
  });

  testWidgets('单楼存图:带上和网页一样的名字,再加楼层号', (tester) async {
    _mockPaths(tester.binding.defaultBinaryMessenger, temp);
    const images = MethodChannel('chh/image');
    final calls = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(images, (
      call,
    ) async {
      calls.add(call.arguments as Map<Object?, Object?>);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        images,
        null,
      ),
    );
    final h = (await tester.runAsync(() async {
      final h = await MuseumHarness.open({_tid: simpleThread(_tid)});
      await h.archive(_tid);
      await h.store.flush();
      museumStore.resetForTesting(compute: inlineCompute);
      await museumStore.attach(h.dir);
      return h;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: MuseumFloorShareRows(
            tid: _tid,
            pid: _tid * 100 + 1,
            replies: 0,
          ),
        ),
      ),
    );
    await tester.tap(find.text('存成图片'));
    for (var i = 0; i < 1000 && calls.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    final name = '馆藏-No.0001-合成藏品 $_tid-#1.jpg';
    expect(calls.single['name'], name);
    expect((calls.single['path'] as String).split('/').last, name);
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(() async {
      await museumStore.flush();
      await h.close();
    });
  });

  testWidgets('放不下的范围:分段置灰、多一行提示,楼里两行和挑楼按钮也置灰', (tester) async {
    _mockPaths(tester.binding.defaultBinaryMessenger, temp);
    museumImageMaxRows = 200;
    addTearDown(() => museumImageMaxRows = museumJpegMaxHeight);
    final h = (await tester.runAsync(() async {
      final h = await MuseumHarness.open({_tid: simpleThread(_tid)});
      await h.archive(_tid);
      await h.store.flush();
      museumStore.resetForTesting(compute: inlineCompute);
      await museumStore.attach(h.dir);
      return h;
    }))!;
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (value) {
              context = value;
              return MuseumFloorShareRows(
                tid: _tid,
                pid: _tid * 100 + 1,
                replies: 0,
              );
            },
          ),
        ),
      ),
    );
    Future<void> settle(Finder finder, [int count = 1]) async {
      for (var i = 0; i < 100 && finder.evaluate().length < count; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle(find.text('太长，放不下'));
    expect(find.text('太长，放不下'), findsNWidgets(2));

    unawaited(showMuseumShareSheet(context, _tid));
    await tester.pump();
    const hint = '太长了，一张图放不下，可以用网页或挑几楼';
    await settle(find.text(hint));
    expect(find.text(hint), findsOneWidget);
    await settle(find.textContaining('张 · 约'));
    expect(find.textContaining('张 · 约'), findsNothing);
    final segmented =
        tester.widget(find.byWidgetPredicate((w) => w is AppSegmented))
            as dynamic;
    expect((segmented.disabled as Set).length, 3);
    await tester.tap(find.text('存到相册'));
    await settle(find.text(hint), 2);
    expect(find.text(hint), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 5));

    await tester.pumpWidget(
      MaterialApp(
        // 换一个应用,弹层那一层不留着。
        key: const ValueKey('pick'),
        theme: buildAppTheme(Brightness.light),
        home: MuseumPickFloorsPage(
          posts: _longPosts(2),
          initial: const {1},
          fits: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(hint), findsOneWidget);
    expect(tester.widget<AppButton>(find.byType(AppButton)).onPressed, isNull);
    await tester.runAsync(() async {
      await museumStore.flush();
      await h.close();
    });
  });
}

Future<BuildContext> _stage(WidgetTester tester) async {
  museumStore.resetForTesting(compute: inlineCompute);
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Builder(
        builder: (value) {
          context = value;
          return const SizedBox.expand();
        },
      ),
    ),
  );
  return context;
}

List<Post> _longPosts(int count) => [
  for (var i = 1; i <= count; i++)
    Post(
      pid: i,
      floor: i,
      author: '作者$i',
      authorUid: '$i',
      timeRaw: '2026-12-06',
      content: [TextBlock('第 $i 楼的正文。' * 30)],
    ),
];

Future<File?> _render(
  WidgetTester tester,
  BuildContext context,
  List<Post> posts,
  Directory out, {
  List<double>? progress,
}) async {
  File? file;
  Object? failure;
  var done = false;
  unawaited(
    renderMuseumImage(
      context,
      entry: MuseumEntry(
        tid: _tid,
        no: 7,
        title: '合成标题',
        archivedAt: DateTime(2026, 12, 28),
      ),
      posts: posts,
      scope: const MuseumThreadScope(),
      out: out,
      onProgress: progress?.add,
    ).then<void>(
      (value) {
        file = value;
        done = true;
      },
      onError: (Object error) {
        failure = error;
        done = true;
      },
    ),
  );
  for (var i = 0; i < 3000 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  expect(done, isTrue);
  if (failure != null) throw failure!;
  return file;
}

Future<(int, int)> _sizeOf(WidgetTester tester, File file) async =>
    (await tester.runAsync(() async {
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        file.readAsBytesSync(),
      );
      final image = await ui.ImageDescriptor.encoded(buffer);
      final size = (image.width, image.height);
      image.dispose();
      buffer.dispose();
      return size;
    }))!;

void _mockPaths(TestDefaultBinaryMessenger messenger, Directory temp) {
  const channel = MethodChannel('chh/update');
  AppPaths.resetForTesting();
  messenger.setMockMethodCallHandler(
    channel,
    (_) async => {'filesDir': temp.path, 'cacheDir': temp.path},
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    AppPaths.resetForTesting();
  });
}
