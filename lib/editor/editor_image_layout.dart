import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'editor_document.dart';

const _width = 1600.0;
const _gap = 18.0;

List<ImageLayout> imageLayoutsFor(int count) => switch (count) {
  <= 1 => const [ImageLayout.sequential],
  2 => const [
    ImageLayout.sequential,
    ImageLayout.sideBySide,
    ImageLayout.stacked,
    ImageLayout.originalRatio,
  ],
  3 => const [
    ImageLayout.sequential,
    ImageLayout.triptych,
    ImageLayout.oneLargeTwoSmall,
    ImageLayout.originalRatio,
  ],
  4 => const [
    ImageLayout.sequential,
    ImageLayout.gridFour,
    ImageLayout.oneLargeThreeSmall,
    ImageLayout.originalRatio,
  ],
  5 => const [
    ImageLayout.sequential,
    ImageLayout.grid,
    ImageLayout.oneLargeFourSmall,
    ImageLayout.originalRatio,
  ],
  _ => const [
    ImageLayout.sequential,
    ImageLayout.grid,
    ImageLayout.originalRatio,
  ],
};

typedef ImageCollageGeometry = ({Size size, List<Rect> cells});

/// [croppedSize] returns the oriented dimensions after each photo's crop.
ImageCollageGeometry? imageCollageGeometry(
  ImageLayout layout,
  int count, {
  Size Function(int index)? croppedSize,
}) {
  // Four cells in the gallery form a 田字. The row generator also supports
  // four cells when called directly for a migrated or programmatic grid.
  if (!imageLayoutsFor(count).contains(layout) &&
      (layout != ImageLayout.grid || count != 4)) {
    return null;
  }
  if (layout == ImageLayout.originalRatio && croppedSize == null) return null;
  final half = (_width - _gap) / 2;
  final third = (_width - 2 * _gap) / 3;
  final stackedHeight = _width * 9 / 16;
  final asymmetricHeight = _width * .64;
  final leftWidth = _width * .6 - _gap / 2;
  final rightWidth = _width - leftWidth - _gap;
  final rightHeight = (asymmetricHeight - _gap) / 2;
  final cells = switch (layout) {
    ImageLayout.sequential => <Rect>[],
    ImageLayout.sideBySide => [
      Rect.fromLTWH(0, 0, half, half),
      Rect.fromLTWH(half + _gap, 0, half, half),
    ],
    ImageLayout.stacked => [
      Rect.fromLTWH(0, 0, _width, stackedHeight),
      Rect.fromLTWH(0, stackedHeight + _gap, _width, stackedHeight),
    ],
    ImageLayout.triptych => [
      for (var i = 0; i < 3; i++)
        _rounded(Rect.fromLTWH(i * (third + _gap), 0, third, third * 4 / 3)),
    ],
    ImageLayout.oneLargeTwoSmall => [
      Rect.fromLTWH(0, 0, leftWidth, asymmetricHeight),
      Rect.fromLTWH(leftWidth + _gap, 0, rightWidth, rightHeight),
      Rect.fromLTWH(
        leftWidth + _gap,
        rightHeight + _gap,
        rightWidth,
        rightHeight,
      ),
    ],
    ImageLayout.gridFour => _grid([2, 2], half),
    ImageLayout.grid => _grid(_gridRows(count), third),
    ImageLayout.oneLargeThreeSmall || ImageLayout.oneLargeFourSmall => [
      Rect.fromLTWH(0, 0, _width, _width * .6),
      ..._row(count - 1, _width * .6 + _gap, _columnWidth(count - 1)),
    ],
    ImageLayout.originalRatio => _justified(count, croppedSize!),
  };
  if (cells.isEmpty) return null;
  return (size: Size(_width, cells.last.bottom), cells: cells);
}

double _columnWidth(int count) => (_width - _gap * (count - 1)) / count;

Iterable<Rect> _row(int count, double top, double height) sync* {
  final width = _columnWidth(count);
  for (var i = 0; i < count; i++) {
    final left = i * (width + _gap);
    yield Rect.fromLTRB(
      left,
      top,
      i == count - 1 ? _width : left + width,
      top + height,
    );
  }
}

List<Rect> _grid(List<int> rows, double height) => [
  for (final (index, count) in rows.indexed)
    ..._row(count, index * (height + _gap), height),
];

List<int> _gridRows(int count) {
  final remainder = switch (count % 3) {
    1 => const [2, 2],
    2 => const [2],
    _ => const <int>[],
  };
  return [...remainder, ...List.filled((count - remainder.length * 2) ~/ 3, 3)];
}

List<Rect> _justified(int count, Size Function(int) croppedSize) {
  final ratios = List.generate(count, (i) => croppedSize(i).aspectRatio);
  const target = _width * .42;
  final cost = List.filled(count + 1, double.infinity)..[0] = 0;
  final previous = List.filled(count + 1, 0);
  final heights = List.filled(count + 1, 0.0);
  for (var end = 1; end <= count; end++) {
    var ratio = 0.0;
    for (var length = 1; length <= math.min(4, end); length++) {
      final start = end - length;
      ratio += ratios[start];
      final height = (_width - _gap * (length - 1)) / ratio;
      final delta = height - target;
      final candidate = cost[start] + delta * delta;
      if (candidate < cost[end]) {
        cost[end] = candidate;
        previous[end] = start;
        heights[end] = height;
      }
    }
  }
  final ends = <int>[];
  for (var end = count; end > 0; end = previous[end]) {
    ends.add(end);
  }
  final cells = <Rect>[];
  var top = 0.0;
  for (final end in ends.reversed) {
    final height = heights[end];
    var left = 0.0;
    for (var i = previous[end]; i < end; i++) {
      final right = i == end - 1 ? _width : left + ratios[i] * height;
      cells.add(Rect.fromLTRB(left, top, right, top + height));
      left = right + _gap;
    }
    top += height + _gap;
  }
  return cells;
}

