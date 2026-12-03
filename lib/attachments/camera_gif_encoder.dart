import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

enum GifFrameFormat { yuv420, bgra8888 }

class GifPlane {
  GifPlane({
    required Uint8List bytes,
    required this.rowStride,
    required this.pixelStride,
  }) : _bytes = bytes,
       _transfer = null,
       _length = bytes.length;

  /// Copy a deferred sample for transfer to the encoding isolate.
  GifPlane.captured({
    required Uint8List bytes,
    required this.rowStride,
    required this.pixelStride,
  }) : _transfer = TransferableTypedData.fromList([bytes]),
       _length = bytes.length;

  Uint8List? _bytes;
  final TransferableTypedData? _transfer;
  final int _length;
  final int rowStride;
  final int pixelStride;

  Uint8List _readBytes() => _bytes ??= _transfer!.materialize().asUint8List();
}

class GifFrame {
  const GifFrame({
    required this.width,
    required this.height,
    required this.format,
    required this.planes,
  }) : _captured = null;

  const GifFrame._prepared(this.width, this.height, this.format, this._captured)
    : planes = const [];

  final _CapturedFrame? _captured;
  final int width;
  final int height;
  final GifFrameFormat format;
  final List<GifPlane> planes;
}

class CameraGif {
  const CameraGif({
    required this.bytes,
    required this.duration,
    required this.truncated,
  });

  final Uint8List bytes;
  final Duration duration;
  final bool truncated;
}

class CameraGifEncoder {
  const CameraGifEncoder({this.libraryPath});

  static const captureDuration = Duration(seconds: 5);
  static const sampleInterval = Duration(milliseconds: 100);
  static const maxFrames = 50;
  static const maxLongEdge = 720;

  final String? libraryPath;

  CameraGifFramePreparer framePreparer() =>
      CameraGifFramePreparer._(_nativeFor(libraryPath));

  /// Releases captured samples once this clip has stopped and finished encoding.
  static void releasePreparedFrames(Iterable<GifFrame> frames) {
    for (final frame in frames) {
      frame._captured?.block.release();
    }
  }

  /// Frames occupy consecutive 100 ms capture slots.
  /// A null [targetBytes] keeps the encoder's default quality and duration.
  Future<CameraGif> encode(
    List<GifFrame> frames, {
    required int? targetBytes,
    required int rotationQuarterTurns,
    bool mirror = false,
  }) async {
    if (frames.isEmpty ||
        frames.length > maxFrames ||
        (targetBytes != null && targetBytes <= 0) ||
        rotationQuarterTurns < 0 ||
        rotationQuarterTurns > 3) {
      throw ArgumentError('Invalid GIF clip or byte limit');
    }
    final first = frames.first;
    if (first._captured != null) {
      final samples = <_CapturedFrame>[];
      for (final frame in frames) {
        final sample = frame._captured;
        if (sample == null ||
            frame.width != first.width ||
            frame.height != first.height ||
            sample.turns != rotationQuarterTurns ||
            sample.mirror != mirror) {
          throw ArgumentError('Invalid prepared camera clip');
        }
        samples.add(sample);
      }
      return _PreparedClip(
        first.width,
        first.height,
        samples,
      ).encode(libraryPath, targetBytes);
    }
    if (frames.any((frame) => frame._captured != null)) {
      throw ArgumentError('Invalid prepared camera clip');
    }
    return _encodeRawInWorker(
      libraryPath,
      frames,
      targetBytes,
      rotationQuarterTurns,
      mirror,
    );
  }
}

/// Reuses the camera-plane scratch buffer and keeps one packed YUV420 sample.
class CameraGifFramePreparer {
  CameraGifFramePreparer._(_CameraGifNative native)
    : _converter = _FrameConversion(native);

  static const _framesPerBlock = 5;
  final _FrameConversion _converter;
  _FrameBlock? _block;
  (int, int)? _dimensions;
  int _used = _framesPerBlock;

