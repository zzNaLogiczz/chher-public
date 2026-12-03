import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/attachments/camera_gif_encoder.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_camera_page.dart';
import 'package:chh_app/editor/editor_camera_source.dart';
import 'package:chh_app/editor/editor_document.dart'
    show ImageBlock, ImageLayout;
import 'package:chh_app/models/models.dart' show PostForm, UploadContext;
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

const _capture = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE5');
const _boundary = ValueKey('phase5-capture');
const _viewfinder = ValueKey('phase5-fake-preview');
const _font = 'ChhersPhase5Capture';
const _cameraTestBudget = 2 * 1024 * 1024;
const _beeSample =
    'build/qa/rich-editor/spike/gif/output/bumblebee-320x180-8-giflib-delta-6.gif';
const _beeVideo =
    'build/qa/rich-editor/spike/gif-video-download/bumblebee.webm';

/// 样例图只留本地（design-prototypes 不入库），缺了就跳过依赖它的测试
final _samplePhotoReady = File(
  'design-prototypes/thread-redesign-2026-11-15/img/p1.jpg',
).existsSync();
final _pixelGif = base64Decode(
  'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
);
final _shutter = find.byKey(const ValueKey('editor-camera-shutter'));

class _FakeCamera implements EditorCameraSource {
  _FakeCamera({this.denied = false, this.previewImage, this.photoBytes}) {
    addTearDown(() => directory.deleteSync(recursive: true));
  }

  final directory = Directory.systemTemp.createTempSync('chh-fake-camera-');
  final ui.Image? previewImage;
  final Uint8List? photoBytes;
  bool denied;
  int openCount = 0;
  int starts = 0;
  int stops = 0;
  int settingsCount = 0;
  final photos = <File>[];
  late void Function(GifFrame) _onFrame;

  @override
  Future<void> open() async {
    openCount++;
    if (denied) throw const EditorCameraPermissionDenied();
  }

  @override
  Widget preview() => ColoredBox(
    key: _viewfinder,
    color: const Color(0xFF323E35),
    child: RawImage(image: previewImage, fit: BoxFit.cover),
  );

  @override
  Future<String> takePhoto() async {
    final file = File('${directory.path}/${photos.length}.jpg');
    final bytes =
        photoBytes ??
        File(
          'design-prototypes/thread-redesign-2026-11-15/img/p1.jpg',
        ).readAsBytesSync();
    file.writeAsBytesSync(bytes);
    photos.add(file);
    return file.path;
  }

  @override
  Future<void> startFrames(void Function(GifFrame) onFrame) async {
    starts++;
    _onFrame = onFrame;
  }

  void deliver(int count) {
    final frame = GifFrame(
      width: 1,
      height: 1,
      format: GifFrameFormat.bgra8888,
      planes: [
        GifPlane(
          bytes: Uint8List.fromList([0, 0, 0, 255]),
          rowStride: 4,
          pixelStride: 4,
        ),
      ],
    );
    for (var i = 0; i < count; i++) {
      _onFrame(frame);
    }
  }

  @override
  Future<void> stopFrames() async => stops++;
  @override
  int get rotationQuarterTurns => 1;
  @override
  bool get mirror => true;
  @override
  bool get canFlip => true;
  @override
  Future<void> flip() async {}
  @override
  Future<void> close() async {}

  @override
  Future<void> openSettings() async => settingsCount++;
}

class _FakeEncoder {
  _FakeEncoder({this.truncated = false, Uint8List? bytes})
    : bytes = bytes ?? _pixelGif;

  final Uint8List bytes;
  bool truncated;
  int? lastLimit;
  int? lastFrameCount;

  Future<CameraGif> call(
    List<GifFrame> frames, {
    required int? targetBytes,
    required int rotationQuarterTurns,
    bool mirror = false,
  }) async {
    lastFrameCount = frames.length;
    lastLimit = targetBytes;
    expect(rotationQuarterTurns, 1);
    expect(mirror, isTrue);
    return CameraGif(
      bytes: bytes,
      duration: truncated
          ? const Duration(milliseconds: 2380)
          : Duration(milliseconds: frames.length * 100),
      truncated: truncated,
    );
  }
}

