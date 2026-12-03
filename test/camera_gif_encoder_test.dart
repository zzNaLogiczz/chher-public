import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/camera_gif_encoder.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:flutter_test/flutter_test.dart';

const _testBudget = 2 * 1024 * 1024;

void main() {
  group('camera GIF native encoding', () {
    late Directory temp;
    late CameraGifEncoder encoder;

    setUpAll(() async {
      temp = Directory.systemTemp.createTempSync('chh-gif-test-');
      final extension = Platform.isMacOS ? 'dylib' : 'so';
      final library = '${temp.path}/libchh_camera_gif.$extension';
      final compilation = await Process.run(Platform.isMacOS ? 'xcrun' : 'cc', [
        if (Platform.isMacOS) ...['--sdk', 'macosx', 'clang'],
        '-O3',
        '-fPIC',
        '-fvisibility=hidden',
        '-shared',
        '-Ithird_party/giflib',
        'native/camera_gif/camera_gif.c',
        'third_party/giflib/egif_lib.c',
        'third_party/giflib/gifalloc.c',
        'third_party/giflib/gif_hash.c',
        'third_party/giflib/openbsd-reallocarray.c',
        '-o',
        library,
      ]);
      expect(compilation.exitCode, 0, reason: '${compilation.stderr}');
      encoder = CameraGifEncoder(libraryPath: library);
    });

    tearDownAll(() => temp.deleteSync(recursive: true));

    test('keeps a clip larger than 2 MiB when the budget permits it', () async {
      final random = math.Random(7);
      final frames = [
        for (var i = 0; i < 20; i++)
          _bgra(
            400,
            280,
            (_, _) => List.generate(3, (_) => random.nextInt(256)),
          ),
      ];
      final unlimited = await encoder.encode(
        frames,
        targetBytes: null,
        rotationQuarterTurns: 0,
      );
      expect(unlimited.bytes.length, greaterThan(_testBudget));
      expect(_GifInfo(unlimited.bytes).frames, hasLength(frames.length));
      final exact = await encoder.encode(
        frames,
        targetBytes: unlimited.bytes.length,
        rotationQuarterTurns: 0,
      );
      expect(exact.bytes, unlimited.bytes);
    });

    test('decodes all 50 frames at 10 fps under the upload limit', () async {
      final frame = _bgra(
        640,
        360,
        (_, _) => const [180, 95, 45],
        transferable: true,
      );
      final clip = await encoder.encode(
        List.filled(50, frame),
        targetBytes: _testBudget,
        rotationQuarterTurns: 0,
      );
      final info = _GifInfo(clip.bytes);
      expect((info.width, info.height, info.colors), (640, 360, 256));
      expect(info.frames.map((frame) => frame.delay), List.filled(50, 10));
      expect(clip.bytes.length, lessThanOrEqualTo(_testBudget));
      expect(clip.duration, const Duration(seconds: 5));
      expect(clip.truncated, false);

      final codec = await ui.instantiateImageCodec(clip.bytes);
      addTearDown(codec.dispose);
      expect(codec.frameCount, 50);
      for (var i = 0; i < codec.frameCount; i++) {
        final frame = await codec.getNextFrame();
        try {
          expect((frame.image.width, frame.image.height), (640, 360));
          expect(frame.duration, const Duration(milliseconds: 100));
        } finally {
          frame.image.dispose();
        }
      }
    });

    test('keeps the 720px rung when 8 fps fits the byte budget', () async {
      const width = 1280;
      const height = 720;
      final chroma = GifPlane(
        bytes: Uint8List(width * height ~/ 4)
          ..fillRange(0, width * height ~/ 4, 128),
        rowStride: width ~/ 2,
        pixelStride: 1,
      );
      final preparer = encoder.framePreparer();
      final frames = <GifFrame>[];
      try {
        for (var i = 0; i < 10; i++) {
          final luma = Uint8List(width * height);
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              luma[y * width + x] = (x + y * 3 + i * 31) & 255;
            }
          }
          frames.add(
            preparer.prepare(
              GifFrame(
                width: width,
                height: height,
                format: GifFrameFormat.yuv420,
                planes: [
                  GifPlane(bytes: luma, rowStride: width, pixelStride: 1),
                  chroma,
                  chroma,
                ],
              ),
              rotationQuarterTurns: 1,
              mirror: false,
            ),
          );
        }
      } finally {
        preparer.dispose();
      }

      final full = await encoder.encode(
        frames,
        targetBytes: _testBudget,
        rotationQuarterTurns: 1,
      );
      final fullInfo = _GifInfo(full.bytes);
      expect(
        (fullInfo.width, fullInfo.height, fullInfo.colors),
        (405, 720, 256),
      );
      expect(fullInfo.frames.map((frame) => frame.delay), List.filled(10, 10));

      final reduced = await encoder.encode(
        frames,
        targetBytes: full.bytes.length - 1,
        rotationQuarterTurns: 1,
      );
      final info = _GifInfo(reduced.bytes);
      expect((info.width, info.height, info.colors), (405, 720, 256));
      expect(info.frames.map((frame) => frame.delay), [
        13,
        12,
        13,
        12,
        13,
        12,
        13,
        12,
      ]);
      expect(reduced.duration, full.duration);
      expect(reduced.truncated, false);
      final codec = await ui.instantiateImageCodec(reduced.bytes);
      addTearDown(codec.dispose);
      expect(codec.frameCount, 8);
    });

    test(
      'moves through the prescribed settings before keeping a prefix',
      () async {
        final random = math.Random(42);
        final frames = [
          for (var i = 0; i < 10; i++)
            _bgra(
              400,
              280,
              (_, _) => [
                random.nextInt(256),
                random.nextInt(256),
                random.nextInt(256),
              ],
            ),
        ];
        const stages = [
          (400, 280, 256, 10),
          (400, 280, 256, 8),
          (360, 252, 256, 8),
          (320, 224, 256, 8),
          (320, 224, 128, 8),
          (320, 224, 64, 8),
        ];
        var cap = _testBudget;
        late CameraGif fullFloor;
        for (final (width, height, colors, fps) in stages) {
          final clip = await encoder.encode(
            frames,
            targetBytes: cap,
            rotationQuarterTurns: 0,
          );
          final info = _GifInfo(clip.bytes);
          expect(
            (info.width, info.height, info.colors),
            (width, height, colors),
          );
          final delays = fps == 10
              ? List.filled(10, 10)
              : [13, 12, 13, 12, 13, 12, 13, 12];
          expect(info.frames.map((frame) => frame.delay), delays);
          expect(clip.duration, const Duration(seconds: 1));
          expect(clip.truncated, false);
          expect(clip.bytes.length, lessThanOrEqualTo(cap));
          cap = clip.bytes.length - 1;
          fullFloor = clip;
        }

        cap = (cap / 2).floor();
        final trimmed = await encoder.encode(
          frames,
          targetBytes: cap,
          rotationQuarterTurns: 0,
        );
        final info = _GifInfo(trimmed.bytes);
        final floorInfo = _GifInfo(fullFloor.bytes);
        expect((info.width, info.height, info.colors), (320, 224, 64));
        expect(trimmed.bytes.length, lessThanOrEqualTo(cap));
        expect(info.frames.length, inInclusiveRange(1, 7));
        expect(trimmed.truncated, true);
        expect(
          trimmed.duration,
          Duration(
            milliseconds: info.frames.fold(
              0,
              (sum, frame) => sum + 10 * frame.delay,
            ),
          ),
        );
        expect(
          floorInfo.frames[info.frames.length].endOffset + 1,
          greaterThan(cap),
        );

        final fullCodec = await ui.instantiateImageCodec(fullFloor.bytes);
        addTearDown(fullCodec.dispose);
        final trimmedCodec = await ui.instantiateImageCodec(trimmed.bytes);
        addTearDown(trimmedCodec.dispose);
        expect(trimmedCodec.frameCount, info.frames.length);
        expect(fullCodec.frameCount, floorInfo.frames.length);
        for (var i = 0; i < trimmedCodec.frameCount; i++) {
          expect(await _decode(trimmedCodec), await _decode(fullCodec));
        }

        await expectLater(
          encoder.encode(
            frames.take(1).toList(),
            targetBytes: 200,
            rotationQuarterTurns: 0,
          ),
          throwsStateError,
        );
      },
    );

    test('retains pixels behind transparent frame differences', () async {
      List<int> color(int x, int y) => [
        10 + 10 * (x % 7),
        90 + 10 * (y % 12),
        85 + 10 * ((x + y) % 7),
      ];
      final first = _bgra(80, 40, color);
      final changed = _bgra(
        80,
        40,
        (x, y) => x >= 38 && x <= 42 && y >= 18 && y <= 22
            ? [255, 0, 0]
            : color(x, y),
      );
      final clip = await encoder.encode(
        [first, changed, changed, first],
        targetBytes: _testBudget,
        rotationQuarterTurns: 0,
      );
      final info = _GifInfo(clip.bytes);
      final transparent = info.colors - 1;
      expect(info.frames.map((frame) => frame.transparent), [
        null,
        transparent,
        transparent,
        transparent,
      ]);
      expect(info.frames.map((frame) => frame.disposal), [1, 1, 1, 1]);
      expect(
        info.frames[2].dataLength,
        lessThan(info.frames.first.dataLength ~/ 4),
      );

      final codec = await ui.instantiateImageCodec(clip.bytes);
      addTearDown(codec.dispose);
      expect(codec.frameCount, 4);
      final frame0 = await _decode(codec);
      final frame1 = await _decode(codec);
      final frame2 = await _decode(codec);
      expect(
        _pixel(frame0, info.width, 12, 9),
        _pixel(frame1, info.width, 12, 9),
      );
      expect(
        _pixel(frame1, info.width, info.width ~/ 2, info.height ~/ 2)[0],
        greaterThan(225),
      );
      expect(
        _pixel(frame0, info.width, info.width ~/ 2, info.height ~/ 2)[0],
        lessThan(90),
      );
      expect(frame2, frame1);
      expect(await _decode(codec), frame0);
    });

    test(
      'averages narrow stripes when downsampling the camera image',
      () async {
        final frame = _bgra(1920, 960, (x, _) {
          final value = x % 3 == 1 ? 255 : 0;
          return [value, value, value];
        });
        final clip = await encoder.encode(
          [frame],
          targetBytes: _testBudget,
          rotationQuarterTurns: 0,
        );
        final info = _GifInfo(clip.bytes);
        expect(info.width, 640);
        final codec = await ui.instantiateImageCodec(clip.bytes);
        addTearDown(codec.dispose);
        final pixels = await _decode(codec);
        for (var x = 0; x < info.width; x++) {
          final pixel = _pixel(pixels, info.width, x, info.height ~/ 2);
          expect(pixel.take(3), everyElement(inInclusiveRange(72, 98)));
          expect(pixel[3], 255);
        }
      },
    );

    test('reencodes a saved camera GIF under the retry budget', () async {
      final random = math.Random(513);
      final frames = [
        for (var i = 0; i < 6; i++)
          _bgra(
            400,
            240,
            (_, _) => List.generate(3, (_) => random.nextInt(256)),
          ),
      ];
      final initial = await encoder.encode(
        frames,
        targetBytes: _testBudget,
        rotationQuarterTurns: 0,
      );
      final source = await File(
        '${temp.path}/capture.gif',
      ).writeAsBytes(initial.bytes);
      final budget = initial.bytes.length ~/ 2;
      final retry = await ImagePipeline(const ChannelImagePlatform(), encoder)
          .reencodeGif(
            PreparedImage(
              path: source.path,
              size: initial.bytes.length,
              filename: 'capture.gif',
              contentType: 'image/gif',
            ),
            maxBytes: budget,
          );
      expect(retry.size, lessThanOrEqualTo(budget));
      expect(retry.contentType, 'image/gif');
      expect(await source.readAsBytes(), initial.bytes);
      final bytes = await File(retry.path).readAsBytes();
      final info = _GifInfo(bytes);
      expect(info.frames.length, greaterThan(1));
      expect(
        info.frames.fold(0, (sum, frame) => sum + frame.delay),
        lessThanOrEqualTo(60),
      );
      final codec = await ui.instantiateImageCodec(bytes);
      addTearDown(codec.dispose);
      expect(codec.frameCount, info.frames.length);
    });

    test(
      'handles padded BGRA planes, clockwise rotation and mirroring',
      () async {
        final frame = _bgra(4, 2, (x, y) {
          if (x < 2) return y == 0 ? [255, 0, 0] : [0, 0, 255];
          return y == 0 ? [0, 255, 0] : [255, 255, 255];
        }, padding: 6);
        final clip = await encoder.encode(
          [frame],
          targetBytes: 100000,
          rotationQuarterTurns: 1,
          mirror: true,
        );
        expect(
          (_GifInfo(clip.bytes).width, _GifInfo(clip.bytes).height),
          (200, 400),
        );
        final codec = await ui.instantiateImageCodec(clip.bytes);
        addTearDown(codec.dispose);
        final pixels = await _decode(codec);
        void expectColor(int x, int y, List<int> rgba) {
          final pixel = _pixel(pixels, 200, x, y);
          for (var channel = 0; channel < rgba.length; channel++) {
            expect(pixel[channel], closeTo(rgba[channel], 2));
          }
        }

        expectColor(15, 15, [255, 0, 0, 255]);
        expectColor(184, 15, [0, 0, 255, 255]);
        expectColor(15, 384, [0, 255, 0, 255]);
        expect(_pixel(pixels, 200, 184, 384), everyElement(greaterThan(230)));
      },
    );

    test('prepares 720p CameraX planes at a 720px long edge', () {
      const sourceWidth = 1280;
      const sourceHeight = 720;
      final y = Uint8List(sourceWidth * sourceHeight);
      final uv = Uint8List(sourceWidth * sourceHeight ~/ 2)
        ..fillRange(0, sourceWidth * sourceHeight ~/ 2, 128);
      final frame = GifFrame(
        width: sourceWidth,
        height: sourceHeight,
        format: GifFrameFormat.yuv420,
        planes: [
          GifPlane(bytes: y, rowStride: sourceWidth, pixelStride: 1),
          GifPlane(bytes: uv, rowStride: sourceWidth, pixelStride: 2),
          GifPlane(bytes: uv, rowStride: sourceWidth, pixelStride: 2),
        ],
      );
      final preparer = encoder.framePreparer();
      addTearDown(preparer.dispose);
      final prepared = preparer.prepare(
        frame,
        rotationQuarterTurns: 1,
        mirror: true,
      );
      expect((prepared.width, prepared.height), (405, 720));
      expect(
        () => preparer.prepare(frame, rotationQuarterTurns: 0, mirror: false),
        throwsArgumentError,
      );
    });

    test(
      'encodes prepared camera frames after disposing scratch storage',
      () async {
        final first = _bgra(80, 40, (x, y) => [3 * x, 5 * y, 90], padding: 6);
        final changed = _bgra(80, 40, (x, y) => [5 * y, 3 * x, 45], padding: 6);
        final raw = [first, changed, first, changed, first, changed];
        final preparer = encoder.framePreparer();
        final prepared = <GifFrame>[];
        try {
          for (final frame in raw) {
            prepared.add(
              preparer.prepare(frame, rotationQuarterTurns: 1, mirror: true),
            );
          }
        } finally {
          preparer.dispose();
        }

        expect((prepared.first.width, prepared.first.height), (200, 400));
        prepared.add(prepared.last);
        final rawClip = await encoder.encode(
          [...raw, raw.last],
          targetBytes: _testBudget,
          rotationQuarterTurns: 1,
          mirror: true,
        );
        final preparedClip = await encoder.encode(
          prepared,
          targetBytes: _testBudget,
          rotationQuarterTurns: 1,
          mirror: true,
        );
        expect(preparedClip.duration, const Duration(milliseconds: 700));
        expect(preparedClip.truncated, false);
        final rawCodec = await ui.instantiateImageCodec(rawClip.bytes);
        addTearDown(rawCodec.dispose);
        final preparedCodec = await ui.instantiateImageCodec(
          preparedClip.bytes,
        );
        addTearDown(preparedCodec.dispose);
        expect(preparedCodec.frameCount, 7);
        for (var i = 0; i < preparedCodec.frameCount; i++) {
          expect(await _decode(preparedCodec), await _decode(rawCodec));
        }
        CameraGifEncoder.releasePreparedFrames(prepared);
        CameraGifEncoder.releasePreparedFrames(prepared);
        await expectLater(
          encoder.encode(
            prepared,
            targetBytes: _testBudget,
            rotationQuarterTurns: 1,
            mirror: true,
          ),
          throwsStateError,
        );
      },
    );

    test(
      'validates staggered YUV planes and permits unpadded last rows',
      () async {
        final frame = GifFrame(
          width: 6,
          height: 4,
          format: GifFrameFormat.yuv420,
          planes: [
            GifPlane(
              bytes: Uint8List(33)..fillRange(0, 33, 160),
              rowStride: 9,
              pixelStride: 1,
            ),
            GifPlane(
              bytes: Uint8List(12)..fillRange(0, 12, 128),
              rowStride: 7,
              pixelStride: 2,
            ),
            GifPlane(
              bytes: Uint8List(12)..fillRange(0, 12, 128),
              rowStride: 7,
              pixelStride: 2,
            ),
          ],
        );
        final clip = await encoder.encode(
          [frame],
          targetBytes: 100000,
          rotationQuarterTurns: 0,
        );
        final codec = await ui.instantiateImageCodec(clip.bytes);
        addTearDown(codec.dispose);
        expect(_pixel(await _decode(codec), 400, 12, 9), [160, 160, 160, 255]);
        final invalid = GifFrame(
          width: frame.width,
          height: frame.height,
          format: frame.format,
          planes: [
            frame.planes[0],
            frame.planes[1],
            GifPlane(bytes: Uint8List(11), rowStride: 7, pixelStride: 2),
          ],
        );
        await expectLater(
          encoder.encode(
            [invalid],
            targetBytes: 100000,
            rotationQuarterTurns: 0,
          ),
          throwsArgumentError,
        );
      },
    );
  }, skip: !Platform.isMacOS && !Platform.isLinux);
}

