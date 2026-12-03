import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_document.dart' show ImageLayout;
import 'package:chh_app/editor/editor_image_block.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

const _enabled = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE4');
const _boundary = ValueKey('phase4-capture');
const _font = 'ChhersPhase4Capture';

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _loadFonts() async {
  final font = File(
    Platform.environment['CHH_CAPTURE_CJK_FONT'] ??
        '/System/Library/Fonts/Hiragino Sans GB.ttc',
  );
  await Future.wait([
    (FontLoader(
      _font,
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load(),
    (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
    (FontLoader('packages/solar_icons/SolarIcons')..addFont(
          rootBundle.load('packages/solar_icons/fonts/SolarIcons.ttf'),
        ))
        .load(),
  ]);
}

typedef _Fixture = ({File file, int width, int height});

Future<List<_Fixture>> _fixtures(Directory directory) async {
  const source = 'design-prototypes/thread-redesign-2026-11-15/img';
  return [
    for (final id in ['p1', 'p3'])
      await _fixture(
        File('$source/$id.jpg'),
        File('${directory.path}/$id.png'),
      ),
  ];
}

Future<_Fixture> _fixture(File source, File file) async {
  final codec = await ui.instantiateImageCodec(await source.readAsBytes());
  try {
    final frame = (await codec.getNextFrame()).image;
    try {
      final png = (await frame.toByteData(format: ui.ImageByteFormat.png))!;
      await file.writeAsBytes(Uint8List.sublistView(png));
      return (file: file, width: frame.width, height: frame.height);
    } finally {
      frame.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Future<void> _save(WidgetTester tester, String scene, Brightness theme) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      expect((image.width, image.height), (1170, 2532));
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final folder = await Directory(
        'build/qa/rich-editor/phase4',
      ).create(recursive: true);
      await File(
        '${folder.path}/$scene-${theme.name}.png',
      ).writeAsBytes(Uint8List.sublistView(png));
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_enabled) await _loadFonts();
  });
  for (final brightness in Brightness.values) {
    testWidgets('captures the four image states in ${brightness.name}', (
      tester,
    ) async {
      installVoiceFixture();
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('chhers-phase4-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final photos = (await tester.runAsync(() => _fixtures(dir)))!;
      final messenger = tester.binding.defaultBinaryMessenger;
      const touch = MethodChannel('chh/editor_touch');
      const images = MethodChannel('chh/image');
      messenger.setMockMethodCallHandler(touch, (_) async => null);
      messenger.setMockMethodCallHandler(images, (call) async {
        switch (call.method) {
          case 'pick':
            return photos.map((photo) => photo.file.uri.toString()).toList();
          case 'open':
            final index = photos.indexWhere(
              (photo) => photo.file.uri.toString() == call.arguments['uri'],
            );
            final photo = photos[index];
            return {
              'handle': index,
              'width': photo.width,
              'height': photo.height,
              'size': photo.file.lengthSync(),
              'format': 'png',
            };
          case 'encode':
            final file = photos[call.arguments['handle'] as int].file;
            return {'path': file.path, 'size': file.lengthSync()};
          case 'close':
          case 'discard':
            return null;
          default:
            throw StateError('Unexpected image call: ${call.method}');
        }
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(touch, null);
        messenger.setMockMethodCallHandler(images, null);
      });
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1170, 2532);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var aid = 4000;
      final attachments = AttachmentController(
        currentUid: () => '1',
        loadContext: () async => const UploadContext(
          uid: '1',
          hash: 'fixture',
          maxBytes: 1024 * 1024,
        ),
        upload: (_, _) async => UploadSucceeded('${aid++}'),
      );
      final app = buildAppTheme(brightness);
      await tester.pumpWidget(
        RepaintBoundary(
          key: _boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: app.copyWith(
              textTheme: app.textTheme.apply(fontFamily: _font),
            ),
            home: NewThreadPage(
              currentUid: () => '42',
              fid: 910042 + brightness.index,
              forumName: '电脑硬件',
              loadForm: () async =>
                  const PostForm(action: 'unused', formhash: 'fixture'),
              createAttachments: () => attachments,
              onSubmit: (_, _, _) =>
                  throw StateError('Capture must never submit'),
              formattingTutorial: FormattingTutorial(
                directory: () async => null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(NewThreadPage));
      await tester.runAsync(
        () => Future.wait([
          for (final photo in photos)
            precacheImage(
              ResizeImage(
                FileImage(photo.file),
                width: 1440,
                height: 1440,
                policy: ResizeImagePolicy.fit,
              ),
              context,
            ),
        ]),
      );
      await tester.enterText(find.byType(TextField).first, '两代 M230 桌面实拍');
      final fields = find.descendant(
        of: find.byType(BlockEditor),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields, '同一张桌面上，对比两台音箱的外观。\n米白色放在显示器旁，原木色放书架上。');
      await tester.pumpAndSettle();
      await tester.tap(fields.first);
      await tester.pump();
      await tester.tap(_key('attachment-add'));
      await tester.pumpAndSettle();
      await tester.tap(_key('attachment-gallery'));
      await tester.pumpAndSettle();
      expect(attachments.aids, ['4000', '4001']);

      Future<void> finishMotion() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      final firstPhoto = _key('editor-image-photo-0');
      await tester.tap(find.text('Aa'));
      await finishMotion();
      await tester.tap(firstPhoto);
      await finishMotion();
      await tester.tap(_key('image-tool-caption'));
      await finishMotion();
      await tester.enterText(_key('image-caption-field'), '原木色和米白色的桌面对比');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await finishMotion();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      expect(find.text('原木色和米白色的桌面对比'), findsOneWidget);
      await _save(tester, 'image-block', brightness);

      final drag = await tester.startGesture(tester.getCenter(firstPhoto));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final overview = _key('image-drag-overview');
      final imagesInOverview = find.descendant(
        of: overview,
        matching: find.byType(EditorImageView),
      );
      expect(imagesInOverview, findsNWidgets(2));
      await drag.moveTo(tester.getCenter(imagesInOverview.at(1)));
      await tester.pumpAndSettle();
      await _save(tester, 'drag-overview', brightness);
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byType(EditorImageView), findsOneWidget);
      expect(
        tester
            .widget<EditorImageView>(find.byType(EditorImageView))
            .block
            .photos,
        hasLength(2),
      );

      await tester.tap(find.text('Aa'));
      await finishMotion();
      final group = tester.widget<EditorImageView>(
        find.byType(EditorImageView),
      );
      await tester.tap(
        _key('editor-image-photo-${group.block.photos.first.id}'),
      );
      await finishMotion();
      for (final action in ['caption', 'crop', 'layout', 'replace', 'delete']) {
        expect(_key('image-tool-$action'), findsOneWidget);
      }
      final layout = await tester.startGesture(
        tester.getCenter(_key('image-tool-layout')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      await layout.up();
      await finishMotion();
      final imageWithDrawer = tester.widget<EditorImageView>(
        find.byType(EditorImageView),
      );
      expect(imageWithDrawer.block.layout, ImageLayout.sequential);
      await _save(tester, 'layout-drawer', brightness);
      await tester.tap(_key('image-layout-sideBySide'));
      await finishMotion();
      expect(
        tester
            .widget<EditorImageView>(find.byType(EditorImageView))
            .block
            .layout,
        ImageLayout.sideBySide,
      );
      await tester.tap(_key('image-tool-layout'));
      await finishMotion();
      await _save(tester, 'image-tools', brightness);
      await tester.pumpWidget(const SizedBox.shrink());
      attachments.dispose();
    }, skip: !_enabled);
  }
}
