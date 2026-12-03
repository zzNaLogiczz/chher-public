import 'dart:math' as math;

import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 体积按像素数 × 质量估算的假编码器;记录每次编码,核对临时文件有没有删干净
class _FakePlatform implements ImagePlatform {
  final SourceImage source;
  final encodes = <({int side, int quality, bool png})>[];
  final live = <String>{};
  final qualityByPath = <String, int>{};
  final int? failQuality;
  var _n = 0;
  var closed = false;

  _FakePlatform(this.source, {this.failQuality});

  int pixels(int side) {
    final f = math.min(1.0, side / source.longestSide);
    return (source.width * f).round() * (source.height * f).round();
  }

  @override
  Future<List<String>> pick(int max) async => const [];

  @override
  Future<SourceImage> open(String uri) async => source;

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) async {
    encodes.add((side: maxSide, quality: quality, png: png));
    if (quality == failQuality) throw StateError('编码失败');
    final size = png
        ? pixels(maxSide)
        : (pixels(maxSide) * (.05 + quality * .0025)).round();
    final path = 'tmp/${_n++}';
    live.add(path);
    qualityByPath[path] = quality;
    return EncodedImage(path, size);
  }

  @override
  Future<EncodedImage> original(int handle) async {
    final path = 'tmp/${_n++}';
    live.add(path);
    return EncodedImage(path, source.size);
  }

  @override
  Future<void> close(int handle) async => closed = true;

  @override
  Future<void> discard(String path) async => live.remove(path);
}

SourceImage _photo({
  int width = 4000,
  int height = 3000,
  SourceFormat format = SourceFormat.jpeg,
  int size = 4000000,
}) => SourceImage(
  handle: 1,
  width: width,
  height: height,
  format: format,
  size: size,
);

