import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_block.dart';
import 'package:chh_app/editor/editor_image_layout.dart';
import 'package:flutter/material.dart'
    show
        Center,
        ColoredBox,
        Colors,
        MaterialApp,
        MemoryImage,
        RepaintBoundary,
        Scaffold,
        SizedBox,
        ValueKey,
        precacheImage;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const colors = [
    Color(0xFFCC0000),
    Color(0xFF00CC00),
    Color(0xFF0000CC),
    Color(0xFF222222),
    Color(0xFF00CCCC),
    Color(0xFFCC00CC),
    Color(0xFFCCCC00),
    Color(0xFF666666),
    Color(0xFFAA6600),
  ];
  late List<EditorCollageSource> images;
  setUpAll(() async {
    images = [
      for (final color in colors)
        (
          bytes: await _png(
            32,
            24,
            (canvas) => canvas.drawColor(color, BlendMode.src),
          ),
          crop: null,
        ),
    ];
  });

  test('layout choices follow round 14', () {
    const sequential = ImageLayout.sequential;
    expect(imageLayoutsFor(1), [sequential]);
    expect(imageLayoutsFor(2), [
      sequential,
      ImageLayout.sideBySide,
      ImageLayout.stacked,
      ImageLayout.originalRatio,
    ]);
    expect(imageLayoutsFor(3), [
      sequential,
      ImageLayout.triptych,
      ImageLayout.oneLargeTwoSmall,
      ImageLayout.originalRatio,
    ]);
    expect(imageLayoutsFor(4), [
      sequential,
      ImageLayout.gridFour,
      ImageLayout.oneLargeThreeSmall,
      ImageLayout.originalRatio,
    ]);
    expect(imageLayoutsFor(5), [
      sequential,
      ImageLayout.grid,
      ImageLayout.oneLargeFourSmall,
      ImageLayout.originalRatio,
    ]);
    for (var count = 6; count <= 10; count++) {
      expect(imageLayoutsFor(count), [
        sequential,
        ImageLayout.grid,
        ImageLayout.originalRatio,
      ]);
    }
    expect(imageCollageGeometry(sequential, 2), isNull);
    expect(imageCollageGeometry(ImageLayout.triptych, 4), isNull);
  });

  const ratios = [
    ('mixed', [1.6, .65, 1.5, .75, 1.8], [2, 2, 1]),
    ('landscape', [1.4, 1.4, 1.4, 1.4, 1.4, 1.4], [2, 2, 2]),
    ('portrait', [.6, .6, .6, .6, .6, .6, .6, .6], [4, 4]),
    ('panorama', [8.0, 1.2, 1.2], [1, 2]),
  ];
  for (final (name, ratios, rows) in ratios) {
    test('original ratio justifies $name rows without cropping', () {
      final geometry = imageCollageGeometry(
        ImageLayout.originalRatio,
        ratios.length,
        croppedSize: (i) => Size(ratios[i], 1),
      )!;
      _expectFullRows(geometry, rows);
      for (final (i, cell) in geometry.cells.indexed) {
        expect(cell.size.aspectRatio, closeTo(ratios[i], 1e-10));
      }
    });
  }

  const gridRows = {
    4: [2, 2],
    5: [2, 3],
    6: [3, 3],
    7: [2, 2, 3],
    8: [2, 3, 3],
    9: [3, 3, 3],
    10: [2, 2, 3, 3],
  };
  for (final entry in gridRows.entries) {
    test('grid of ${entry.key} photos fills all rows', () {
      final geometry = imageCollageGeometry(ImageLayout.grid, entry.key)!;
      _expectFullRows(geometry, entry.value);
      for (final cell in geometry.cells) {
        expect(cell.height, closeTo((1600 - 36) / 3, 1e-10));
      }
    });
  }
  for (final (layout, count) in [
    (ImageLayout.oneLargeThreeSmall, 4),
    (ImageLayout.oneLargeFourSmall, 5),
  ]) {
    test('${layout.name} fills its rows with a wide photo and squares', () {
      final geometry = imageCollageGeometry(layout, count)!;
      _expectFullRows(geometry, [1, count - 1]);
      expect(geometry.cells.first.size, const Size(1600, 960));
      for (final cell in geometry.cells.skip(1)) {
        expect(cell.width, closeTo(cell.height, 1e-10));
      }
    });
  }

  const layouts = <(ImageLayout, int, int, List<(int, int)>, List<(int, int)>)>[
    (
      ImageLayout.sideBySide,
      2,
      791,
      [(790, 790), (809, 0)],
      [(791, 400), (808, 400)],
    ),
    (
      ImageLayout.stacked,
      2,
      1818,
      [(1599, 899), (0, 918)],
      [(200, 900), (200, 917)],
    ),
    (
      ImageLayout.triptych,
      3,
      695,
      [(520, 0), (539, 694), (1079, 694)],
      [(521, 350), (538, 350), (1061, 350), (1078, 350)],
    ),
    (
      ImageLayout.oneLargeTwoSmall,
      3,
      1024,
      [(950, 1023), (969, 502), (969, 521)],
      [(951, 512), (968, 512), (1100, 503), (1100, 520)],
    ),
    (
      ImageLayout.gridFour,
      4,
      1600,
      [(790, 790), (809, 790), (790, 809), (809, 809)],
      [(791, 300), (808, 300), (300, 791), (300, 808)],
    ),
    (
      ImageLayout.grid,
      5,
      1061,
      [(790, 520), (809, 520), (520, 539), (539, 539), (1599, 900)],
      [(791, 200), (808, 200), (200, 521), (200, 538)],
    ),
    (
      ImageLayout.grid,
      9,
      1600,
      [
        (100, 100),
        (600, 100),
        (1300, 100),
        (100, 600),
        (600, 600),
        (1300, 600),
        (100, 1300),
        (600, 1300),
        (1300, 1300),
      ],
      [(1061, 1400), (1078, 1400), (1400, 1061), (1400, 1078)],
    ),
    (
      ImageLayout.oneLargeThreeSmall,
      4,
      1499,
      [(1599, 959), (520, 978), (539, 978), (1599, 1498)],
      [(200, 960), (200, 977), (521, 1200), (538, 1200)],
    ),
    (
      ImageLayout.oneLargeFourSmall,
      5,
      1365,
      [(1599, 959), (386, 978), (405, 978), (850, 1000), (1599, 1364)],
      [(200, 960), (200, 977), (387, 1200), (404, 1200)],
    ),
    (
      ImageLayout.originalRatio,
      2,
      593,
      [(790, 592), (1599, 592)],
      [(791, 200), (808, 200)],
    ),
  ];

  for (final (layout, count, height, hits, seams) in layouts) {
    test('${layout.name} places $count images with white 18px seams', () async {
      final bytes = await renderEditorCollage(
        layout,
        images.take(count).toList(),
      );
      final raster = await _decodePixels(bytes);
      expect(raster.size, Size(1600, height.toDouble()));
      for (var i = 0; i < hits.length; i++) {
        final (x, y) = hits[i];
        expect(raster.at(x, y), colors[i], reason: 'image ${i + 1} at $x,$y');
      }
      for (final (x, y) in seams) {
        expect(raster.at(x, y), Colors.white, reason: 'white gap at $x,$y');
      }
    });
  }

  test('a subpixel panorama row keeps both images and its 18px seam', () async {
    final wide = await _png(
      4096,
      1,
      (canvas) => canvas.drawColor(colors[0], BlendMode.src),
    );
    final narrow = await _png(
      8,
      24,
      (canvas) => canvas.drawColor(colors[1], BlendMode.src),
    );
    final raster = await _decodePixels(
      await renderEditorCollage(ImageLayout.originalRatio, [
        (bytes: wide, crop: null),
        (bytes: narrow, crop: null),
      ]),
    );
    expect(raster.size, const Size(1600, 1));
    expect(raster.at(1580, 0), colors[0]);
    for (var x = 1581; x < 1599; x++) {
      expect(raster.at(x, 0), Colors.white);
    }
    expect(raster.at(1599, 0), colors[1]);
  });

  testWidgets(
    'collage preview gaps show the light and dark editor background',
    (tester) async {
      const boundaryKey = ValueKey('collage-preview');
      final sources = [
        for (final source in images.take(2)) MemoryImage(source.bytes),
      ];
      for (final brightness in Brightness.values) {
        final theme = buildAppTheme(brightness);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: ColoredBox(
                    color: theme.scaffoldBackgroundColor,
                    child: SizedBox(
                      width: 400,
                      child: EditorImageView(
                        compact: true,
                        block: const ImageBlock(
                          photos: [EditorPhoto(0), EditorPhoto(1)],
                          layout: ImageLayout.sideBySide,
                        ),
                        source: (photo) => sources[photo.id],
                        items: const {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final context = tester.element(find.byKey(boundaryKey));
        await tester.runAsync(
          () => Future.wait([
            for (final source in sources) precacheImage(source, context),
          ]),
        );
        await tester.pump();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundaryKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 3);
          try {
            final pixels = (await image.toByteData())!;
            Color at(int x) => _pixelAt(pixels, image.width, x, 180);
            expect(at(592), colors[0]);
            for (var x = 594; x <= 605; x++) {
              expect(at(x), theme.scaffoldBackgroundColor);
            }
            expect(at(608), colors[1]);
          } finally {
            image.dispose();
          }
        });
      }
    },
  );

  test(
    'single crop and collage respect the same normalized source rect',
    () async {
      final source = await _png(60, 30, (canvas) {
        canvas.drawColor(colors[0], BlendMode.src);
        canvas.drawRect(
          const Rect.fromLTWH(30, 0, 30, 30),
          Paint()..color = colors[1],
        );
      });
      const right = Rect.fromLTRB(.5, 0, 1, 1);
      final single = await _decodePixels(
        await renderEditorImageCrop(source, right),
      );
      expect(single.size, const Size(30, 30));
      expect(single.at(0, 15), colors[1]);
      expect(single.at(29, 15), colors[1]);
      final collage = await _decodePixels(
        await renderEditorCollage(ImageLayout.sideBySide, [
          (bytes: source, crop: right),
          images[2],
        ]),
      );
      expect(collage.at(100, 400), colors[1]);
      expect(collage.at(790, 790), colors[1]);
      expect(collage.at(900, 400), colors[2]);
      final original = await _decodePixels(
        await renderEditorCollage(ImageLayout.originalRatio, [
          (bytes: source, crop: right),
          images[2],
        ]),
      );
      expect(original.size, const Size(1600, 678));
      expect(original.at(24, 2), colors[1]);
      expect(original.at(677, 675), colors[1]);
      expect(original.at(678, 400), Colors.white);
      expect(original.at(695, 400), Colors.white);
      expect(original.at(696, 2), colors[2]);
    },
  );

  test('crops use the EXIF-upright orientation', () async {
    // Left red, right green. Orientation 6 moves the red half to the top.
    final tagged = base64Decode(
      '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2w'
      'BDAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB'
      'AQEBAQEBAQH/2wBDAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQ'
      'EBAQEBAQEBAQEBAQEBAQEBAQH/wAARCAAQACADAREAAhEBAxEB/8QAFgABAQEAAAAAAAAAAAAAAAAA'
      'AAkK/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/EABcBAQEBAQAAAAAAAAAAAAAAAAAJCwr/xAAUEQEAAA'
      'AAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDPOne7MAF2E72ROAhOog12AF2E72ROA//Z',
    );
    expect(
      await editorEncodedImageSize(await ImmutableBuffer.fromUint8List(tagged)),
      const Size(16, 32),
    );
    final bytes = await renderEditorImageCrop(
      tagged,
      const Rect.fromLTRB(0, 0, 1, .5),
    );
    final image = await _decodePixels(bytes);
    expect(image.size, const Size(16, 16));
    expect(image.at(8, 8).r, greaterThan(.75));
    expect(image.at(8, 8).g, lessThan(.05));
    expect(latin1.decode(bytes), isNot(contains('eXIf')));
  });
}

