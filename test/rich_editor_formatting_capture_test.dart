import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/design/editor_tokens.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

const _capture = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE3B');
const _boundary = ValueKey('phase3b-capture');
const _cjk = 'ChhersPhase3bCapture';
const _paragraphs = [
  '这次装机用的是华硕 ROG MAXIMUS Z890 HERO，供电做工非常扎实，散热片也很厚。',
  '显卡是 RTX 5090，满载温度只有 68 度，风扇声音比上一代小了不少。',
  '内存是两条 48G DDR5 6400，开 XMP 后一次点亮，跑了两轮 TM5 没有报错。',
  '机箱前面板进风，后侧出风。装好之后再跑一次测试。',
  '整机满载大约 780W，电源用的海韵 VERTEX 1200W，余量足够。',
];

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _loadFonts() async {
  final cjk = File(
    Platform.environment['CHH_CAPTURE_CJK_FONT'] ??
        '/System/Library/Fonts/Hiragino Sans GB.ttc',
  );
  final serif = File(
    Platform.environment['CHH_CAPTURE_SERIF_FONT'] ??
        '/System/Library/Fonts/Supplemental/Songti.ttc',
  );
  await Future.wait([
    (FontLoader(
      _cjk,
    )..addFont(cjk.readAsBytes().then(ByteData.sublistView))).load(),
    (FontLoader(
      'serif',
    )..addFont(serif.readAsBytes().then(ByteData.sublistView))).load(),
    (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
    (FontLoader('packages/solar_icons/SolarIcons')..addFont(
          rootBundle.load('packages/solar_icons/fonts/SolarIcons.ttf'),
        ))
        .load(),
  ]);
}

Offset _point(WidgetTester tester, int index, String word) {
  final paragraph = _key('format-paragraph-$index');
  final context = tester.element(paragraph);
  final text = _paragraphs[index];
  final start = text.indexOf(word);
  final painter =
      TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(EditorTokens.body),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(
        minWidth: tester.getSize(paragraph).width,
        maxWidth: tester.getSize(paragraph).width,
      );
  final box = painter
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 1),
      )
      .first;
  painter.dispose();
  return tester.getTopLeft(paragraph) +
      box.toRect().center +
      const Offset(0, 5);
}

Future<void> _frames(WidgetTester tester, int milliseconds) async {
  for (var left = milliseconds; left > 0; left -= 16) {
    await tester.pump(Duration(milliseconds: left < 16 ? left : 16));
  }
}

Future<void> _save(
  WidgetTester tester,
  String state,
  Brightness brightness,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      expect((image.width, image.height), (1170, 2532));
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final dir = Directory('build/qa/rich-editor/phase3b');
      await dir.create(recursive: true);
      await File('${dir.path}/$state-${brightness.name}.png').writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_capture) await _loadFonts();
  });

  for (final brightness in Brightness.values) {
    testWidgets('captures seven Phase 3b states in ${brightness.name}', (
      tester,
    ) async {
      installVoiceFixture();
      const touch = MethodChannel('chh/editor_touch');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(touch, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(touch, null));
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1170, 2532);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = buildAppTheme(brightness);
      await tester.pumpWidget(
        RepaintBoundary(
          key: _boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: app.copyWith(
              textTheme: app.textTheme.apply(fontFamily: _cjk),
            ),
            home: NewThreadPage(
              fid: 900017 + brightness.index,
              forumName: '电脑硬件',
              loadForm: () async =>
                  const PostForm(action: 'unused', formhash: 'fake'),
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
      await tester.enterText(find.byType(TextField).first, '装机记录');
      final fields = find.descendant(
        of: find.byType(BlockEditor),
        matching: find.byType(TextField),
      );
      final editor = tester
          .widget<BlockEditor>(find.byType(BlockEditor))
          .controller;
      await tester.enterText(fields, _paragraphs.join('\n'));
      await tester.pumpAndSettle();
      await tester.tap(fields.first);
      final start = _paragraphs.first.indexOf('装机') + 1;
      editor.activeParagraph.editingController.selection =
          TextSelection.collapsed(offset: start);
      await tester.pump();
      await tester.tap(find.text('Aa'));
      await tester.pump();
      await _frames(tester, 400);
      expect(find.byType(BlockEditor), findsNothing);
      final session = tester
          .widget<FormattingSurface>(find.byType(FormattingSurface))
          .session;
      expect(session.selectedText, isNull);
      expect(session.swipeDemoActive, isFalse);
      await _save(tester, 'panel-idle', brightness);

      await _frames(tester, 1320);
      expect(session.swipeDemoActive, isTrue);
      await _save(tester, 'swipe-demo', brightness);

      final begin = _point(tester, 0, '装机');
      final across = _point(tester, 0, '华硕');
      final end = _point(tester, 0, '散热片');
      final finger = await tester.startGesture(begin);
      await finger.moveTo(across, timeStamp: const Duration(milliseconds: 80));
      await _frames(tester, 130);
      await finger.moveTo(end, timeStamp: const Duration(milliseconds: 210));
      await _frames(tester, 180);
      expect(session.isDragging, isTrue);
      expect(session.selectedText, startsWith('装机'));
      expect(_key('format-magnifier'), findsOneWidget);
      await _save(tester, 'swipe-magnifier', brightness);

      await finger.up(timeStamp: const Duration(milliseconds: 390));
      await _frames(tester, 280);
      expect(session.swipeDemoActive, isFalse);
      expect(session.isDragging, isFalse);
      expect(_key('format-magnifier'), findsNothing);
      expect(
        find.text('已选 ${session.selectedText!.characters.length} 字'),
        findsOneWidget,
      );
      await _save(tester, 'selection-settled', brightness);

      final color = _key('format-color');
      await tester.tap(color);
      await tester.pump();
      await _frames(tester, 530);
      expect(_key('drawer-press-demo-finger'), findsOneWidget);
      expect(find.text('按住，选其他颜色'), findsOneWidget);
      await _save(tester, 'press-demo', brightness);
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await _frames(tester, 220);
      expect(_key('drawer-press-demo-finger'), findsNothing);
      expect(session.selectedText, isNotNull);

      final press = await tester.startGesture(tester.getCenter(color));
      await tester.pump();
      await _frames(tester, 210);
      expect(_key('editor-drawer'), findsNothing);
      await _save(tester, 'press-half', brightness);

      await _frames(tester, 210);
      await press.up();
      await _frames(tester, 420);
      expect(_key('format-choice-blue'), findsOneWidget);
      await _save(tester, 'drawer-open', brightness);
      await tester.pumpWidget(const SizedBox.shrink());
    }, skip: !_capture);
  }
}