const mb = 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('没有字节上限时按原尺寸用最高质量重编码一次', () async {
    final platform = _FakePlatform(_photo());
    final image = await ImagePipeline(platform).prepare('content://1');
    expect(platform.encodes.single, (side: 4000, quality: 100, png: false));
    expect(image.contentType, 'image/jpeg');
    expect(image.filename, endsWith('.jpg'));
    expect(platform.live, {image.path});
    expect(platform.closed, isTrue);
  });

  test('在原尺寸选能装下的最高质量', () async {
    final platform = _FakePlatform(_photo());
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 3210000);
    expect(image.size, 3210000);
    expect(platform.qualityByPath[image.path], 87);
    expect(platform.encodes.map((e) => e.side).toSet(), {4000});
    expect(platform.live, {image.path});
  });

  test('质量 85 装不下时沿 0.88 尺寸阶梯找到第一档', () async {
    final platform = _FakePlatform(_photo());
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 880000);
    expect(image.size, lessThanOrEqualTo(880000));
    expect(platform.encodes.map((e) => e.side).toSet().toList(), [
      4000,
      3520,
      3097,
      2725,
      2398,
      2110,
    ]);
    expect(platform.qualityByPath[image.path], 85);
    expect(platform.encodes.every((e) => e.quality >= 85), isTrue);
    expect(platform.live, {image.path});
  });

  test('到 1280 才选 60–84 中能装下的最高质量', () async {
    final platform = _FakePlatform(_photo());
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 307200);
    expect(platform.qualityByPath[image.path], 80);
    expect(platform.encodes.last.side, 1280);
    expect(
      platform.encodes.where((e) => e.quality < 85).map((e) => e.side).toSet(),
      {1280},
    );
    expect(platform.live, {image.path});
  });

  test('超过 4096 的大图先限到 4096', () async {
    final platform = _FakePlatform(_photo(width: 8000, height: 6000));
    await ImagePipeline(platform).prepare('content://1');
    expect(platform.encodes.single.side, 4096);
  });

  test('已知站点会缩图时，初次编码遵守站点上限', () async {
    final platform = _FakePlatform(_photo());
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 151875, maxLongEdge: 900);
    expect(platform.qualityByPath[image.path], 80);
    expect(platform.encodes.map((e) => e.side).toSet(), {900});
  });

  test('小图原尺寸低于 1280 时不放大', () async {
    final platform = _FakePlatform(_photo(width: 800, height: 600));
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 120000);
    expect(platform.qualityByPath[image.path], 80);
    expect(platform.encodes.map((e) => e.side).toSet(), {800});
  });

  test('截图类 PNG 装得下就无损保留', () async {
    final platform = _FakePlatform(
      _photo(width: 1080, height: 2400, format: SourceFormat.png),
    );
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 3 * mb, allowed: {'png'});
    expect(image.contentType, 'image/png');
    expect(platform.encodes.single.png, isTrue);
  });

  test('PNG 装不下改成高质量 JPEG', () async {
    final platform = _FakePlatform(
      _photo(width: 1440, height: 3168, format: SourceFormat.png),
    );
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 2 * mb);
    expect(image.contentType, 'image/jpeg');
    expect(platform.encodes.first.png, isTrue);
    expect(platform.live, {image.path});
  });

  test('PNG 和 JPEG 按各自扩展名的字节上限编码', () async {
    final platform = _FakePlatform(
      _photo(width: 1080, height: 2400, format: SourceFormat.png),
    );
    final formats = <String>[];
    final image = await ImagePipeline(platform).prepare(
      'content://1',
      maxBytesForExtension: (ext) {
        formats.add(ext);
        return ext == 'png' ? 2 * mb : 777600;
      },
      allowsExtension: (ext) => ext != 'jpg',
    );
    expect(formats, ['png', 'jpeg']);
    expect(image.filename, endsWith('.jpeg'));
    expect(image.size, 777600);
    expect(platform.encodes.last.quality, 100);
  });

  test('GIF 使用格式上限且边界字节原样上传', () async {
    const limit = 200 * 1024 + 1;
    final atLimit = _FakePlatform(
      _photo(width: 400, height: 300, format: SourceFormat.gif, size: limit),
    );
    const uri = 'content://1';
    int gifLimit(String ext) {
      expect(ext, 'gif');
      return limit;
    }

    final gif = await ImagePipeline(
      atLimit,
    ).prepare(uri, maxBytesForExtension: gifLimit);
    expect(gif.size, limit);
    expect(atLimit.encodes, isEmpty);
    final aboveLimit = _FakePlatform(
      _photo(
        width: 400,
        height: 300,
        format: SourceFormat.gif,
        size: limit + 1,
      ),
    );
    await expectLater(
      ImagePipeline(aboveLimit).prepare(uri, maxBytesForExtension: gifLimit),
      throwsA(
        isA<ImagePrepException>().having(
          (e) => e.message,
          'message',
          '动图超过 $limit B，压缩会丢掉动画，请换一张',
        ),
      ),
    );
  });

  test('站点不收 PNG 时直接给 JPEG', () async {
    final platform = _FakePlatform(
      _photo(width: 1080, height: 2400, format: SourceFormat.png),
    );
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', maxBytes: 3 * mb, allowed: {'jpg', 'gif'});
    expect(image.contentType, 'image/jpeg');
    expect(platform.encodes.every((e) => !e.png), isTrue);
  });

  test('拼图以 PNG 暂存时直接编码成 JPEG', () async {
    final platform = _FakePlatform(_photo(format: SourceFormat.png));
    final image = await ImagePipeline(
      platform,
    ).prepare('content://1', allowed: {'png', 'jpeg'}, forceJpeg: true);
    expect(image.contentType, 'image/jpeg');
    expect(image.filename, endsWith('.jpeg'));
    expect(platform.encodes.single.png, isFalse);
  });

  test('动图原样上传;超限时提示换图,不转成静态图', () async {
    final small = _FakePlatform(
      _photo(width: 400, height: 300, format: SourceFormat.gif, size: mb),
    );
    final gif = await ImagePipeline(
      small,
    ).prepare('content://1', maxBytes: 2 * mb, maxLongEdge: 320);
    expect(gif.contentType, 'image/gif');
    expect(small.encodes, isEmpty);

    final large = _FakePlatform(
      _photo(width: 400, height: 300, format: SourceFormat.gif, size: 5 * mb),
    );
    await expectLater(
      ImagePipeline(large).prepare('content://1', maxBytes: 2 * mb),
      throwsA(
        isA<ImagePrepException>().having(
          (e) => e.message,
          'message',
          contains('动图'),
        ),
      ),
    );
    expect(large.closed, isTrue);
  });

  test('压到最小仍装不下就报错,不把超限文件交出去', () async {
    final platform = _FakePlatform(_photo());
    await expectLater(
      ImagePipeline(platform).prepare('content://1', maxBytes: 10 * 1024),
      throwsA(isA<ImagePrepException>()),
    );
    expect(platform.live, isEmpty);
    expect(platform.closed, isTrue);
  });

  test('试编码中途失败时清理已保留的临时文件', () async {
    final platform = _FakePlatform(_photo(), failQuality: 92);
    await expectLater(
      ImagePipeline(platform).prepare('content://1', maxBytes: 3210000),
      throwsStateError,
    );
    expect(platform.live, isEmpty);
    expect(platform.closed, isTrue);
  });

  test('平台通道请求 sRGB 解码和去元数据编码', () async {
    const channel = MethodChannel('chh/image');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'open' => {
          'handle': 1,
          'width': 800,
          'height': 600,
          'format': 'jpeg',
          'size': 400000,
        },
        'encode' => {'path': 'prepared.jpg', 'size': 12345},
        'close' => null,
        _ => throw MissingPluginException(call.method),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final image = await const ImagePipeline().prepare('content://1');
    expect(image.path, 'prepared.jpg');
    expect(calls.map((call) => call.method), ['open', 'encode', 'close']);
    expect(calls[0].arguments, {'uri': 'content://1', 'colorSpace': 'srgb'});
    expect(calls[1].arguments, {
      'handle': 1,
      'maxSide': 800,
      'quality': 100,
      'format': 'jpeg',
      'stripMetadata': true,
    });
  });
}
