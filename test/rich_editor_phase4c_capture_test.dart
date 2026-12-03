import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_layout.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/editor/thread_draft_store.dart';
import 'package:chh_app/models/models.dart' show PostForm, UploadContext;
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

const _enabled = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE4C');
const _boundary = ValueKey('phase4c-capture');
const _font = 'ChhersPhase4cCapture';
const _viewport = Size(411, 904);
const _pixelRatio = 3.0;
const _speakerFolder = 'design-prototypes/thread-redesign-2026-11-15/img';
const _hardwareFolder =
    'design-prototypes/image-stack-v2-2026-11-09/assets/photos';
const _paths = [
  '$_speakerFolder/p1.jpg',
  '$_speakerFolder/p2.jpg',
  '$_speakerFolder/p3.jpg',
  '$_hardwareFolder/board.jpg',
  '$_hardwareFolder/case-2x3.jpg',
  '$_hardwareFolder/desktop-cover.jpg',
  '$_hardwareFolder/fans-1x1.jpg',
  '$_hardwareFolder/msi-cover.jpg',
  '$_hardwareFolder/tv.jpg',
];
const _betweenStart = '试听时，两台音箱都接同一台电脑。';
const _betweenEnd = '先用相同音量，再单独听低频。';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _photo(int id) => _key('editor-image-photo-$id');
Finder _inOverview(Finder finder) =>
    find.descendant(of: _key('image-drag-overview'), matching: finder);

class _CaptureDraft extends ThreadDraftStore {
  _CaptureDraft(this.snapshot);

  final ThreadDraftSnapshot snapshot;

  @override
  Future<bool> get available async => true;

  @override
  Future<ThreadDraftSnapshot?> read(int fid, {required String? uid}) async =>
      snapshot;

  @override
  Future<bool> save(
    int fid,
    ThreadDraftSnapshot snapshot, {
    required String? uid,
    Iterable<String> retainSources = const [],
  }) async => true;
}

Future<void> _loadFonts() async {
  final cjk = File(
    Platform.environment['CHH_CAPTURE_CJK_FONT'] ??
        '/System/Library/Fonts/Hiragino Sans GB.ttc',
  );
  await Future.wait([
    (FontLoader(
      _font,
    )..addFont(cjk.readAsBytes().then(ByteData.sublistView))).load(),
    (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
    (FontLoader('packages/solar_icons/SolarIcons')..addFont(
          rootBundle.load('packages/solar_icons/fonts/SolarIcons.ttf'),
        ))
        .load(),
  ]);
}

Future<void> _write(String name, Uint8List bytes) async {
  final folder = await Directory(
    'build/qa/rich-editor/phase4c',
  ).create(recursive: true);
  await File('${folder.path}/$name.png').writeAsBytes(bytes);
}

Future<void> _save(WidgetTester tester, String scene, Brightness theme) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _pixelRatio);
    try {
      expect((image.width, image.height), (1233, 2712));
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await _write('$scene-${theme.name}', Uint8List.sublistView(png));
    } finally {
      image.dispose();
    }
  });
}

Widget _app(Brightness brightness, Widget content) {
  final theme = buildAppTheme(brightness);
  return RepaintBoundary(
    key: _boundary,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: _font),
      ),
      builder: (_, child) => DefaultTextStyle.merge(
        style: const TextStyle(fontFamily: _font),
        child: child!,
      ),
      home: content,
    ),
  );
}

