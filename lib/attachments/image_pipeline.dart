/// 上传前的图片处理：转到 sRGB、去元数据、按字节预算压缩。
/// PNG 优先无损重编码。JPEG 先保住质量 85，再按尺寸阶梯缩小。
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../parser/image_dimensions.dart';
import 'camera_gif_encoder.dart';
import 'image_platform.dart';

class PreparedImage {
  final String path;
  final int size;
  final String filename;
  final String contentType;

  const PreparedImage({
    required this.path,
    required this.size,
    required this.filename,
    required this.contentType,
  });
}

class ImagePrepException implements Exception {
  final String message;
  const ImagePrepException(this.message);

  @override
  String toString() => message;
}

class ImagePipeline {
  final ImagePlatform platform;
  final CameraGifEncoder _cameraGifEncoder;

  const ImagePipeline([
    this.platform = const ChannelImagePlatform(),
    this._cameraGifEncoder = const CameraGifEncoder(),
  ]);

  static const maxSide = 4096;
  static const minSide = 1280;
  static const topQuality = 100;
  static const keepQuality = 85;
  static const floorQuality = 60;

  Future<PreparedImage> reencodeGif(
    PreparedImage image, {
    required int maxBytes,
  }) async {
    final source = File(image.path);
    final frames = await _cameraGifFrames(await source.readAsBytes());
    final CameraGif gif;
    try {
      gif = await _cameraGifEncoder.encode(
        frames,
        targetBytes: maxBytes,
        rotationQuarterTurns: 0,
      );
    } finally {
      CameraGifEncoder.releasePreparedFrames(frames);
    }
    final retry = File(
      '${source.parent.path}/retry-${DateTime.now().microsecondsSinceEpoch}.gif',
    );
    try {
      await retry.writeAsBytes(gif.bytes);
      return _done(EncodedImage(retry.path, gif.bytes.length), 'gif');
    } catch (_) {
      await platform.discard(retry.path);
      rethrow;
    }
  }

  /// Camera clips can be retried from their saved GIF without retaining raw
  /// preview frames in composer memory or in the draft.
  Future<List<GifFrame>> _cameraGifFrames(Uint8List bytes) async {
    final size = readImageDimensions(bytes);
    if (size == null || size.longEdge > CameraGifEncoder.maxLongEdge) {
      throw const FormatException('Unsupported camera GIF dimensions');
    }
    final codec = await ui.instantiateImageCodec(bytes);
    final frames = <GifFrame>[];
    CameraGifFramePreparer? preparer;
    var elapsedMs = 0;
    try {
      preparer = _cameraGifEncoder.framePreparer();
      if (codec.frameCount > CameraGifEncoder.maxFrames) {
        throw const FormatException('Too many camera GIF frames');
      }
      for (var index = 0; index < codec.frameCount; index++) {
        final frame = await codec.getNextFrame();
        final raster = frame.image;
        try {
          elapsedMs += frame.duration.inMilliseconds;
          if (elapsedMs > CameraGifEncoder.captureDuration.inMilliseconds) {
            throw const FormatException('Camera GIF exceeds the clip duration');
          }
          const slot = CameraGifEncoder.sampleInterval;
          final slots = (elapsedMs / slot.inMilliseconds).round();
          if (slots <= frames.length) continue;
          final data = (await raster.toByteData())!;
          final pixels = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
          for (var i = 0; i < pixels.length; i += 4) {
            if (pixels[i + 3] != 255) {
              throw const FormatException('Camera GIF must be opaque');
            }
            final red = pixels[i];
            pixels[i] = pixels[i + 2];
            pixels[i + 2] = red;
          }
          final raw = GifFrame(
            width: raster.width,
            height: raster.height,
            format: GifFrameFormat.bgra8888,
            planes: [
              GifPlane(
                bytes: pixels,
                rowStride: raster.width * 4,
                pixelStride: 4,
              ),
            ],
          );
          final sample = preparer.prepare(
            raw,
            rotationQuarterTurns: 0,
            mirror: false,
          );
          while (frames.length < slots) {
            frames.add(sample);
          }
        } finally {
          raster.dispose();
        }
      }
    } catch (_) {
      CameraGifEncoder.releasePreparedFrames(frames);
      rethrow;
    } finally {
      preparer?.dispose();
      codec.dispose();
    }
    return frames;
  }

