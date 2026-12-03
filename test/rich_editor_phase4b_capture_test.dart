import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/design/editor_tokens.dart';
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

const _enabled = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE4B');
const _boundary = ValueKey('phase4b-capture');
const _font = 'ChhersPhase4bCapture';
const _fixtureFolder = 'design-prototypes/thread-redesign-2026-11-15/img';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _photo(int id) => _key('editor-image-photo-$id');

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

Future<void> _save(WidgetTester tester, String state, Brightness theme) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      expect((image.width, image.height), (1170, 2532));
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final folder = await Directory(
        'build/qa/rich-editor/phase4b',
      ).create(recursive: true);
      await File(
        '${folder.path}/$state-${theme.name}.png',
      ).writeAsBytes(Uint8List.sublistView(png));
    } finally {
      image.dispose();
    }
  });
}

Future<void> _captureScenes(WidgetTester tester, Brightness brightness) async {
  installVoiceFixture();
  final photos = [
    for (var id = 1; id <= 3; id++) File('$_fixtureFolder/p$id.jpg'),
  ];
  final uris = [for (final photo in photos) photo.absolute.uri.toString()];
  var pickerSelection = <String>[];
  const touch = MethodChannel('chh/editor_touch');
  const images = MethodChannel('chh/image');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(touch, (_) async => null);
  messenger.setMockMethodCallHandler(images, (call) async {
    switch (call.method) {
      case 'pick':
        return pickerSelection;
      case 'open':
        final index = uris.indexOf(call.arguments['uri'] as String);
        return {
          'handle': index,
          'width': 1151,
          'height': index == 0 ? 651 : 648,
          'size': photos[index].lengthSync(),
          'format': 'jpeg',
        };
      case 'encode':
        final file = photos[call.arguments['handle'] as int];
        return {'path': file.absolute.path, 'size': file.lengthSync()};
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
  var aid = 4100;
  final attachments = AttachmentController(
    currentUid: () => '1',
    loadContext: () async =>
        const UploadContext(uid: '1', hash: 'fixture', maxBytes: 1024 * 1024),
    upload: (_, _) async => UploadSucceeded('${aid++}'),
  );
  final tutorial = FormattingTutorial(directory: () async => null);
  addTearDown(attachments.dispose);
  addTearDown(tutorial.dispose);
  await tutorial.load();
  tutorial.markSelectionLearned();
  tutorial.markDragLearned();
  final appTheme = buildAppTheme(brightness);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme.copyWith(
          textTheme: appTheme.textTheme.apply(fontFamily: _font),
        ),
        builder: (_, child) => DefaultTextStyle.merge(
          style: const TextStyle(fontFamily: _font),
          child: child!,
        ),
        home: NewThreadPage(
          currentUid: () => '42',
          fid: 919242 + brightness.index,
          forumName: '电脑硬件',
          loadForm: () async =>
              const PostForm(action: 'unused', formhash: 'fixture'),
          createAttachments: () => attachments,
          onSubmit: (_, _, _) => throw StateError('Capture must never submit'),
          formattingTutorial: tutorial,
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
            FileImage(photo.absolute),
            width: 1440,
            height: 1440,
            policy: ResizeImagePolicy.fit,
          ),
          context,
        ),
    ]),
  );
  final paragraphs = find.descendant(
    of: find.byType(BlockEditor),
    matching: find.byType(TextField),
  );
  final title = find.byType(TextField).first;
  final group = find.byWidgetPredicate(
    (widget) => widget is EditorImageView && widget.block.photos.length == 2,
  );
  final close = _key('editor-object-close');
  final panel = _key('editor-object-panel');
  final tag = _key('editor-image-layout-tag-1');

  Future<void> frame(String name) => _save(tester, name, brightness);

  Future<void> finishMotion() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 480));
    await tester.pump();
  }

  Future<void> tap(Finder target) async {
    await tester.tap(target);
    await finishMotion();
  }

  Future<void> reveal(Finder target) async {
    await Scrollable.ensureVisible(tester.element(target), alignment: .24);
    await finishMotion();
  }

  await tester.enterText(title, '两代 M230 桌面实拍');
  await tester.enterText(
    paragraphs,
    '同一张桌面上，对比两台音箱的外观。\n先看侧面和接口，再转过来看正面。\n接下来放在显示器下面试听。',
  );
  await tester.pumpAndSettle();
  await tap(paragraphs.first);
  pickerSelection = uris.take(1).toList();
  await tap(_key('attachment-add'));
  await tap(_key('attachment-gallery'));
  expect(attachments.aids, ['4100']);

  await tap(_photo(0));
  expect(panel, findsOneWidget);
  expect(_key('image-tool-crop'), findsOneWidget);
  await frame('single-selected');

  await tap(_key('image-caption-placeholder-0'));
  final caption = _key('image-caption-field');
  await tester.enterText(caption, '原木色和米白色放在同一张桌面上。');
  await tester.pump();
  expect(tester.testTextInput.isVisible, isTrue);
  await frame('caption-writing');
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();

  await tap(paragraphs.at(1));
  pickerSelection = uris.skip(1).toList();
  await tap(_key('attachment-add'));
  await tap(_key('attachment-gallery'));
  expect(attachments.aids, ['4100', '4101', '4102']);
  expect(
    tester.widget<EditorImageView>(group).block.layout,
    ImageLayout.sequential,
  );
  FocusManager.instance.primaryFocus?.unfocus();
  await reveal(group);
  await frame('multi-insert');

  await tap(tag);
  final drawer = _key('editor-drawer');
  expect(drawer, findsOneWidget);
  await frame('layout-drawer');
  await tap(_key('image-layout-sideBySide'));
  expect(
    tester.widget<EditorImageView>(group).block.layout,
    ImageLayout.sideBySide,
  );
  expect(drawer, findsOneWidget);
  await tester.tapAt(tester.getCenter(find.text('发表主题')));
  await finishMotion();
  expect(drawer, findsNothing);
  await reveal(group);
  if (close.evaluate().isNotEmpty) await tap(close);
  expect(tag, findsOneWidget);
  await frame('layout-tag');

  await tap(_photo(1));
  expect(panel, findsOneWidget);
  expect(_key('image-tool-split'), findsOneWidget);
  await reveal(group);
  await frame('group-selected');

  await tap(_photo(1));
  expect(panel, findsOneWidget);
  expect(_key('image-tool-remove'), findsOneWidget);
  await frame('member-selected');
  await tap(close);

  await reveal(paragraphs.first);
  await tap(paragraphs.first);
  await tap(find.text('Aa'));
  await tap(_key('format-divider'));
  expect(panel, findsOneWidget);
  expect(_key('editor-divider-1'), findsOneWidget);
  await frame('divider-selected');
  await tap(close);

  await reveal(_photo(0));
  final drag = await tester.startGesture(tester.getCenter(_photo(0)));
  await tester.pump(EditorObjectTokens.chargeAfter);
  final halfCharge = EditorObjectTokens.chargeDuration ~/ 2;
  await tester.pump(halfCharge);
  expect(_key('editor-object-charge'), findsOneWidget);
  await frame('hold-charge');
  await tester.pump(EditorObjectTokens.chargeDuration - halfCharge);
  await tester.pumpAndSettle();
  final overview = _key('image-drag-overview');
  final groupInOverview = find.descendant(of: overview, matching: _photo(1));
  await drag.moveTo(
    tester.getCenter(groupInOverview) +
        const Offset(0, EditorDragTokens.cardLift),
  );
  await finishMotion();
  expect(_key('image-drag-merge'), findsOneWidget);
  await frame('overview-merge');

  await drag.moveTo(tester.getCenter(_key('image-drag-delete')));
  await finishMotion();
  expect(_key('image-drag-delete-hot'), findsOneWidget);
  await frame('overview-delete');
  await drag.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 550));
  expect(find.text('已删除'), findsOneWidget);
  expect(find.text('撤销'), findsOneWidget);
  await frame('undo-toast');
  await tap(find.text('撤销'));
  expect(_photo(0), findsOneWidget);
  await tester.pumpWidget(const SizedBox.shrink());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_enabled) await _loadFonts();
  });

  for (final brightness in Brightness.values) {
    testWidgets('captures twelve Phase 4b states in ${brightness.name}', (
      tester,
    ) async {
      final testShadows = debugDisableShadows;
      debugDisableShadows = false;
      try {
        await _captureScenes(tester, brightness);
      } finally {
        debugDisableShadows = testShadows;
      }
    }, skip: !_enabled);
  }
}
