import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:chh_app/design/editor_tokens.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_bbcode.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_block.dart';
import 'package:chh_app/editor/editor_image_submission.dart';
import 'package:chh_app/editor/formatting_panel.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/editor/paragraph_type_tool.dart';
import 'package:chh_app/models/models.dart' show PostForm, UploadContext;
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/parser/image_dimensions.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

class _FakePlatform implements ImagePlatform {
  _FakePlatform(this.uris);

  final List<String> uris;
  final opened = <String>[];
  final pngFlags = <bool>[];
  final discarded = <String>[];
  ImageDimensions? stagedDimensions;

  @override
  Future<List<String>> pick(int max) async => uris.take(max).toList();

  @override
  Future<SourceImage> open(String uri) async {
    opened.add(uri);
    final staging = uri.contains('chhers-rendition-');
    if (staging) {
      stagedDimensions = readImageDimensions(
        await File.fromUri(Uri.parse(uri)).readAsBytes(),
      );
    }
    final extension = uri.toLowerCase().split('.').last;
    return SourceImage(
      handle: opened.length,
      width: staging ? 1600 : 720,
      height: staging ? 791 : 480,
      format: switch (extension) {
        'png' => SourceFormat.png,
        'gif' => SourceFormat.gif,
        _ => SourceFormat.jpeg,
      },
      size: 450,
    );
  }

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) async {
    pngFlags.add(png);
    return EncodedImage('/fake/image-$handle.${png ? 'png' : 'jpg'}', 450);
  }

  @override
  Future<EncodedImage> original(int handle) async =>
      EncodedImage('/fake/image-$handle.gif', 450);

  @override
  Future<void> close(int handle) async {}

  @override
  Future<void> discard(String path) async => discarded.add(path);
}

class _TrackedParagraph extends ParagraphBlock {
  int reads = 0;

  @override
  String get text {
    reads++;
    return '正文';
  }
}

const _context = UploadContext(uid: '42', hash: 'fake', maxBytes: 1024 * 1024);

AttachmentController _attachments(
  _FakePlatform platform,
  List<PreparedImage> uploaded,
) => AttachmentController(
  currentUid: () => _context.uid,
  loadContext: () async => _context,
  pipeline: ImagePipeline(platform),
  upload: (_, image) async {
    uploaded.add(image);
    return UploadSucceeded('${100 + uploaded.length}');
  },
);

