import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _design = 'design-prototypes/texture-2026-12-16';
const _out = 'build/qa/texture-1216/shots';

Future<void> loadTextureFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    final weights = [
      for (final weight in [400, 500, 600, 700])
        ByteData.sublistView(
          await File('$_design/fonts/OPPOSansSC-$weight.ttf').readAsBytes(),
        ),
    ];
    for (final family in ['TextureOPPO', 'Roboto', 'Ahem']) {
      final loader = FontLoader(family);
      for (final data in weights) {
        loader.addFont(Future.value(data));
      }
      await loader.load();
    }
    for (final asset in const {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'packages/cupertino_icons/CupertinoIcons':
          'packages/cupertino_icons/assets/CupertinoIcons.ttf',
      'packages/solar_icons/SolarIcons':
          'packages/solar_icons/fonts/SolarIcons.ttf',
    }.entries) {
      await (FontLoader(
        asset.key,
      )..addFont(rootBundle.load(asset.value))).load();
    }

    await Directory(_out).create(recursive: true);
  });
}

Future<void> saveTexture(WidgetTester tester, Key key, String name) async {
  final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));

  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1.5);
    try {
      expect(
        Size(image.width.toDouble(), image.height.toDouble()),
        const Size(540, 1188),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_out/$name.png').writeAsBytes(Uint8List.sublistView(bytes!));
    } finally {
      image.dispose();
    }
  });
}