class _FakeImagePlatform implements ImagePlatform {
  @override
  Future<SourceImage> open(String uri) async {
    final gif = uri.endsWith('.gif');
    return SourceImage(
      handle: gif ? 1 : 0,
      width: 320,
      height: 240,
      format: gif ? SourceFormat.gif : SourceFormat.jpeg,
      size: 800,
    );
  }

  @override
  Future<EncodedImage> original(int handle) async =>
      const EncodedImage('/fake/camera.gif', 800);

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) async => const EncodedImage('/fake/camera.jpg', 800);

  @override
  Future<void> close(int handle) async {}

  @override
  Future<void> discard(String path) async {}

  @override
  Future<List<String>> pick(int max) => throw StateError('Camera test');
}

void _viewport(WidgetTester tester, {bool png = false}) {
  tester.view.devicePixelRatio = png ? 3 : 1;
  tester.view.physicalSize = png
      ? const Size(1170, 2532)
      : const Size(390, 844);
  if (png) {
    tester.view.viewPadding = const FakeViewPadding(top: 132, bottom: 72);
    tester.view.padding = tester.view.viewPadding;
  }
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
}

Future<void> _openCamera(
  WidgetTester tester,
  _FakeCamera camera,
  _FakeEncoder encoder, {
  bool reduced = false,
  Brightness brightness = Brightness.light,
  bool capture = false,
}) async {
  _viewport(tester, png: capture);
  final theme = buildAppTheme(brightness);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: capture
            ? theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: _font),
              )
            : theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: EditorCameraPage(
          source: camera,
          encodeGif: encoder.call,
          limit: 9,
          targetBytes: _cameraTestBudget,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<TestGesture> _startClip(
  WidgetTester tester,
  _FakeCamera camera, {
  int frames = 6,
}) async {
  final pointer = await tester.startGesture(tester.getCenter(_shutter));
  await tester.pump(const Duration(milliseconds: 279));
  final starts = camera.starts;
  await tester.pump(const Duration(milliseconds: 1));
  expect(camera.starts, starts + 1);
  camera.deliver(frames);
  return pointer;
}

Future<void> _paintAfterIo(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    if (done()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(done(), isTrue, reason: 'Waiting for the camera cache file');
}

Future<void> _takePhoto(WidgetTester tester) async {
  await tester.tap(_shutter);
  await tester.pumpAndSettle();
}

Future<void> _recordClip(
  WidgetTester tester,
  _FakeCamera camera, {
  required String label,
}) async {
  final gesture = await _startClip(tester, camera);
  await tester.pump(const Duration(milliseconds: 640));
  await gesture.up();
  await _paintAfterIo(tester, () => find.text(label).evaluate().isNotEmpty);
}

Future<void> _save(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      expect((image.width, image.height), (1170, 2532));
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final folder = await Directory(
        'build/qa/rich-editor/phase5',
      ).create(recursive: true);
      await File(
        '${folder.path}/$name.png',
      ).writeAsBytes(Uint8List.sublistView(png));
    } finally {
      image.dispose();
    }
  });
}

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
  ]);
}