Rect _rounded(Rect rect) => Rect.fromLTRB(
  rect.left.roundToDouble(),
  rect.top.roundToDouble(),
  rect.right.roundToDouble(),
  rect.bottom.roundToDouble(),
);

// Very long panoramas can make an entire row or its neighbor less than one
// pixel thick. Snap the shared geometry while preserving each cell and seam.
List<Rect> _rasterizeJustifiedRows(List<Rect> cells) {
  final pixels = <Rect>[];
  var top = 0.0;
  var start = 0;
  while (start < cells.length) {
    var end = start + 1;
    while (end < cells.length && cells[end].top == cells[start].top) {
      end++;
    }
    final bottom = math.max(top + 1, cells[start].bottom.roundToDouble());
    var left = 0.0;
    for (var index = start; index < end; index++) {
      final lastRight = _width - (end - index - 1) * (_gap + 1);
      final right = cells[index].right.roundToDouble().clamp(
        left + 1,
        lastRight,
      );
      pixels.add(Rect.fromLTRB(left, top, right, bottom));
      left = right + _gap;
    }
    top = bottom + _gap;
    start = end;
  }
  return pixels;
}

Rect editorImageCropRect(Size source, Rect? normalizedCrop) {
  final crop = normalizedCrop ?? const Rect.fromLTWH(0, 0, 1, 1);
  if (!crop.isFinite ||
      crop.isEmpty ||
      crop.left < 0 ||
      crop.top < 0 ||
      crop.right > 1 ||
      crop.bottom > 1) {
    throw ArgumentError.value(crop, 'normalizedCrop');
  }
  return Rect.fromLTRB(
    crop.left * source.width,
    crop.top * source.height,
    crop.right * source.width,
    crop.bottom * source.height,
  );
}

typedef EditorCollageSource = ({Uint8List bytes, Rect? crop});

/// Uses the same orientation and intrinsic dimensions as the image decoder.
Future<Size> editorEncodedImageSize(ImmutableBuffer buffer) async {
  try {
    final descriptor = await ImageDescriptor.encoded(buffer);
    try {
      return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

/// Lossless staging raster. The upload pipeline encodes the final JPEG.
Future<Uint8List> renderEditorCollage(
  ImageLayout layout,
  List<EditorCollageSource> sources,
) async {
  final originalRatio = layout == ImageLayout.originalRatio;
  final sizes = <Size>[];
  if (originalRatio) {
    for (final source in sources) {
      final size = await editorEncodedImageSize(
        await ImmutableBuffer.fromUint8List(source.bytes),
      );
      sizes.add(editorImageCropRect(size, source.crop).size);
    }
  }
  final geometry = imageCollageGeometry(
    layout,
    sources.length,
    croppedSize: (index) => sizes[index],
  );
  if (geometry == null) throw ArgumentError.value(layout, 'layout');
  final cells = originalRatio
      ? _rasterizeJustifiedRows(geometry.cells)
      : geometry.cells.map(_rounded).toList();
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  try {
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      final image = await _decode(source.bytes, _width.toInt());
      try {
        final cell = cells[i];
        final crop = editorImageCropRect(_size(image), source.crop);
        final scale = math.max(
          cell.width / crop.width,
          cell.height / crop.height,
        );
        final covered = Rect.fromCenter(
          center: crop.center,
          width: cell.width / scale,
          height: cell.height / scale,
        );
        canvas.drawImageRect(
          image,
          originalRatio ? crop : covered,
          cell,
          Paint()..filterQuality = FilterQuality.medium,
        );
      } finally {
        image.dispose();
      }
    }
    return await _encode(
      recorder.endRecording(),
      Size(_width, cells.last.bottom),
    );
  } finally {
    if (recorder.isRecording) recorder.endRecording().dispose();
  }
}

Future<Uint8List> renderEditorImageCrop(Uint8List bytes, Rect crop) async {
  final image = await _decode(bytes, 4096);
  try {
    final source = editorImageCropRect(_size(image), crop);
    final size = Size(
      math.max(1, source.width.roundToDouble()),
      math.max(1, source.height.roundToDouble()),
    );
    final recorder = PictureRecorder();
    Canvas(recorder).drawImageRect(
      image,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    return await _encode(recorder.endRecording(), size);
  } finally {
    image.dispose();
  }
}

Size _size(Image image) =>
    Size(image.width.toDouble(), image.height.toDouble());

Future<Image> _decode(Uint8List bytes, int maxSide) async {
  // The engine applies EXIF orientation and decodes on its image worker.
  final codec = await instantiateImageCodecWithSize(
    await ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) {
      if (math.max(width, height) <= maxSide) return const TargetImageSize();
      if (width > height * maxSide) {
        return TargetImageSize(width: maxSide, height: 1);
      }
      if (height > width * maxSide) {
        return TargetImageSize(width: 1, height: maxSide);
      }
      return width >= height
          ? TargetImageSize(width: maxSide)
          : TargetImageSize(height: maxSide);
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Uint8List> _encode(Picture picture, Size size) async {
  try {
    final image = await picture.toImage(
      size.width.toInt(),
      size.height.toInt(),
    );
    try {
      final bytes = (await image.toByteData(format: ImageByteFormat.png))!;
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