  GifFrame prepare(
    GifFrame frame, {
    required int rotationQuarterTurns,
    required bool mirror,
  }) {
    final turns = rotationQuarterTurns;
    final dimensions = _frameSize(frame, turns);
    if (_dimensions != null && dimensions != _dimensions) {
      throw ArgumentError('Camera frame size changed during capture');
    }
    final (width, height) = dimensions;
    final size = _packedFrameBytes(width, height);
    final native = _converter.native;
    if (_used == _framesPerBlock) {
      final capacity = size * _framesPerBlock;
      final base = _allocate(native, capacity);
      final block = _FrameBlock(base, native);
      try {
        native.frameFinalizer.attach(
          block,
          base.cast(),
          detach: block,
          externalSize: capacity,
        );
      } catch (_) {
        native.free(base.cast());
        rethrow;
      }
      _block = block;
      _dimensions = dimensions;
      _used = 0;
    }
    final block = _block!;
    final sample = _CapturedFrame(block, size * _used, turns, mirror);
    _converter.convert(frame, turns, mirror, sample.pixels, width, height);
    ++_used;
    return GifFrame._prepared(width, height, frame.format, sample);
  }

  void dispose() {
    _converter.dispose();
    if (_used == 0) _block?.release();
    _block = null;
    _dimensions = null;
    _used = _framesPerBlock;
  }
}

final class _FrameBlock implements Finalizable {
  _FrameBlock(this._base, this._native);

  Pointer<Uint8> _base;
  final _CameraGifNative _native;

  Pointer<Uint8> get base => _base == nullptr
      ? (throw StateError('Camera GIF frame has been released'))
      : _base;

  void release() {
    if (_base == nullptr) return;
    _native.frameFinalizer.detach(this);
    _native.free(_base.cast());
    _base = nullptr;
  }
}

final class _CapturedFrame {
  const _CapturedFrame(this.block, this.offset, this.turns, this.mirror);

  final _FrameBlock block;
  final int offset;
  final int turns;
  final bool mirror;

  Pointer<Uint8> get pixels => block.base + offset;
}

final class _PreparedClip implements Finalizable {
  const _PreparedClip(this.width, this.height, this.samples);

  final int width;
  final int height;
  final List<_CapturedFrame> samples;

  Future<CameraGif> encode(String? libraryPath, int? targetBytes) async {
    // Keep the owners alive until the worker has finished reading the pixels.
    return await _encodePreparedInWorker(
      libraryPath,
      [for (final sample in samples) sample.pixels.address],
      width,
      height,
      targetBytes,
    );
  }
}

final class _NativePlane extends Struct {
  external Pointer<Uint8> bytes;

  @Size()
  external int length;

  @Int()
  external int rowStride;

  @Int()
  external int pixelStride;
}

final _nativeLibraries = <String?, _CameraGifNative>{};

_CameraGifNative _nativeFor(String? path) =>
    _nativeLibraries.putIfAbsent(path, () => _CameraGifNative(path));

class _CameraGifNative {
  _CameraGifNative(String? path)
    : _library = switch (path) {
        final String path => DynamicLibrary.open(path),
        _ when Platform.isAndroid => DynamicLibrary.open(
          'libchh_camera_gif.so',
        ),
        _ when Platform.isIOS => DynamicLibrary.process(),
        _ => throw UnsupportedError(
          'Camera GIF encoding requires Android or iOS',
        ),
      };

  final DynamicLibrary _library;

  late final allocate = _library
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('chh_gif_alloc');

  late final free = _library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('chh_gif_free');

  late final frameFinalizer = NativeFinalizer(
    _library.lookup<NativeFinalizerFunction>('chh_gif_free'),
  );