void main() {
  testWidgets('tap shoots repeatedly and one tray item can be removed', (
    tester,
  ) async {
    final camera = _FakeCamera();
    await _openCamera(tester, camera, _FakeEncoder());
    expect(find.byKey(_viewfinder), findsOneWidget);
    expect(find.text('插入'), findsNothing);
    await _takePhoto(tester);
    await _takePhoto(tester);
    final deleted = camera.photos.last;
    expect(camera.photos, hasLength(2));
    expect(camera.starts, 0);

    await tester.tap(find.byKey(const ValueKey('editor-camera-remove-1')));
    final second = find.byKey(const ValueKey('editor-camera-remove-1'));
    await _paintAfterIo(tester, () => !deleted.existsSync());
    expect(second, findsNothing);
    expect(camera.photos.first.existsSync(), isTrue);
    expect(find.text('插入'), findsOneWidget);
  }, skip: !_samplePhotoReady);

  testWidgets('hold starts animation and release creates a truncated GIF', (
    tester,
  ) async {
    final camera = _FakeCamera();
    final encoder = _FakeEncoder(truncated: true);
    await _openCamera(tester, camera, encoder);
    final gesture = await _startClip(tester, camera);
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel('结束录制'), findsOneWidget);
    expect(find.text('松手结束'), findsOneWidget);
    await gesture.up();
    await _paintAfterIo(
      tester,
      () => find.text('已保留前 2.4 秒').evaluate().isNotEmpty,
    );
    expect(camera.stops, 1);
    expect(camera.photos, isEmpty);
    expect(encoder.lastFrameCount, 6);
    expect(encoder.lastLimit, _cameraTestBudget);
    expect(find.text('插入'), findsOneWidget);
  });

  testWidgets('five seconds ends recording once while still held', (
    tester,
  ) async {
    final camera = _FakeCamera();
    final encoder = _FakeEncoder();
    await _openCamera(tester, camera, encoder);

    final gesture = await _startClip(tester, camera, frames: 52);
    await tester.pump(const Duration(milliseconds: 4999));
    expect(camera.stops, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(camera.stops, 1);
    await _paintAfterIo(tester, () => find.text('GIF').evaluate().isNotEmpty);
    expect(encoder.lastFrameCount, 50);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(camera.stops, 1);
    expect(camera.photos, isEmpty);
  });

  testWidgets('permission is requested at open and Settings can grant it', (
    tester,
  ) async {
    final camera = _FakeCamera(denied: true);
    await _openCamera(tester, camera, _FakeEncoder());
    expect(camera.openCount, 1);
    expect(find.text('相机权限未开启'), findsOneWidget);
    expect(_shutter, findsNothing);
    await tester.tap(find.text('去设置'));
    await tester.pump();
    expect(camera.settingsCount, 1);
    camera.denied = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(camera.openCount, 2);
    expect(find.byKey(_viewfinder), findsOneWidget);
  });

  testWidgets('reduced motion keeps recording feedback and skips scaling', (
    tester,
  ) async {
    final camera = _FakeCamera();
    await _openCamera(tester, camera, _FakeEncoder(), reduced: true);
    final pointer = await _startClip(tester, camera);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('2.0 秒'), findsOneWidget);
    for (final name in ['ring', 'button']) {
      final scale = tester.widget<AnimatedScale>(
        find.byKey(ValueKey('editor-camera-$name-scale')),
      );
      expect(scale.scale, 1);
      expect(scale.duration, Duration.zero);
    }
    await pointer.cancel();
    await tester.pumpAndSettle();
    expect(camera.stops, 1);
    expect(find.text('插入'), findsNothing);
  });

  testWidgets('toolbar inserts photos in groups and GIFs individually', (
    tester,
  ) async {
    installVoiceFixture();
    _viewport(tester);
    final camera = _FakeCamera();
    final encoder = _FakeEncoder();
    final uploaded = <PreparedImage>[];
    var contextLoads = 0;
    const uploadContext = UploadContext(
      uid: '1',
      hash: 'fake',
      maxBytes: 4 * 1024 * 1024,
      extensions: {'jpg', 'gif'},
    );
    final attachments = AttachmentController(
      currentUid: () => uploadContext.uid,
      loadContext: () async {
        contextLoads++;
        return uploadContext;
      },
      pipeline: ImagePipeline(_FakeImagePlatform()),
      upload: (_, image) async {
        uploaded.add(image);
        return UploadSucceeded('${100 + uploaded.length}');
      },
    );
    addTearDown(() {
      for (final item in attachments.items.where(
        (item) => item.uri.endsWith('.gif'),
      )) {
        File.fromUri(Uri.parse(item.uri)).deleteSync();
      }
      attachments.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: NewThreadPage(
          fid: 519520,
          currentUid: () => uploadContext.uid,
          forumName: '离线版块',
          loadForm: () async => const PostForm(
            action: 'fake',
            formhash: 'fake',
            upload: uploadContext,
          ),
          createAttachments: () => attachments,
          createCamera: () => camera,
          encodeCameraGif: encoder.call,
          onSubmit: (_, _, _) => throw StateError('Must never publish'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(camera.openCount, 0);
    final editor = tester.widget<BlockEditor>(find.byType(BlockEditor));
    final body = find.byType(TextField).last;
    await tester.enterText(body, '这里是第一段');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('attachment-add')));
    await tester.pumpAndSettle();
    expect(camera.openCount, 0);
    await tester.tap(find.byKey(const ValueKey('attachment-camera')));
    await tester.pumpAndSettle();
    expect(camera.openCount, 1);

    await _takePhoto(tester);
    await _takePhoto(tester);
    await _recordClip(tester, camera, label: 'GIF');
    await _takePhoto(tester);
    expect(uploaded, isEmpty);
    await tester.tap(find.text('插入'));
    await tester.pumpAndSettle();
    expect(encoder.lastLimit, uploadContext.maxBytes);
    expect(contextLoads, 0, reason: '相机复用发帖页已加载的上传凭据');
    final blocks = editor.controller.document.blocks;
    final images = blocks.whereType<ImageBlock>().toList();
    expect(blocks.indexOf(images.first), 1);
    expect(images.map((block) => block.photos.length), [2, 1, 1]);
    expect(images.first.layout, ImageLayout.sequential);
    expect(images.expand((block) => block.photos.map((photo) => photo.id)), [
      for (final item in attachments.items) item.id,
    ]);
    expect(uploaded.map((image) => image.contentType), [
      'image/jpeg',
      'image/jpeg',
      'image/gif',
      'image/jpeg',
    ]);
  }, skip: !_samplePhotoReady);

  for (final brightness in Brightness.values) {
    testWidgets('3x camera screenshots in ${brightness.name} theme', (
      tester,
    ) async {
      final gif = File(_beeSample).readAsBytesSync();
      final firstFrame = await tester.runAsync(() async {
        await _loadFonts();
        final still = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-ss',
          '2.0',
          '-i',
          _beeVideo,
          '-frames:v',
          '1',
          '-f',
          'image2pipe',
          '-vcodec',
          'png',
          'pipe:1',
        ], stdoutEncoding: null);
        expect(still.exitCode, 0, reason: '${still.stderr}');
        final codec = await ui.instantiateImageCodec(
          Uint8List.fromList(still.stdout as List<int>),
        );
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      });
      addTearDown(firstFrame!.dispose);
      final photo = await tester.runAsync(
        () => firstFrame.toByteData(format: ui.ImageByteFormat.png),
      );
      final camera = _FakeCamera(
        previewImage: firstFrame,
        photoBytes: Uint8List.sublistView(photo!),
      );
      final encoder = _FakeEncoder(bytes: gif);
      Future<void> save(String state) =>
          _save(tester, '$state-${brightness.name}');
      await _openCamera(
        tester,
        camera,
        encoder,
        brightness: brightness,
        capture: true,
      );
      await save('viewfinder');

      final hold = await _startClip(tester, camera);
      await tester.pump(const Duration(milliseconds: 2200));
      await save('recording');
      await hold.cancel();
      await tester.pumpAndSettle();

      await _takePhoto(tester);
      await _recordClip(tester, camera, label: 'GIF');
      await _paintAfterIo(tester, () {
        return find
                .byType(RawImage)
                .evaluate()
                .where((element) => (element.widget as RawImage).image != null)
                .length >=
            3;
      });
      await tester.pumpAndSettle();
      await save('tray');
      encoder.truncated = true;
      await tester.tap(find.byKey(const ValueKey('editor-camera-remove-1')));
      await tester.pumpAndSettle();
      await _recordClip(tester, camera, label: '已保留前 2.4 秒');
      await _paintAfterIo(tester, () {
        return find
                .byType(RawImage)
                .evaluate()
                .where((element) => (element.widget as RawImage).image != null)
                .length >=
            3;
      });
      await tester.pumpAndSettle();
      await save('truncated');

      await tester.pumpWidget(const SizedBox());
      camera.denied = true;
      await _openCamera(
        tester,
        camera,
        encoder,
        brightness: brightness,
        capture: true,
      );
      await save('permission-denied');
    }, skip: !_capture);
  }
}