  /// [maxLongEdge] 采用已知的站点存图上限，动图保留原字节。
  /// [maxBytesForExtension] 按输出格式提供预算，返回 null 表示该格式不限制大小。
  Future<PreparedImage> prepare(
    String uri, {
    int? maxBytes,
    int? Function(String extension)? maxBytesForExtension,
    int? maxLongEdge,
    Set<String> allowed = const {},
    bool Function(String extension)? allowsExtension,
    bool forceJpeg = false,
  }) async {
    final SourceImage source;
    try {
      source = await platform.open(uri);
    } catch (_) {
      throw const ImagePrepException('无法读取这张图片');
    }
    try {
      return await _prepare(
        source,
        maxBytesForExtension ?? (_) => maxBytes,
        maxLongEdge,
        allowsExtension ?? (ext) => allowed.isEmpty || allowed.contains(ext),
        forceJpeg,
      );
    } finally {
      await platform.close(source.handle);
    }
  }

  Future<PreparedImage> _prepare(
    SourceImage source,
    int? Function(String extension) maxBytesForExtension,
    int? maxLongEdge,
    bool Function(String extension) allows,
    bool forceJpeg,
  ) async {
    bool fits(EncodedImage e, int? limit) => limit == null || e.size <= limit;
    const forbidden = ImagePrepException('这个版块不能上传这种格式的图片');

    if (source.format == SourceFormat.gif) {
      if (forceJpeg) throw const ImagePrepException('无法将动图转成拼图');
      if (!allows('gif')) throw forbidden;
      final limit = maxBytesForExtension('gif');
      if (limit != null && source.size > limit) {
        throw ImagePrepException('动图超过 ${_formatBytes(limit)}，压缩会丢掉动画，请换一张');
      }
      return _done(await platform.original(source.handle), 'gif');
    }
    final side = math.min(
      source.longestSide,
      math.min(maxSide, maxLongEdge ?? maxSide),
    );
    if (side <= 0) throw const ImagePrepException('无法读取这张图片');
    if (source.format == SourceFormat.png && allows('png') && !forceJpeg) {
      final limit = maxBytesForExtension('png');
      final lossless = await platform.encode(
        source.handle,
        maxSide: side,
        quality: 100,
        png: true,
      );
      if (fits(lossless, limit)) return _done(lossless, 'png');
      await platform.discard(lossless.path);
      if (!allows('jpg') && !allows('jpeg')) {
        throw ImagePrepException('这张图片压缩后仍超过 ${_formatBytes(limit!)}');
      }
    }

    final jpegExtension = allows('jpg') ? 'jpg' : 'jpeg';
    if (!allows(jpegExtension)) throw forbidden;
    final maxBytes = maxBytesForExtension(jpegExtension);
    final kept = await platform.encode(
      source.handle,
      maxSide: side,
      quality: topQuality,
    );
    if (fits(kept, maxBytes)) return _done(kept, jpegExtension);
    await platform.discard(kept.path);
    final limit = maxBytes!;

    final smallest = math.min(side, minSide);
    var current = side;
    while (true) {
      final best = await _bestQuality(
        source.handle,
        current,
        keepQuality,
        current == side ? topQuality - 1 : topQuality,
        limit,
      );
      if (best != null) return _done(best, jpegExtension);
      if (current == smallest) break;
      current = math.max(smallest, current * 88 ~/ 100);
    }

    final best = await _bestQuality(
      source.handle,
      smallest,
      floorQuality,
      keepQuality - 1,
      limit,
    );
    if (best != null) return _done(best, jpegExtension);
    throw ImagePrepException('这张图片压缩后仍超过 ${_formatBytes(limit)}');
  }

  Future<EncodedImage?> _bestQuality(
    int handle,
    int side,
    int low,
    int high,
    int limit,
  ) async {
    final floor = await platform.encode(handle, maxSide: side, quality: low);
    if (floor.size > limit) {
      await platform.discard(floor.path);
      return null;
    }
    var best = floor;
    var lo = low + 1;
    var hi = high;
    try {
      while (lo <= hi) {
        final mid = (lo + hi) ~/ 2;
        final e = await platform.encode(handle, maxSide: side, quality: mid);
        if (e.size <= limit) {
          final previous = best;
          best = e;
          await platform.discard(previous.path);
          lo = mid + 1;
        } else {
          await platform.discard(e.path);
          hi = mid - 1;
        }
      }
      return best;
    } catch (_) {
      await platform.discard(best.path);
      rethrow;
    }
  }

  PreparedImage _done(EncodedImage e, String ext) => PreparedImage(
    path: e.path,
    size: e.size,
    filename: 'image_${DateTime.now().microsecondsSinceEpoch}.$ext',
    contentType: switch (ext) {
      'png' => 'image/png',
      'gif' => 'image/gif',
      _ => 'image/jpeg',
    },
  );
}

String _formatBytes(int bytes) {
  for (final (scale, unit) in const [(1024 * 1024, 'MB'), (1024, 'KB')]) {
    if (bytes >= scale && bytes * 100 % scale == 0) {
      final value = (bytes / scale).toString().replaceFirst(
        RegExp(r'\.0$'),
        '',
      );
      return '$value $unit';
    }
  }
  return '$bytes B';
}
