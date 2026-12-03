import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/design/editor_tokens.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/typography.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_block.dart';
import 'package:chh_app/editor/editor_image_layout.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/editor/thread_draft_store.dart';
import 'package:chh_app/models/models.dart'
    show PostForm, TextBlock, UploadContext;
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/parser/content_walker.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:chh_app/widgets/rich_content_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

import 'support/composer_voice_fixture.dart';

const _enabled = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE4D');
const _boundary = ValueKey('phase4d-capture');
const _font = 'ChhersPhase4dCapture';
const _viewport = Size(411, 904);
const _pixelRatio = 3.0;
const _speakerFolder = 'design-prototypes/thread-redesign-2026-11-15/img';
const _hardwareFolder =
    'design-prototypes/image-stack-v2-2026-11-09/assets/photos';
const _paths = [
  '$_speakerFolder/p1.jpg',
  '$_hardwareFolder/case-2x3.jpg',
  '$_speakerFolder/p2.jpg',
  '$_hardwareFolder/board.jpg',
  '$_speakerFolder/p3.jpg',
  '$_hardwareFolder/desktop-cover.jpg',
  '$_hardwareFolder/fans-1x1.jpg',
  '$_hardwareFolder/msi-cover.jpg',
  '$_hardwareFolder/tv.jpg',
];
const _caption = '桌面和机箱实拍';
const _body = '用同一台电脑试听，先对比外观和接线。';
const _kaiText = '风从窗边吹进来，桌上的旧音箱又响了。音量不大，房间却一下子热闹起来。';
const _faces = '楷体,KaiTi,STKaiti,Kaiti SC';
late List<Size> _photoSizes;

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
  Future<void> loadFile(String family, String path) => (FontLoader(
    family,
  )..addFont(File(path).readAsBytes().then(ByteData.sublistView))).load();
  await Future.wait([
    loadFile(AppType.kaiFontFamily, 'assets/fonts/ChhersKai-Regular.ttf'),
    loadFile(
      _font,
      Platform.environment['CHH_CAPTURE_CJK_FONT'] ??
          '/System/Library/Fonts/Hiragino Sans GB.ttc',
    ),
    loadFile(
      'serif',
      Platform.environment['CHH_CAPTURE_SERIF_FONT'] ??
          '/System/Library/Fonts/Supplemental/Songti.ttc',
    ),
    loadFile(
      'monospace',
      Platform.environment['CHH_CAPTURE_MONOSPACE_FONT'] ??
          '/System/Library/Fonts/Menlo.ttc',
    ),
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
    'build/qa/rich-editor/phase4d',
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
      expect(image.width, 1233);
      expect(image.height, tester.view.physicalSize.height.toInt());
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
      title: '桌面与机箱实拍',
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

ImageBlock _group(ImageLayout layout, int count) => ImageBlock(
  photos: [for (var i = 0; i < count; i++) EditorPhoto(i)],
  caption: _caption,
  layout: layout,
);

Future<void> _waitForPhotoSizes(
  WidgetTester tester,
  List<Finder> photos,
) async {
  bool hasIntrinsicRatio(int index) =>
      (tester.getSize(photos[index]).aspectRatio -
              _photoSizes[index].aspectRatio)
          .abs() <
      .0001;
  // File and codec callbacks complete on the real event loop.
  for (var attempt = 0; attempt < 30; attempt++) {
    if (photos.indexed.every((entry) => hasIntrinsicRatio(entry.$1))) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
  }
  for (final (index, photo) in photos.indexed) {
    expect(
      tester.getSize(photo).aspectRatio,
      closeTo(_photoSizes[index].aspectRatio, .0001),
    );
  }
}

Future<void> _captureLayouts(WidgetTester tester, Brightness brightness) async {
  final layouts = [
    for (var count = 2; count <= 9; count++)
      (ImageLayout.originalRatio, count, 'original-ratio-$count'),
    (ImageLayout.oneLargeThreeSmall, 4, 'one-large-three-small-4'),
    (ImageLayout.oneLargeFourSmall, 5, 'one-large-four-small-5'),
    for (var count = 5; count <= 9; count++)
      (ImageLayout.grid, count, 'grid-$count'),
  ];
  for (final (i, (layout, count, name)) in layouts.indexed) {
    tester.view.physicalSize =
        (layout == ImageLayout.originalRatio && count >= 6
            ? const Size(411, 1120)
            : _viewport) *
        _pixelRatio;
    await _open(tester, brightness, 91410 + brightness.index * 100 + i, [
      const ParagraphBlock(text: _body),
      _group(layout, count),
    ]);
    if (layout == ImageLayout.originalRatio) {
      await _waitForPhotoSizes(tester, [
        for (var index = 0; index < count; index++) _photo(index),
      ]);
    }
    expect(_key('editor-image-layout-tag-0'), findsOneWidget);
    expect(_photo(count - 1).hitTestable(), findsOneWidget, reason: name);
    await _save(tester, name, brightness);
  }
  tester.view.physicalSize = _viewport * _pixelRatio;
}

Future<void> _captureDrawers(WidgetTester tester, Brightness brightness) async {
  for (final (count, layout) in [
    (3, ImageLayout.oneLargeTwoSmall),
    (5, ImageLayout.oneLargeFourSmall),
  ]) {
    await _open(tester, brightness, 91600 + count, [
      const ParagraphBlock(text: _body),
      _group(layout, count),
    ]);
    await tester.tap(_key('editor-image-layout-tag-0'));
    await tester.pumpAndSettle();
    final option = _key('image-layout-originalRatio');
    expect(option, findsOneWidget);
    final thumbnails = find.descendant(
      of: option,
      matching: find.byType(EditorPhotoPreview),
    );
    expect(thumbnails, findsNWidgets(count));
    await _waitForPhotoSizes(tester, [
      for (var index = 0; index < count; index++) thumbnails.at(index),
    ]);
    await _save(tester, 'layout-drawer-$count', brightness);
  }
}

Future<void> _captureSwap(WidgetTester tester, Brightness brightness) async {
  await _open(tester, brightness, 91611, [
    const ParagraphBlock(text: _body),
    _group(ImageLayout.oneLargeFourSmall, 5),
    const ParagraphBlock(text: '随后记录使用感受。'),
  ]);
  await tester.tap(_photo(0));
  await tester.pumpAndSettle();
  await tester.tap(_photo(4));
  await tester.pumpAndSettle();
  final drag = await tester.startGesture(tester.getCenter(_photo(4)));
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  final target = tester.getCenter(_inOverview(_photo(0)));
  await drag.moveTo(target + const Offset(0, EditorDragTokens.cardLift));
  await tester.pumpAndSettle();
  expect(find.text('松手：交换位置'), findsOneWidget);
  expect(_key('image-drag-swap'), findsOneWidget);
  await _save(tester, 'group-swap', brightness);
  await drag.cancel();
  await tester.pumpAndSettle();
}

Future<void> _captureKai(WidgetTester tester, Brightness brightness) async {
  await _open(tester, brightness, 91612, [
    const ParagraphBlock(text: _kaiText),
    const ParagraphBlock(text: '桌面上还有一盏灯。'),
  ]);
  await tester.tap(find.text('Aa'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.tap(find.text('选整段'));
  await tester.pump(const Duration(milliseconds: 350));
  final font = await tester.startGesture(tester.getCenter(_key('format-font')));
  await tester.pump(const Duration(milliseconds: 420));
  await font.up();
  await tester.pump(const Duration(milliseconds: 400));
  expect(_key('format-choice-kai'), findsOneWidget);
  await tester.tap(_key('format-choice-kai'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await _save(tester, 'font-drawer', brightness);
  await tester.tapAt(const Offset(4, 410));
  await tester.pump(const Duration(milliseconds: 300));
  final semantics = tester.ensureSemantics();
  try {
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('取消选择'));
  } finally {
    semantics.dispose();
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 750));
  final surface = tester.widget<FormattingSurface>(
    find.byType(FormattingSurface),
  );
  expect(surface.session.selectedText, isNull);
  await _save(tester, 'editor-kai', brightness);

  final body = html
      .parseFragment(
        '<div><font face="$_faces">$_kaiText</font><br>'
        '<br>桌面上还有一盏灯。</div>',
      )
      .children
      .single;
  final blocks = parseContentBlocks(body).whereType<TextBlock>();
  await tester.pumpWidget(
    _app(
      brightness,
      Scaffold(
        appBar: AppBar(
          title: const Text('桌边随记'),
          titleTextStyle: AppType.headline.copyWith(
            fontFamily: _font,
            color: buildAppTheme(brightness).colorScheme.onSurface,
          ),
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              for (final block in blocks)
                RichContentText(
                  block: block,
                  style: const TextStyle(fontFamily: _font, fontSize: 17),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _save(tester, 'reader-kai', brightness);
}

Future<void> _captureCollages(
  WidgetTester tester,
  Brightness brightness,
) async {
  for (final (layout, count, name) in [
    (ImageLayout.originalRatio, 5, 'published-original-ratio'),
    (ImageLayout.oneLargeFourSmall, 5, 'published-one-large-four-small'),
    (ImageLayout.grid, 7, 'published-grid-7'),
  ]) {
    final raster = (await tester.runAsync(() async {
      final sources = await Future.wait([
        for (final path in _paths.take(count))
          File(path).readAsBytes().then((bytes) => (bytes: bytes, crop: null)),
      ]);
      return renderEditorCollage(layout, sources);
    }))!;
    final provider = MemoryImage(raster);
    late BuildContext imageContext;
    await tester.pumpWidget(
      _app(
        brightness,
        Scaffold(
          body: Center(
            child: Builder(
              builder: (context) {
                imageContext = context;
                return Image(image: provider, width: _viewport.width);
              },
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => precacheImage(provider, imageContext));
    await tester.pumpAndSettle();
    await _save(tester, name, brightness);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!_enabled) return;
    await _loadFonts();
    _photoSizes = await Future.wait([
      for (final path in _paths)
        ui.ImmutableBuffer.fromFilePath(path).then(editorEncodedImageSize),
    ]);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'captures Phase 4d group swap and font scenes in ${brightness.name}',
      (tester) => _capture(tester, brightness, _paths.take(5), () async {
        await _captureSwap(tester, brightness);
        await _captureKai(tester, brightness);
      }),
      skip: !_enabled,
    );
    testWidgets(
      'captures Phase 4d layout and collage scenes in ${brightness.name}',
      (tester) => _capture(tester, brightness, _paths, () async {
        await _captureLayouts(tester, brightness);
        await _captureDrawers(tester, brightness);
        await _captureCollages(tester, brightness);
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
