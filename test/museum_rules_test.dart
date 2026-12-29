import 'package:chh_app/models/models.dart';
import 'package:chh_app/museum/museum_rules.dart';
import 'package:flutter_test/flutter_test.dart';

Post _post(int floor, String uid, List<ContentBlock> content) => Post(
  pid: floor,
  floor: floor,
  author: 'a',
  authorUid: uid,
  timeRaw: '',
  content: content,
);

ThreadDetail _detail(List<Post> posts) => ThreadDetail(
  tid: 1,
  title: 't',
  posts: posts,
  page: const PageInfo(current: 1, hasNext: false),
);

void main() {
  test('封面:主楼第一张短边够大的图,否则楼主后面的楼;别人的和引用里的不算', () {
    final detail = _detail([
      _post(1, '1', [
        const ImageBlock('https://x/small.jpg'),
        const QuoteBlock([ImageBlock('https://x/quoted.jpg')]),
        const ImageBlock('https://x/big.jpg'),
      ]),
      _post(2, '2', [const ImageBlock('https://x/other.jpg')]),
      _post(3, '1', [const ImageBlock('https://x/later.jpg')]),
    ]);
    final candidates = museumCoverCandidates(detail, '1');
    expect(candidates, [
      'https://x/small.jpg',
      'https://x/big.jpg',
      'https://x/later.jpg',
    ]);
    final sizes = {
      'https://x/small.jpg': (width: 1200, height: 299),
      'https://x/big.jpg': (width: 300, height: 300),
      'https://x/later.jpg': (width: 900, height: 900),
    };
    expect(
      museumPickCover(candidates, (url) => sizes[url]),
      'https://x/big.jpg',
    );
    sizes.remove('https://x/big.jpg');
    expect(
      museumPickCover(candidates, (url) => sizes[url]),
      'https://x/later.jpg',
    );
    expect(museumPickCover(candidates, (_) => null), isNull);
  });

  test('开头一句:跳过客套话和短句,跳过引用,最多 80 字断在句号处', () {
    expect(
      museumExcerpt(const [
        QuoteBlock([TextBlock('引用里的这一段话不应该被选中。')]),
        TextBlock('如题！先上图。不多说。'),
        TextBlock('好看。搬家以后书房一直很乱。这个周末终于下决心重新理了一遍。'),
      ]),
      '搬家以后书房一直很乱。这个周末终于下决心重新理了一遍。',
    );
    final long = '第一句话一共有十几个字左右。${'很长的第二句' * 20}。';
    expect(museumExcerpt([TextBlock(long)]), '第一句话一共有十几个字左右。');
    final endless = museumExcerpt([TextBlock('没有标点的长段落' * 30)])!;
    expect(endless.runes.length, museumExcerptMax);
    expect(endless.endsWith('…'), isTrue);
    expect(museumExcerpt(const [TextBlock('如题')]), isNull);
  });

  test('大帖阈值:超过 50 页,或估算超过 500 MB', () {
    bool large(int pages, int images) =>
        MuseumEstimate(pages: pages, images: images).isLarge;
    expect(large(50, 0), isFalse);
    expect(large(51, 0), isTrue);
    // 454 张 ≈ 499.4 MB,455 张 ≈ 500.5 MB。
    expect(large(1, 454), isFalse);
    expect(large(1, 455), isTrue);
    const estimate = MuseumEstimate(pages: 186, images: 1860);
    expect(museumBytes(estimate.bytes), '2.0 GB');
    expect(estimate.duration, const Duration(seconds: 837));
    expect(estimate.minutes, 14);
  });

  test('估算图数:主楼单算,其余楼按第 1 页平均乘总楼数', () {
    List<ContentBlock> images(int count, String tag) => [
      for (var i = 0; i < count; i++) ImageBlock('https://x/$tag-$i.jpg'),
    ];
    // 主楼 30 张;另外 9 楼一共 3 张;110 页、每页 10 楼。
    final detail = _detail([
      _post(1, '1', images(30, 'op')),
      for (var floor = 2; floor <= 10; floor++)
        _post(floor, '2', floor <= 4 ? images(1, '$floor') : const []),
    ]);
    final estimate = MuseumEstimate.fromFirstPage(
      pages: 110,
      firstPage: detail,
    );
    expect(estimate.images, 30 + (3 / 9 * 1100).round());
    expect(
      MuseumEstimate.fromFirstPage(
        pages: 5,
        firstPage: _detail([_post(1, '1', images(4, 'op'))]),
      ).images,
      4,
    );
  });

  test('总页数从分页条读', () {
    const pager =
        '<div class="pg"><strong>1</strong><a href="a">2</a>'
        '<a href="b" class="last">... 186</a>'
        '<label><span title="共 186 页"> / 186 页</span></label></div>';
    expect(museumPageCount(pager, current: 1, hasNext: true), 186);
    expect(museumPageCount('<html></html>', current: 1), 1);
    expect(museumPageCount('<html></html>', current: 2, hasNext: true), 3);
  });

  test('编号和时间文案', () {
    expect(museumNo(129), 'No.0129');
    final now = DateTime(2026, 12, 28, 22);
    final at = DateTime(2026, 12, 28, 9, 5);
    expect(museumMoment(at, now: now), '今天 09:05');
    expect(museumArchivedOn(at, now: now), '今天入藏');
    expect(museumEndLabel(at, now: now), '存到这里为止 · 12月28日 09:05');
    expect(museumArchivedOn(DateTime(2025, 1, 2), now: now), '2025年1月2日入藏');
  });
}