GifFrame _bgra(
  int width,
  int height,
  List<int> Function(int, int) rgb, {
  int padding = 0,
  bool transferable = false,
}) {
  final stride = width * 4 + padding;
  final bytes = Uint8List(stride * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final [r, g, b] = rgb(x, y);
      final offset = y * stride + x * 4;
      bytes[offset] = b;
      bytes[offset + 1] = g;
      bytes[offset + 2] = r;
      bytes[offset + 3] = 255;
    }
  }
  return GifFrame(
    width: width,
    height: height,
    format: GifFrameFormat.bgra8888,
    planes: [
      if (transferable)
        GifPlane.captured(bytes: bytes, rowStride: stride, pixelStride: 4)
      else
        GifPlane(bytes: bytes, rowStride: stride, pixelStride: 4),
    ],
  );
}

Future<Uint8List> _decode(ui.Codec codec) async {
  final frame = await codec.getNextFrame();
  try {
    final bytes = (await frame.image.toByteData())!;
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    frame.image.dispose();
  }
}

List<int> _pixel(Uint8List data, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return data.sublist(offset, offset + 4);
}

class _GifInfo {
  _GifInfo(Uint8List bytes)
    : width = bytes[6] + (bytes[7] << 8),
      height = bytes[8] + (bytes[9] << 8),
      colors = 2 << (bytes[10] & 7) {
    expect(String.fromCharCodes(bytes.take(6)), 'GIF89a');
    expect(bytes[10] & 0x80, 0x80);
    int word(int offset) => bytes[offset] + (bytes[offset + 1] << 8);
    var offset = 13 + colors * 3;
    var delay = 0;
    var disposal = 0;
    int? transparent;
    int skipBlocks(int start) {
      var i = start;
      while (bytes[i] != 0) {
        i += bytes[i] + 1;
      }
      return i + 1;
    }

    while (bytes[offset] != 0x3b) {
      switch (bytes[offset]) {
        case 0x21:
          if (bytes[offset + 1] == 0xf9) {
            expect(bytes[offset + 2], 4);
            final packed = bytes[offset + 3];
            disposal = (packed >> 2) & 7;
            delay = word(offset + 4);
            transparent = packed & 1 == 1 ? bytes[offset + 6] : null;
          }
          offset = skipBlocks(offset + 2);
        case 0x2c:
          expect(
            bytes[offset + 9] & 0x80,
            0,
            reason: 'uses only the global map',
          );
          final frameWidth = word(offset + 5);
          final frameHeight = word(offset + 7);
          expect(frameWidth, inInclusiveRange(1, width - word(offset + 1)));
          expect(frameHeight, inInclusiveRange(1, height - word(offset + 3)));
          expect(bytes[offset + 10], inInclusiveRange(2, 8));
          final start = offset + 11;
          offset = skipBlocks(start);
          frames.add((
            delay: delay,
            disposal: disposal,
            transparent: transparent,
            dataLength: offset - start,
            endOffset: offset,
          ));
        default:
          fail('Unexpected GIF block ${bytes[offset]} at $offset');
      }
    }
    expect(offset, bytes.length - 1, reason: 'GIF ends at its trailer');
  }

  final int width, height, colors;
  final frames =
      <
        ({
          int delay,
          int disposal,
          int? transparent,
          int dataLength,
          int endOffset,
        })
      >[];
}