  late final prepare = _library
      .lookupFunction<
        Int Function(
          Pointer<_NativePlane>,
          Int,
          Int,
          Int,
          Int,
          Int,
          Pointer<Uint8>,
          Int,
          Int,
          Pointer<Uint8>,
        ),
        int Function(
          Pointer<_NativePlane>,
          int,
          int,
          int,
          int,
          int,
          Pointer<Uint8>,
          int,
          int,
          Pointer<Uint8>,
        )
      >('chh_gif_prepare_frame');

  late final encode = _library
      .lookupFunction<
        Int Function(
          Pointer<Pointer<Uint8>>,
          Int,
          Int,
          Int,
          Pointer<Uint8>,
          Int,
          Pointer<Int32>,
        ),
        int Function(
          Pointer<Pointer<Uint8>>,
          int,
          int,
          int,
          Pointer<Uint8>,
          int,
          Pointer<Int32>,
        )
      >('chh_gif_encode_prepared_frames');
}

Pointer<Uint8> _allocate(_CameraGifNative native, int size) {
  final pointer = native.allocate(size);
  if (pointer == nullptr) throw const OutOfMemoryError();
  return pointer;
}

int _packedFrameBytes(int width, int height) =>
    width * height + 2 * ((width + 1) ~/ 2) * ((height + 1) ~/ 2);

(int, int) _frameSize(GifFrame frame, int turns) {
  if (frame.width <= 0 ||
      frame.height <= 0 ||
      frame.width > 8192 ||
      frame.height > 8192 ||
      turns < 0 ||
      turns > 3) {
    throw ArgumentError('Invalid camera frame dimensions or orientation');
  }
  final rotatedWidth = turns.isOdd ? frame.height : frame.width;
  final rotatedHeight = turns.isOdd ? frame.width : frame.height;
  final originalLongEdge = math.max(rotatedWidth, rotatedHeight);
  final inputBytes = frame.planes.fold<int>(
    0,
    (sum, plane) => sum + plane._length,
  );
  for (final edge in [CameraGifEncoder.maxLongEdge, 640, 560, 480, 400]) {
    if (edge > originalLongEdge && edge != 400) continue;
    final width = math.max(1, (rotatedWidth * edge / originalLongEdge).round());
    final height = math.max(
      1,
      (rotatedHeight * edge / originalLongEdge).round(),
    );
    final retained =
        _packedFrameBytes(width, height) * CameraGifEncoder.maxFrames;
    // 720×405 fits alongside the native quantizer after capture scratch is freed.
    // During capture, account for the delivered planes and their staging copy.
    if (retained <= 23040000 &&
        retained + 2 * inputBytes + width * height * 3 <= 31000000) {
      return (width, height);
    }
  }
  throw ArgumentError('Camera frame exceeds the capture memory budget');
}

class _FrameConversion {
  _FrameConversion(this.native);

  final _CameraGifNative native;
  Pointer<Uint8> _storage = nullptr;
  int _capacity = 0;

  void convert(
    GifFrame frame,
    int turns,
    bool mirror,
    Pointer<Uint8> output,
    int width,
    int height,
  ) {
    final planeCount = frame.format == GifFrameFormat.yuv420 ? 3 : 1;
    if (frame.planes.length != planeCount) {
      throw ArgumentError('Invalid camera frame layout');
    }
    final metadataSize = planeCount * sizeOf<_NativePlane>();
    final planesEnd = frame.planes.fold<int>(
      metadataSize,
      (sum, plane) => sum + plane._length,
    );
    final size = planesEnd + width * height * 3;
    if (size > _capacity) {
      dispose();
      _storage = _allocate(native, size);
      _capacity = size;
    }

    final planes = _storage.cast<_NativePlane>();
    var offset = metadataSize;
    for (var index = 0; index < planeCount; index++) {
      final plane = frame.planes[index];
      final bytes = plane._readBytes();
      final address = _storage + offset;
      address.asTypedList(bytes.length).setAll(0, bytes);
      planes[index]
        ..bytes = address
        ..length = bytes.length
        ..rowStride = plane.rowStride
        ..pixelStride = plane.pixelStride;
      offset += bytes.length;
    }
    final converted = native.prepare(
      planes,
      frame.width,
      frame.height,
      frame.format.index,
      turns,
      mirror ? 1 : 0,
      output,
      width,
      height,
      _storage + planesEnd,
    );
    if (converted != 1) throw ArgumentError('Invalid camera frame planes');
  }