Future<void> _open(
  WidgetTester tester,
  Brightness brightness,
  int id,
  List<EditorBlock> blocks,
) async {
  final photos = [
    for (final block in blocks.whereType<ImageBlock>()) ...block.photos,
  ];
  final draft = _CaptureDraft(
    ThreadDraftSnapshot(
      title: '两代 M230 桌面实拍',
      document: EditorDocument(blocks),
      photos: [
        for (final photo in photos)
          (
            id: photo.id,
            uri: File(_paths[photo.id]).absolute.uri.toString(),
            aid: '${4100 + photo.id}',
          ),
      ],
    ),
  );
  final attachments = AttachmentController(
    currentUid: () => '1',
    loadContext: () async =>
        const UploadContext(uid: '1', hash: 'fixture', maxBytes: 1024 * 1024),
    upload: (_, _) async => const UploadSucceeded('4200'),
  );
  final tutorial = FormattingTutorial(directory: () async => null);
  tutorial.markSelectionLearned();
  addTearDown(attachments.dispose);
  addTearDown(tutorial.dispose);
  await tester.pumpWidget(
    _app(
      brightness,
      NewThreadPage(
        currentUid: () => '42',
        key: ValueKey(id),
        fid: id,
        forumName: '电脑硬件',
        draftStore: draft,
        loadForm: () async =>
            const PostForm(action: 'unused', formhash: 'fixture'),
        createAttachments: () => attachments,
        onSubmit: (_, _, _) => throw StateError('Capture must never submit'),
        formattingTutorial: tutorial,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _captureDrag(WidgetTester tester, Brightness brightness) async {
  await _open(tester, brightness, 91300 + brightness.index, [
    const ParagraphBlock(text: '同一张桌面上，对比两台音箱的外观。'),
    const ParagraphBlock(text: '先看侧面和接口，再转过来看正面。'),
    const ImageBlock(photos: [EditorPhoto(0)], caption: '原木配色'),
    const ParagraphBlock(text: _betweenStart),
    const ParagraphBlock(text: _betweenEnd),
    const ImageBlock(
      photos: [EditorPhoto(1), EditorPhoto(2)],
      layout: ImageLayout.sideBySide,
      caption: '侧面与接线细节',
    ),
    const ParagraphBlock(text: '桌面实拍完成，接下来对比听感。'),
  ]);
  final source = tester.getCenter(_photo(0));
  final drag = await tester.startGesture(source);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 400));
  expect(_key('editor-object-charge'), findsOneWidget);
  expect(_key('image-drag-overview'), findsNothing);
  await _save(tester, 'hold-600ms', brightness);

  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  expect(find.text('拖到段落之间换位置，拖到照片上合成组图'), findsOneWidget);
  final status = _key('image-drag-status');
  final topStatus = tester.getCenter(status);
  final thumbnail = _key('image-drag-thumbnail');
  expect(tester.getCenter(thumbnail).dy, closeTo(source.dy - 96, .1));
  await _save(tester, 'drag-lift', brightness);

  final between = Offset.lerp(
    tester.getRect(_inOverview(find.text(_betweenStart))).bottomCenter,
    tester.getRect(_inOverview(find.text(_betweenEnd))).topCenter,
    .5,
  )!;
  await drag.moveTo(between + const Offset(0, 96));
  await tester.pumpAndSettle();
  final line = _key('image-drag-insertion');
  expect(line, findsOneWidget);
  await drag.moveTo(tester.getCenter(line) + const Offset(0, 96));
  await tester.pumpAndSettle();
  expect(find.text('松手：移到这里'), findsOneWidget);
  await _save(tester, 'drag-insertion', brightness);

  final group = Offset.lerp(
    tester.getCenter(_inOverview(_photo(1))),
    tester.getCenter(_inOverview(_photo(2))),
    .5,
  )!;
  await drag.moveTo(group + const Offset(0, 96));
  await tester.pumpAndSettle();
  expect(find.text('松手：合成组图，共 3 张'), findsOneWidget);
  await _save(tester, 'drag-merge', brightness);

  await drag.moveTo(tester.getCenter(_key('image-drag-delete')));
  await tester.pumpAndSettle();
  expect(find.text('松手：删除'), findsOneWidget);
  await _save(tester, 'drag-delete', brightness);

  await drag.moveTo(const Offset(208, 188));
  await tester.pumpAndSettle();
  expect(tester.getCenter(status).dy, greaterThan(topStatus.dy + 400));
  await _save(tester, 'drag-capsule-bottom', brightness);
  await drag.cancel();
  await tester.pumpAndSettle();
}

Future<void> _captureLayouts(WidgetTester tester, Brightness brightness) async {
  const layouts = [
    (ImageLayout.sideBySide, 2, 'layout-side-by-side'),
    (ImageLayout.triptych, 3, 'layout-triptych'),
    (ImageLayout.oneLargeTwoSmall, 3, 'layout-one-large-two-small'),
    (ImageLayout.gridFour, 4, 'layout-grid-four'),
    (ImageLayout.grid, 9, 'layout-grid-nine'),
  ];
  for (final (i, (layout, count, name)) in layouts.indexed) {
    await _open(tester, brightness, 91310 + brightness.index * 10 + i, [
      const ParagraphBlock(text: '从正面到接线细节，组图实拍如下。'),
      ImageBlock(
        photos: [
          for (var index = 0; index < count; index++) EditorPhoto(index),
        ],
        caption: '桌面硬件实拍',
        layout: layout,
      ),
      const ParagraphBlock(text: '近距离查看机身与接口。'),
    ]);
    expect(_key('editor-image-layout-tag-0'), findsOneWidget);
    expect(_photo(count - 1).hitTestable(), findsOneWidget);
    await _save(tester, name, brightness);
  }
}

Future<void> _captureCollage(WidgetTester tester, Brightness brightness) async {
  final raster = (await tester.runAsync(() async {
    final sources = await Future.wait([
      for (final path in _paths)
        File(path).readAsBytes().then((bytes) => (bytes: bytes, crop: null)),
    ]);
    final image = await renderEditorCollage(ImageLayout.grid, sources);
    if (brightness == Brightness.light) {
      await _write('published-collage', image);
    }
    return image;
  }))!;
  final provider = MemoryImage(raster);
  final context = tester.element(find.byType(NewThreadPage));
  await tester.runAsync(() => precacheImage(provider, context));
  await tester.pumpWidget(
    _app(
      brightness,
      Builder(
        builder: (context) => ColoredBox(
          color: AppTokens.of(context).bg,
          child: Center(
            child: Image(image: provider, width: _viewport.width),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _save(tester, 'published-collage', brightness);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_enabled) await _loadFonts();
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'captures Phase 4c drag scenes in ${brightness.name}',
      (tester) => _capture(tester, brightness, _paths.take(3), () async {
        await _captureDrag(tester, brightness);
      }),
      skip: !_enabled,
    );
    testWidgets(
      'captures Phase 4c collage scenes in ${brightness.name}',
      (tester) => _capture(tester, brightness, _paths, () async {
        await _captureLayouts(tester, brightness);
        await _captureCollage(tester, brightness);
      }),
      skip: !_enabled,
    );
  }
}

Future<void> _capture(
  WidgetTester tester,
  Brightness brightness,
  Iterable<String> paths,
  Future<void> Function() scenes,
) async {
  installVoiceFixture();
  tester.view.devicePixelRatio = _pixelRatio;
  tester.view.physicalSize = _viewport * _pixelRatio;
  tester.view.padding = const FakeViewPadding(top: 72, bottom: 72);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetPadding);
  final testShadows = debugDisableShadows;
  debugDisableShadows = false;
  try {
    const blank = SizedBox.expand();
    await tester.pumpWidget(_app(brightness, blank));
    final context = tester.element(find.byWidget(blank));
    await tester.runAsync(
      () => Future.wait([
        for (final path in paths)
          precacheImage(
            ResizeImage(
              FileImage(File(path).absolute),
              width: 1440,
              height: 1440,
              policy: ResizeImagePolicy.fit,
            ),
            context,
          ),
      ]),
    );
    await tester.pumpAndSettle();
    await scenes();
    await tester.pumpWidget(const SizedBox.shrink());
  } finally {
    debugDisableShadows = testShadows;
  }
}