Future<Uint8List> _png(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(240, 180);
  picture.dispose();
  try {
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _photo(int id) => _key('editor-image-photo-$id');
Finder _tag(int id) => _key('editor-image-layout-tag-$id');
Finder _caption(int id) => _key('image-caption-placeholder-$id');
Finder _tool(String name) => _key('image-tool-$name');
final _objectPanel = _key('editor-object-panel');
final _overview = _key('image-drag-overview');
final _deletion = _key('image-drag-delete');

Finder _inOverview(Finder finder) =>
    find.descendant(of: _overview, matching: finder);

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _center(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _center(tester, finder);
  await tester.tap(finder);
  await _frames(tester);
}

void _expectTools(List<String> names) {
  expect(_objectPanel, findsOneWidget);
  for (final name in [
    'crop',
    'replace',
    'layout',
    'split',
    'remove',
    'delete',
    'caption',
  ]) {
    expect(_tool(name), names.contains(name) ? findsOneWidget : findsNothing);
  }
}

class _EditorFixture {
  _EditorFixture(
    this.editor,
    this.attachments,
    this.platform,
    this.uploads,
    this.tutorial,
  );

  final BlockEditorController editor;
  final AttachmentController attachments;
  final _FakePlatform platform;
  final List<PreparedImage> uploads;
  final FormattingTutorial tutorial;

  List<ImageBlock> get images =>
      editor.document.blocks.whereType<ImageBlock>().toList();
  List<List<int>> get photoGroups => [
    for (final block in images) [for (final photo in block.photos) photo.id],
  ];

  Future<void> pick(WidgetTester tester, List<String> names) async {
    platform.uris
      ..clear()
      ..addAll(names.map((name) => 'mock://picked/$name'));
    await _tap(tester, _key('attachment-add'));
    await _tap(tester, _key('attachment-gallery'));
  }
}

Future<_EditorFixture> _openEditor(
  WidgetTester tester,
  int fid, {
  FormattingTutorial? preferences,
  bool reducedMotion = true,
}) async {
  installVoiceFixture();
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final platform = _FakePlatform([]);
  final uploads = <PreparedImage>[];
  final attachments = _attachments(platform, uploads);
  final tutorial =
      preferences ?? FormattingTutorial(directory: () async => null);
  if (preferences == null) addTearDown(tutorial.dispose);
  tutorial.markSelectionLearned();
  addTearDown(attachments.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: NewThreadPage(
        fid: fid,
        currentUid: () => _context.uid,
        forumName: '样例版块',
        loadForm: () async => const PostForm(action: 'fake', formhash: 'fake'),
        createAttachments: () => attachments,
        onSubmit: (_, _, _) => throw StateError('No publication expected'),
        formattingTutorial: tutorial,
      ),
    ),
  );
  await _frames(tester);
  final editor = tester
      .widget<BlockEditor>(find.byType(BlockEditor))
      .controller;
  final text = find.descendant(
    of: find.byType(BlockEditor),
    matching: find.byType(TextField),
  );
  await tester.enterText(text, 'abcdef\nlast');
  await _frames(tester);
  await _tap(tester, text.first);
  return _EditorFixture(editor, attachments, platform, uploads, tutorial);
}

Future<TestGesture> _liftSelected(WidgetTester tester, Finder source) async {
  await _center(tester, source);
  final gesture = await tester.startGesture(tester.getCenter(source));
  await tester.pump(EditorObjectTokens.liftAfter);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  expect(_overview, findsOneWidget);
  return gesture;
}

Offset _fingerFor(Offset cardCenter) =>
    cardCenter + const Offset(0, EditorDragTokens.cardLift);

Future<void> _release(
  WidgetTester tester,
  TestGesture gesture,
  Offset target,
) async {
  await gesture.moveTo(target);
  await tester.pump();
  await gesture.up();
  await _frames(tester);
  expect(_overview, findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('draft encoding waits for restoration and keeps its block snapshot', () {
    final paragraph = _TrackedParagraph();
    final blocks = <EditorBlock>[paragraph];
    final draft = EditorDraftBody(EditorDocument(blocks));
    expect(paragraph.reads, 0);
    blocks.clear();

    expect((draft.restore().blocks.single as ParagraphBlock).text, '正文');
    final reads = paragraph.reads;
    expect(reads, greaterThan(0));
    draft.restore();
    expect(paragraph.reads, reads);
  });

  test('draft snapshot preserves group order, layout, crop and captions', () {
    const crop = Rect.fromLTWH(.2, .3, .5, .6);
    const group = ImageBlock(
      photos: [
        EditorPhoto(4, crop: crop),
        EditorPhoto(9),
      ],
      layout: ImageLayout.sideBySide,
      caption: '硬件细节',
    );
    final draft = EditorDraftBody(
      const EditorDocument([
        ParagraphBlock(text: '第一段'),
        group,
        ParagraphBlock(text: '第二段'),
      ]),
    );
    final restored = draft.restore().blocks;
    expect((restored.first as ParagraphBlock).text, '第一段');
    expect((restored.last as ParagraphBlock).text, '第二段');
    final image = restored[1] as ImageBlock;
    expect(image.photos.map((photo) => photo.id), [4, 9]);
    expect(image.photos.first.crop, crop);
    expect(image.layout, ImageLayout.sideBySide);
    expect(image.caption, '硬件细节');
  });

  test(
    'publication uses only a group JPEG and reuses it after a failed post',
    () async {
      final dir = await Directory.systemTemp.createTemp('chh-phase4-test-');
      addTearDown(() => dir.delete(recursive: true));
      final files = [
        await File('${dir.path}/a.png').writeAsBytes(await _png(Colors.blue)),
        await File('${dir.path}/b.png').writeAsBytes(await _png(Colors.orange)),
        await File('${dir.path}/c.png').writeAsBytes(await _png(Colors.green)),
      ];
      final platform = _FakePlatform(
        files.map((file) => file.uri.toString()).toList(),
      );
      final uploaded = <PreparedImage>[];
      final attachments = _attachments(platform, uploaded);
      addTearDown(attachments.dispose);
      await attachments.pick();
      await pumpEventQueue();
      expect(attachments.aids, ['101', '102', '103']);
      attachments.deferSources({0, 1});
      expect(attachments.aids, ['103']);

      final submission = EditorImageSubmission(attachments);
      const draft = EditorDocument([
        ParagraphBlock(text: '上文'),
        ImageBlock(
          photos: [EditorPhoto(0), EditorPhoto(1)],
          layout: ImageLayout.sideBySide,
          caption: '组图说明',
        ),
        ParagraphBlock(text: '下文'),
        ImageBlock(photos: [EditorPhoto(2)]),
      ]);
      final first = await submission.resolve(draft);
      expect(first.aids, ['104', '103']);
      expect(uploaded, hasLength(4));
      expect(uploaded.last.contentType, 'image/jpeg');
      expect(platform.pngFlags.last, isFalse);
      expect(platform.stagedDimensions, (width: 1600, height: 791));
      final staging = File.fromUri(Uri.parse(platform.opened.last));
      expect(staging.existsSync(), isFalse);
      expect(
        const EditorBbcode().encode(first.document),
        '上文\n[attachimg]104[/attachimg]\n'
        '[align=center][size=2][color=#8B8D98]组图说明[/color][/size][/align]'
        '下文\n[attachimg]103[/attachimg]',
      );
      expect((await submission.resolve(draft)).aids, first.aids);
      expect(uploaded, hasLength(4));

      attachments.deferSources({});
      final separate = await submission.resolve(
        const EditorDocument([
          ImageBlock(photos: [EditorPhoto(1), EditorPhoto(0)]),
        ]),
      );
      expect(separate.aids, ['102', '101', '103']);
      expect(uploaded, hasLength(4));
    },
  );

  testWidgets('album batches form sequential still groups separated by GIFs', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99104);
    await fixture.pick(tester, [
      'a.jpg',
      'b.png',
      'animation.GIF',
      'c.jpg',
      'd.jpg',
      'another.gif',
      'e.jpg',
    ]);
    expect(fixture.photoGroups, [
      [0, 1],
      [2],
      [3, 4],
      [5],
      [6],
    ]);
    expect(
      fixture.editor.document.blocks.map(
        (block) => block is ParagraphBlock ? block.text : '图',
      ),
      ['abcdef', '图', '图', '图', '图', '图', 'last'],
    );
    expect(fixture.images.map((block) => block.layout).toSet(), {
      ImageLayout.sequential,
    });
    expect(fixture.uploads.map((image) => image.contentType), [
      'image/jpeg',
      'image/png',
      'image/gif',
      'image/jpeg',
      'image/jpeg',
      'image/gif',
      'image/jpeg',
    ]);
    expect(_tag(0), findsOneWidget);
    expect(_tag(2), findsNothing);
    expect(_caption(0), findsOneWidget);
    final first = tester.getRect(_photo(0));
    final second = tester.getRect(_photo(1));
    expect(first.width, second.width);
    expect(second.top - first.bottom, 4);
  });

  testWidgets('a new group layout tag bumps twice', (tester) async {
    final fixture = await _openEditor(tester, 99116, reducedMotion: false);
    await fixture.pick(tester, ['left.jpg', 'right.jpg']);
    final transform = find
        .descendant(of: _tag(0), matching: find.byType(Transform))
        .first;
    double scale() => tester.widget<Transform>(transform).transform.entry(0, 0);

    expect(scale(), greaterThan(1.05));
    await tester.pump(const Duration(milliseconds: 500));
    expect(scale(), closeTo(1, .015));
    await tester.pump(const Duration(milliseconds: 350));
    expect(scale(), greaterThan(1.05));
    await tester.pump(const Duration(milliseconds: 550));
    expect(scale(), 1);
  });

  for (final formatting in [false, true]) {
    testWidgets(
      'objects select and dismiss in ${formatting ? 'layout' : 'writing'}',
      (tester) async {
        final fixture = await _openEditor(tester, formatting ? 99106 : 99105);
        await fixture.pick(tester, ['single.jpg']);
        await fixture.pick(tester, ['left.jpg', 'right.jpg']);
        if (formatting) {
          await _tap(tester, find.byType(ParagraphTypeTool));
          expect(find.byType(FormattingPanel), findsOneWidget);
        } else {
          expect(tester.testTextInput.isVisible, isTrue);
        }

        await _tap(tester, _photo(0));
        _expectTools(['crop', 'replace', 'delete']);
        expect(find.byType(FormattingPanel), findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(find.text('按住 1 秒拖动，可以换位置、合成组图'), findsOneWidget);

        await _tap(tester, _photo(1));
        _expectTools(['layout', 'split', 'delete']);
        await _tap(tester, _photo(2));
        _expectTools(['crop', 'replace', 'remove', 'delete']);

        final formattingText = _key('format-paragraph-0');
        if (formattingText.evaluate().isNotEmpty) {
          await _center(tester, formattingText);
          await tester.tapAt(
            tester.getRect(formattingText).centerRight - const Offset(12, 0),
          );
          await _frames(tester);
          expect(fixture.editor.caretOffset, 'abcdef'.length);
        } else {
          final body = find
              .descendant(
                of: find.byType(BlockEditor),
                matching: find.byType(EditableText),
              )
              .first;
          await _center(tester, body);
          final render = tester.state<EditableTextState>(body).renderEditable;
          final point = render.localToGlobal(
            render.getLocalRectForCaret(const TextPosition(offset: 3)).center,
          );
          await tester.tapAt(point);
          await _frames(tester);
          expect(fixture.editor.caretOffset, 2);
        }
        expect(fixture.editor.activeBlockIndex, 0);
        expect(_objectPanel, findsNothing);
        expect(find.byType(FormattingSurface), findsNothing);
        expect(tester.testTextInput.isVisible, isTrue);

        await _tap(tester, _photo(1));
        await _tap(tester, _key('editor-object-close'));
        expect(_objectPanel, findsNothing);
      },
    );
  }

  testWidgets(
    'layout tag opens persistent photo thumbnails and applies in place',
    (tester) async {
      final fixture = await _openEditor(tester, 99107);
      await fixture.pick(tester, ['left.jpg', 'right.jpg']);
      expect(_caption(0), findsOneWidget);
      expect(
        find.descendant(of: _tag(0), matching: find.text('逐张')),
        findsOneWidget,
      );
      await _tap(tester, _tag(0));
      final horizontal = _key('image-layout-sideBySide');
      final vertical = _key('image-layout-stacked');
      expect(_objectPanel, findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        find.descendant(
          of: horizontal,
          matching: find.byType(EditorPhotoPreview),
        ),
        findsNWidgets(2),
      );
      await _tap(tester, horizontal);
      expect(fixture.images.single.layout, ImageLayout.sideBySide);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(vertical, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(vertical, findsOneWidget);
      await tester.tapAt(const Offset(3, 150));
      await _frames(tester);
      expect(vertical, findsNothing);
      expect(
        find.descendant(of: _tag(0), matching: find.text('左右')),
        findsOneWidget,
      );
      expect(_objectPanel, findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);
      await _tap(tester, _photo(0));
      _expectTools(['layout', 'split', 'delete']);

      final layout = _tool('layout');
      final hold = await tester.startGesture(tester.getCenter(layout));
      await tester.pump(const Duration(milliseconds: 419));
      expect(vertical, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await hold.up();
      await _frames(tester);
      expect(vertical, findsOneWidget);
      await tester.tapAt(const Offset(3, 150));
      await _frames(tester);

      final pull = await tester.startGesture(tester.getCenter(layout));
      await pull.moveBy(const Offset(0, -16));
      await pull.up();
      await _frames(tester);
      expect(vertical, findsOneWidget);
      await tester.tapAt(const Offset(3, 150));
      await _frames(tester);
      await _tap(tester, layout);
      expect(horizontal, findsOneWidget);
    },
  );

  testWidgets('captions edit directly in writing and return from formatting', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99108);
    await fixture.pick(tester, ['one.jpg', 'two.jpg']);
    await fixture.pick(tester, ['single.jpg']);
    final field = _key('image-caption-field');
    expect(fixture.images.first.caption, isNull);
    await _tap(tester, _caption(2));
    expect(field, findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(_objectPanel, findsNothing);
    await tester.enterText(field, '单张说明');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _frames(tester);
    expect(
      fixture.images.singleWhere((block) => block.photos.length == 1).caption,
      '单张说明',
    );

    await _tap(tester, find.byType(ParagraphTypeTool));
    await _tap(tester, _caption(0));
    expect(find.byType(FormattingSurface), findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(field, '组图说明');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _frames(tester);
    expect(
      fixture.images.singleWhere((block) => block.photos.length == 2).caption,
      '组图说明',
    );
    expect(find.text('单张说明'), findsOneWidget);
    expect(find.text('组图说明'), findsOneWidget);
    expect(field, findsNothing);
  });

  testWidgets('200 ms starts charge and only 1000 ms lifts the photo', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99109, reducedMotion: false);
    await fixture.pick(tester, ['photo.jpg']);
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final charge = _key('editor-object-charge');
    final photo = _photo(0);
    double scale() {
      double? value;
      tester.element(photo).visitAncestorElements((element) {
        if (element.widget case final Transform transform) {
          value = transform.transform.entry(0, 0);
          return false;
        }
        return true;
      });
      return value!;
    }

    final scroll = await tester.startGesture(tester.getCenter(photo));
    await tester.pump();
    expect(scale(), closeTo(.985, .0001));
    await scroll.moveBy(const Offset(0, -11));
    await tester.pump(const Duration(milliseconds: 460));
    expect(charge, findsNothing);
    expect(_overview, findsNothing);
    await scroll.up();
    await _frames(tester);

    final short = await tester.startGesture(tester.getCenter(photo));
    await tester.pump(const Duration(milliseconds: 199));
    expect(charge, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(charge, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 799));
    expect(_overview, findsNothing);
    await short.up();
    await _frames(tester);
    expect(_objectPanel, findsOneWidget);
    expect(_overview, findsNothing);

    final gesture = await tester.startGesture(tester.getCenter(photo));
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump(const Duration(milliseconds: 199));
    expect(charge, findsNothing);
    expect(_overview, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(charge, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(scale(), lessThan(.98));
    expect(scale(), greaterThan(.96));
    await tester.pump(const Duration(milliseconds: 399));
    expect(scale(), closeTo(.96, .001));
    expect(_overview, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(_overview, findsOneWidget);
    expect(_key('image-drag-thumbnail'), findsOneWidget);
    expect(
      calls.where((call) => call.method == 'HapticFeedback.vibrate'),
      hasLength(1),
    );
    final before = fixture.editor.document;
    await gesture.up();
    await _frames(tester);
    expect(fixture.editor.document, same(before));
    expect(fixture.tutorial.dragLearned, isFalse);
  });

  testWidgets('swiping selected and unselected photos scrolls the editor', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99130);
    await fixture.pick(tester, List.generate(8, (i) => 'scroll-$i.jpg'));
    final photo = _photo(1);
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;

    for (final selected in [false, true]) {
      if (selected) await _tap(tester, photo);
      await _center(tester, photo);
      final before = scroll.offset;
      final pointer = await tester.startGesture(tester.getCenter(photo));
      await pointer.moveBy(const Offset(0, -14));
      await pointer.moveBy(const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 1100));
      expect(_key('editor-object-charge'), findsNothing);
      expect(_overview, findsNothing);
      expect(scroll.offset, greaterThan(before + 50));
      await pointer.up();
      await _frames(tester);
      expect(_objectPanel, selected ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('the card anchors the overview and its center hits the photo', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final fixture = await _openEditor(tester, 99131, reducedMotion: false);
    await fixture.pick(tester, ['source.jpg']);
    await fixture.pick(tester, ['lower.jpg']);
    await fixture.pick(tester, ['upper.jpg']);
    final source = _photo(0);
    await _center(tester, source);
    final origin = tester.getCenter(source);
    final pointer = await _liftSelected(tester, source);
    final thumbnail = _key('image-drag-thumbnail');
    final status = _key('image-drag-status');
    final initialCard = tester.getRect(thumbnail);
    expect(initialCard.center, origin - const Offset(0, 96));
    expect(tester.getSize(thumbnail), const Size(132, 96));
    expect(
      tester.getCenter(_inOverview(source)).dy,
      closeTo(initialCard.center.dy, .1),
    );
    final t = AppTokens.of(tester.element(status));
    Color? statusColor() =>
        (tester.widget<DecoratedBox>(status).decoration as BoxDecoration).color;
    expect(statusColor(), t.surface);
    const teaching = '拖到段落之间换位置，拖到照片上合成组图';
    expect(
      tester.getSemantics(find.bySemanticsLabel(teaching)),
      matchesSemantics(label: teaching, isLiveRegion: true),
    );

    final lower = tester.getRect(_inOverview(_photo(1)));
    final upper = tester.getRect(_inOverview(_photo(2)));
    final cardHit = Offset(
      upper.center.dx,
      (upper.bottom + (lower.top - 96)) / 2,
    );
    final fingerHit = _fingerFor(cardHit);
    expect(upper.contains(cardHit), isTrue);
    expect(lower.contains(fingerHit), isTrue);

    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await pointer.moveTo(fingerHit);
    await _frames(tester);
    expect(tester.getCenter(thumbnail).dy, closeTo(cardHit.dy, .1));
    expect(
      tester.getRect(thumbnail).width,
      closeTo(initialCard.width * .8, .1),
    );
    final merge = tester.widget<CustomPaint>(_key('image-drag-merge'));
    expect(merge.foregroundPainter, isNotNull);
    expect(
      tester.getRect(_inOverview(_photo(2))).width,
      closeTo(upper.width * 1.04, .1),
    );
    expect(tester.getRect(_inOverview(_photo(1))), lower);
    expect(find.text('合成组图'), findsNothing);
    expect(statusColor(), t.accent);
    const mergeLabel = '松手：合成组图，共 2 张';
    expect(
      tester.getSemantics(find.bySemanticsLabel(mergeLabel)),
      matchesSemantics(label: mergeLabel, isLiveRegion: true),
    );
    expect(calls.map((call) => call.arguments), [
      'HapticFeedbackType.lightImpact',
    ]);
    await pointer.moveBy(const Offset(1, 0));
    await _frames(tester);
    expect(calls, hasLength(1));

    const navigationInset = FakeViewPadding(bottom: 24);
    tester.view.padding = navigationInset;
    tester.view.viewPadding = navigationInset;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await _frames(tester);
    final deleteBounds = tester.getRect(_deletion);
    expect(deleteBounds.bottom, 900 - 24 - 18);
    final aboveFingerThreshold = deleteBounds.topCenter + const Offset(0, 7);
    await pointer.moveTo(aboveFingerThreshold);
    await _frames(tester);
    expect(find.text('松手：删除'), findsNothing);

    final fingerThreshold = deleteBounds.topCenter + const Offset(0, 8);
    await pointer.moveTo(fingerThreshold);
    await _frames(tester);
    expect(deleteBounds.contains(tester.getCenter(thumbnail)), isFalse);
    expect(find.text('松手：删除'), findsOneWidget);
    expect(statusColor(), t.red);
    expect(calls, hasLength(2));

    await pointer.moveTo(origin);
    await _frames(tester);
    expect(find.text('松手：放回原处'), findsOneWidget);
    expect(statusColor(), t.surface);

    final cardThreshold = _fingerFor(deleteBounds.center);
    expect(deleteBounds.contains(cardThreshold), isFalse);
    await pointer.moveTo(cardThreshold);
    await _frames(tester);
    expect(deleteBounds.contains(tester.getCenter(thumbnail)), isTrue);
    expect(find.text('松手：删除'), findsOneWidget);
    expect(
      calls.map((call) => call.arguments),
      List.filled(3, 'HapticFeedbackType.lightImpact'),
    );
    await pointer.up();
    await _frames(tester);
    expect(fixture.photoGroups, [
      [2],
      [1],
    ]);
    semantics.dispose();
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'insertion and capsule placement with reduced motion $reduced',
      (tester) async {
        final fixture = await _openEditor(
          tester,
          reduced ? 99133 : 99132,
          reducedMotion: reduced,
        );
        await fixture.pick(tester, ['target.jpg']);
        await fixture.pick(tester, ['source.jpg']);
        await _tap(tester, _photo(1));
        final source = _photo(1);
        final pointer = await _liftSelected(tester, source);
        final last = _inOverview(find.text('last'));
        final start = tester.getRect(last);
        final target = _inOverview(_photo(0));
        final targetBefore = tester.getRect(target);
        final thumbnail = _key('image-drag-thumbnail');
        final thumbnailBefore = tester.getRect(thumbnail);

        await pointer.moveTo(_fingerFor(start.topCenter - const Offset(0, 9)));
        await _frames(tester);
        final line = tester.getRect(_key('image-drag-insertion'));
        expect(find.text('松手：移到这里'), findsOneWidget);
        expect(
          tester.getRect(last).top,
          closeTo(start.top + (reduced ? 0 : 40), .1),
        );
        expect(line.width, closeTo(targetBefore.width + 24, .1));
        expect(line.width, greaterThanOrEqualTo(132 + 64));
        expect(line.height, 3);

        await pointer.moveTo(_fingerFor(tester.getCenter(target)));
        await _frames(tester);
        expect(find.text('松手：合成组图，共 2 张'), findsOneWidget);
        expect(
          tester.getRect(target).width,
          closeTo(targetBefore.width * (reduced ? 1 : 1.04), .1),
        );
        expect(
          tester.getRect(thumbnail).width,
          closeTo(thumbnailBefore.width * (reduced ? 1 : .8), .1),
        );

        final status = _key('image-drag-status');
        await pointer.moveTo(const Offset(195, 315));
        await _frames(tester);
        final top = tester.getCenter(status).dy;
        expect(top, lessThan(116));

        await pointer.moveTo(const Offset(195, 259));
        await _frames(tester);
        final low = tester.getRect(status);
        expect(low.top, greaterThan(top + 170));
        expect(low.bottom, lessThan(tester.getRect(_deletion).top));

        await pointer.moveTo(const Offset(195, 280));
        await _frames(tester);
        expect(tester.getRect(status).bottom, low.bottom);

        await pointer.moveTo(const Offset(195, 315));
        await _frames(tester);
        expect(tester.getCenter(status).dy, closeTo(top, .1));
        await pointer.cancel();
        await _frames(tester);
        expect(status, findsNothing);
      },
    );
  }

  testWidgets('a held group member released in place stays in its group', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99134, reducedMotion: false);
    await fixture.pick(tester, ['a.jpg', 'b.jpg']);
    await _tap(tester, _photo(0));
    final member = _photo(1);
    await _tap(tester, member);
    final before = fixture.editor.document;

    final stay = await _liftSelected(tester, member);
    await stay.up();
    await _frames(tester);
    expect(fixture.editor.document, same(before));

    final origin = tester.getCenter(member);
    final back = await _liftSelected(tester, member);
    await back.moveTo(tester.getCenter(_deletion));
    await _frames(tester);
    expect(find.text('松手：删除'), findsOneWidget);
    await back.moveTo(origin);
    await _frames(tester);
    expect(find.text('松手：放回原处'), findsOneWidget);
    await back.up();
    await _frames(tester);
    expect(fixture.editor.document, same(before));
    expect(fixture.photoGroups, [
      [0, 1],
    ]);
  });

  testWidgets('a member swaps with the large photo and keeps its selection', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final fixture = await _openEditor(tester, 99135, reducedMotion: false);
    await fixture.pick(tester, ['large.jpg', 'top.jpg', 'bottom.jpg']);
    await _tap(tester, _tag(0));
    await _tap(tester, _key('image-layout-oneLargeTwoSmall'));
    await tester.tapAt(const Offset(3, 150));
    await _frames(tester);
    await _tap(tester, _photo(0));
    await _tap(tester, _photo(2));
    final before = fixture.editor.document;
    final pointer = await _liftSelected(tester, _photo(2));
    final large = tester.getRect(_inOverview(_photo(0)));
    final small = tester.getRect(_inOverview(_photo(2)));
    final highlight = _key('image-drag-swap');
    final thumbnail = _key('image-drag-thumbnail');
    final cardWidth = tester.getRect(thumbnail).width;
    final calls = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    const label = '松手：交换位置';
    final landing = _fingerFor(large.center);
    await pointer.moveTo(landing);
    await _frames(tester);
    expect(find.text(label), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel(label)),
      matchesSemantics(label: label, isLiveRegion: true),
    );
    expect(tester.getRect(highlight), large);
    final decoration =
        tester.widget<DecoratedBox>(highlight).decoration as BoxDecoration;
    final tokens = AppTokens.of(tester.element(highlight));
    final border = decoration.border! as Border;
    final scale =
        tester.getRect(highlight).width / tester.getSize(highlight).width;
    expect(border.top.width * scale, closeTo(3, .001));
    expect(border.top.color, tokens.accent);
    final status = tester.widget<DecoratedBox>(_key('image-drag-status'));
    expect((status.decoration as BoxDecoration).color, tokens.surface);
    expect(tester.getRect(thumbnail).width, closeTo(cardWidth, .01));
    expect(_key('image-drag-merge'), findsNothing);
    expect(fixture.editor.document, same(before));
    expect(calls, ['HapticFeedbackType.lightImpact']);

    await pointer.moveBy(const Offset(1, 0));
    await _frames(tester);
    expect(calls, hasLength(1));
    final seam = Offset((large.right + small.left) / 2, large.center.dy);
    await pointer.moveTo(_fingerFor(seam));
    await _frames(tester);
    expect(find.text('松手：放回原处'), findsOneWidget);
    expect(highlight, findsNothing);
    expect(_key('image-drag-insertion'), findsNothing);
    expect(calls, hasLength(1));

    await _release(tester, pointer, landing);
    expect(calls, List.filled(2, 'HapticFeedbackType.lightImpact'));
    expect(fixture.photoGroups, [
      [2, 1, 0],
    ]);
    expect(fixture.images.single.layout, ImageLayout.oneLargeTwoSmall);
    expect(find.text('第 1 张（组图共 3 张）'), findsOneWidget);
    expect(fixture.tutorial.dragLearned, isTrue);
    semantics.dispose();
  });

  testWidgets('a member swaps in a sequential group with reduced motion', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99136);
    await fixture.pick(tester, ['first.jpg', 'second.jpg', 'third.jpg']);
    await _tap(tester, _photo(0));
    await _tap(tester, _photo(2));
    final pointer = await _liftSelected(tester, _photo(2));
    final target = _inOverview(_photo(0));
    final targetBounds = tester.getRect(target);
    final landing = _fingerFor(targetBounds.center);
    await pointer.moveTo(landing);
    await _frames(tester);
    expect(find.text('松手：交换位置'), findsOneWidget);
    expect(tester.getRect(_key('image-drag-swap')), targetBounds);
    expect(tester.getRect(target), targetBounds);
    expect(
      tester.getRect(_key('image-drag-thumbnail')).size,
      const Size(132, 96),
    );
    await _release(tester, pointer, landing);
    expect(fixture.photoGroups, [
      [2, 1, 0],
    ]);
    expect(fixture.images.single.layout, ImageLayout.sequential);
    expect(find.text('第 1 张（组图共 3 张）'), findsOneWidget);
    _expectTools(['crop', 'replace', 'remove', 'delete']);
  });

  testWidgets('a held group moves and accepts a photo', (tester) async {
    final fixture = await _openEditor(tester, 99110);
    await fixture.pick(tester, ['single.jpg']);
    await fixture.pick(tester, ['one.jpg', 'two.jpg']);
    await _tap(tester, _tag(1));
    await _tap(tester, _key('image-layout-sideBySide'));
    await tester.tapAt(const Offset(3, 150));
    await _frames(tester);
    final group = fixture.images.singleWhere(
      (block) => block.photos.length == 2,
    );

    final source = _photo(1);
    await _tap(tester, source);
    final drag = await _liftSelected(tester, source);
    expect(
      find.descendant(
        of: _key('image-drag-thumbnail'),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    final last = _inOverview(find.text('last'));
    final end = _fingerFor(
      tester.getRect(last).bottomCenter + const Offset(0, 10),
    );
    await drag.moveTo(end);
    await tester.pump();
    expect(_key('image-drag-insertion'), findsOneWidget);
    expect(fixture.editor.document.blocks.indexOf(group), 1);
    await _release(tester, drag, end);
    final document = fixture.editor.document.blocks;
    final tail = document.indexWhere(
      (block) => block is ParagraphBlock && block.text == 'last',
    );
    expect(document.indexOf(group), greaterThan(tail));

    await _tap(tester, _photo(0));
    final merge = await _liftSelected(tester, _photo(0));
    final destination = _fingerFor(tester.getCenter(_inOverview(_photo(1))));
    await merge.moveTo(destination);
    await tester.pump();
    expect(_key('image-drag-merge'), findsOneWidget);
    expect(find.text('松手：合成组图，共 3 张'), findsOneWidget);
    expect(fixture.images, hasLength(2));
    await _release(tester, merge, destination);
    expect(fixture.photoGroups, [
      [1, 2, 0],
    ]);
    expect(fixture.images.single.layout, ImageLayout.sequential);
    expect(fixture.tutorial.dragLearned, isTrue);
    expect(find.text('按住 1 秒拖动，可以换位置、合成组图'), findsNothing);
  });

  testWidgets('dragging a member can separate it or add it to another group', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99111);
    await fixture.pick(tester, ['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg']);
    await _tap(tester, _photo(0));
    await _tap(tester, _photo(1));
    _expectTools(['crop', 'replace', 'remove', 'delete']);
    final dragOut = await _liftSelected(tester, _photo(1));
    final last = _inOverview(find.text('last'));
    await _release(
      tester,
      dragOut,
      _fingerFor(tester.getRect(last).bottomCenter + const Offset(0, 10)),
    );
    expect(fixture.photoGroups, [
      [0, 2, 3],
      [1],
    ]);

    await _tap(tester, _photo(0));
    await _tap(tester, _photo(2));
    final dragBack = await _liftSelected(tester, _photo(2));
    await _release(
      tester,
      dragBack,
      _fingerFor(tester.getCenter(_inOverview(_photo(1)))),
    );
    expect(fixture.photoGroups, [
      [0, 3],
      [1, 2],
    ]);

    await _tap(tester, _photo(2));
    await _tap(tester, _tool('remove'));
    expect(fixture.photoGroups, [
      [0, 3],
      [1],
      [2],
    ]);
    _expectTools(['crop', 'replace', 'delete']);

    await _tap(tester, _photo(0));
    await _tap(tester, _tool('split'));
    expect(fixture.photoGroups, [
      [0],
      [3],
      [1],
      [2],
    ]);
    _expectTools(['crop', 'replace', 'delete']);
    expect(fixture.uploads, hasLength(4));
  });

  testWidgets(
    'red delete zone and the five-second undo keep uploaded attachments reusable',
    (tester) async {
      final fixture = await _openEditor(tester, 99112);
      await fixture.pick(tester, ['delete.jpg']);
      await _tap(tester, _photo(0));
      final drag = await _liftSelected(tester, _photo(0));
      final point = tester.getCenter(_deletion);
      await drag.moveTo(point);
      await tester.pump();
      expect(_key('image-drag-delete-hot'), findsOneWidget);
      expect(fixture.photoGroups, [
        [0],
      ]);
      await _release(tester, drag, point);

      final undo = find.text('撤销');
      expect(find.text('已删除'), findsOneWidget);
      expect(fixture.images, isEmpty);
      expect(fixture.attachments.aids, isEmpty);
      await _tap(tester, undo);
      expect(fixture.photoGroups, [
        [0],
      ]);
      expect(fixture.attachments.aids, ['101']);
      expect(fixture.uploads, hasLength(1));

      await _tap(tester, _photo(0));
      await tester.tap(_tool('delete'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4999));
      expect(undo, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      await _frames(tester);
      expect(undo, findsNothing);
      expect(fixture.images, isEmpty);
      expect(fixture.attachments.items, isEmpty);
    },
  );

  testWidgets('a new divider is selected and drags without a merge target', (
    tester,
  ) async {
    final fixture = await _openEditor(tester, 99113);
    await fixture.pick(tester, ['photo.jpg']);
    await _tap(tester, find.byType(ParagraphTypeTool));
    await _tap(tester, _key('format-divider'));
    _expectTools(['delete']);
    expect(find.text('分隔线'), findsOneWidget);
    final index = fixture.editor.document.blocks.indexWhere(
      (block) => block is DividerBlock,
    );
    final divider = _key('editor-divider-$index');
    final move = await _liftSelected(tester, divider);
    expect(find.text('拖到段落之间换位置'), findsOneWidget);
    await move.moveTo(_fingerFor(tester.getCenter(_inOverview(_photo(0)))));
    await tester.pump();
    expect(_key('image-drag-merge'), findsNothing);
    final last = _inOverview(find.text('last'));
    await _release(
      tester,
      move,
      _fingerFor(tester.getRect(last).bottomCenter + const Offset(0, 10)),
    );
    final blocks = fixture.editor.document.blocks;
    final newIndex = blocks.indexWhere((block) => block is DividerBlock);
    final tail = blocks.indexWhere(
      (block) => block is ParagraphBlock && block.text == 'last',
    );
    expect(newIndex, greaterThan(tail));

    if (_objectPanel.evaluate().isEmpty) {
      await _tap(tester, _key('editor-divider-$newIndex'));
    }
    await _tap(tester, _tool('delete'));
    expect(fixture.editor.document.blocks.whereType<DividerBlock>(), isEmpty);
    await _tap(tester, find.text('撤销'));
    expect(
      fixture.editor.document.blocks.whereType<DividerBlock>(),
      hasLength(1),
    );
  });

  testWidgets(
    'a reopened editor hides the hint using the saved drag preference',
    (tester) async {
      final preferences = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'editor-object-preferences-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final writer = FormattingTutorial(directory: () async => directory);
        writer.markSelectionLearned();
        writer.markDragLearned();
        await writer.flush();
        writer.dispose();

        final reopened = FormattingTutorial(directory: () async => directory);
        await reopened.load();
        return reopened;
      }))!;
      addTearDown(preferences.dispose);
      expect(preferences.dragLearned, isTrue);
      final reopened = await _openEditor(
        tester,
        99114,
        preferences: preferences,
      );
      await reopened.pick(tester, ['another.jpg']);
      await _tap(tester, _photo(0));
      expect(find.text('按住 1 秒拖动，可以换位置、合成组图'), findsNothing);
      expect(
        find.descendant(of: _objectPanel, matching: find.text('图片')),
        findsOneWidget,
      );
    },
  );
}