  void dispose() {
    if (_storage != nullptr) native.free(_storage.cast());
    _storage = nullptr;
    _capacity = 0;
  }
}

// Worker closures carry only raw test/retry frames or native addresses.
Future<CameraGif> _encodePreparedInWorker(
  String? libraryPath,
  List<int> samples,
  int width,
  int height,
  int? targetBytes,
) => Isolate.run(
  () => _encodePrepared(
    _nativeFor(libraryPath),
    samples,
    width,
    height,
    targetBytes,
  ),
  debugName: 'camera-gif',
);

Future<CameraGif> _encodeRawInWorker(
  String? libraryPath,
  List<GifFrame> frames,
  int? targetBytes,
  int turns,
  bool mirror,
) => Isolate.run(
  () => _encodeRaw(_nativeFor(libraryPath), frames, targetBytes, turns, mirror),
  debugName: 'camera-gif',
);

CameraGif _encodeRaw(
  _CameraGifNative native,
  List<GifFrame> frames,
  int? targetBytes,
  int turns,
  bool mirror,
) {
  final first = frames.first;
  final (width, height) = _frameSize(first, turns);
  final frameSize = _packedFrameBytes(width, height);
  final converter = _FrameConversion(native);
  final pixels = Map<GifFrame, Pointer<Uint8>>.identity();
  try {
    final samples = <int>[];
    for (final frame in frames) {
      if (frame.width != first.width || frame.height != first.height) {
        throw ArgumentError('Invalid camera frame layout');
      }
      var address = pixels[frame];
      if (address == null) {
        address = _allocate(native, frameSize);
        pixels[frame] = address;
        converter.convert(frame, turns, mirror, address, width, height);
      }
      samples.add(address.address);
    }
    converter.dispose();
    return _encodePrepared(native, samples, width, height, targetBytes);
  } finally {
    converter.dispose();
    for (final address in pixels.values) {
      native.free(address.cast());
    }
  }
}

CameraGif _encodePrepared(
  _CameraGifNative native,
  List<int> samples,
  int width,
  int height,
  int? targetBytes,
) {
  // LZW uses at most 12 bits per code plus GIF sub-block framing.
  final maxEncodedBytes = (width * height * 2 + 1024) * samples.length + 1024;
  final capacity = math.min(targetBytes ?? maxEncodedBytes, maxEncodedBytes);
  final addressBytes = samples.length * sizeOf<Pointer<Uint8>>();
  final result = _allocate(native, addressBytes + sizeOf<Int32>() + capacity);
  try {
    final pointers = result.cast<Pointer<Uint8>>();
    final duration = (result + addressBytes).cast<Int32>();
    final output = result + addressBytes + sizeOf<Int32>();
    for (var i = 0; i < samples.length; i++) {
      pointers[i] = Pointer.fromAddress(samples[i]);
    }
    final size = native.encode(
      pointers,
      width,
      height,
      samples.length,
      output,
      capacity,
      duration,
    );
    if (size <= 0) {
      throw StateError(
        size == 0
            ? 'Camera GIF exceeds the byte limit'
            : 'Camera GIF encode failed',
      );
    }
    final retained = Duration(milliseconds: duration.value * 10);
    return CameraGif(
      bytes: Uint8List.fromList(output.asTypedList(size)),
      duration: retained,
      truncated: retained < CameraGifEncoder.sampleInterval * samples.length,
    );
  } finally {
    native.free(result.cast());
  }
}