void _expectFullRows(ImageCollageGeometry geometry, List<int> counts) {
  var index = 0;
  var top = 0.0;
  for (final count in counts) {
    var left = 0.0;
    final height = geometry.cells[index].height;
    for (var i = 0; i < count; i++) {
      final cell = geometry.cells[index++];
      expect(cell.left, closeTo(left, 1e-8));
      expect(cell.top, closeTo(top, 1e-8));
      expect(cell.height, closeTo(height, 1e-8));
      left = cell.right + 18;
    }
    expect(left, closeTo(1618, 1e-8));
    top += height + 18;
  }
  expect(geometry.cells.length, index);
  expect(geometry.size.height, closeTo(top - 18, 1e-8));
}

Future<Uint8List> _png(
  int width,
  int height,
  void Function(Canvas) paint,
) async {
  final recorder = PictureRecorder();
  paint(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    return (await image.toByteData(
      format: ImageByteFormat.png,
    ))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<({Size size, Color Function(int, int) at})> _decodePixels(
  Uint8List bytes,
) async {
  final codec = await instantiateImageCodec(bytes);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  final width = image.width;
  final height = image.height;
  try {
    final data = (await image.toByteData())!;
    return (
      size: Size(width.toDouble(), height.toDouble()),
      at: (x, y) => _pixelAt(data, width, x, y),
    );
  } finally {
    image.dispose();
  }
}

Color _pixelAt(ByteData data, int width, int x, int y) {
  final rgba = data.getUint32((y * width + x) * 4);
  return Color((rgba >>> 8) | ((rgba & 0xFF) << 24));
}
