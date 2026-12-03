import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/design/motion.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_tools.dart';
import 'package:chh_app/editor/formatting_panel.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/ui/app_button.dart';
import 'package:chh_app/voice/speech_engine.dart';
import 'package:chh_app/widgets/composer/composer_tool_strip.dart';
import 'package:chh_app/widgets/composer/dictation_controller.dart';
import 'package:chh_app/widgets/composer/voice_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shared_sheet_back_test.dart' show predictive;
import 'support/composer_voice_fixture.dart';

const _capture = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE2');
const _captureKey = ValueKey('phase2-capture');

final _fields = find.descendant(
  of: find.byType(BlockEditor),
  matching: find.byType(TextField),
);

Future<BlockEditorController> _open(
  WidgetTester tester,
  int fid, {
  bool pushed = false,
  double width = 390,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _capture ? const Size(390, 660) : Size(width, 844);
  if (!_capture) tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);
  var theme = buildAppTheme(Brightness.light);
  if (_capture) {
    await tester.runAsync(() async {
      final font = File(
        Platform.environment['CHH_CAPTURE_CJK_FONT'] ??
            '/System/Library/Fonts/Hiragino Sans GB.ttc',
      );
      await Future.wait([
        (FontLoader(
          'Phase2Capture',
        )..addFont(font.readAsBytes().then(ByteData.sublistView))).load(),
        (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
        (FontLoader('packages/solar_icons/SolarIcons')..addFont(
              rootBundle.load('packages/solar_icons/fonts/SolarIcons.ttf'),
            ))
            .load(),
      ]);
    });
    theme = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'Phase2Capture'),
    );
  }
  final navigator = GlobalKey<NavigatorState>();
  final page = NewThreadPage(
    fid: fid,
    currentUid: () => '42',
    forumName: '离线版块',
    loadForm: () async => const PostForm(action: 'unused', formhash: 'fake'),
    onSubmit: (_, _, _) => throw StateError('This test must never publish'),
    formattingTutorial: FormattingTutorial(directory: () async => null),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        navigatorKey: navigator,
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: pushed ? const Scaffold(body: Text('离线版块')) : page,
      ),
    ),
  );
  if (pushed) {
    navigator.currentState!.push(
      AppEdgeGesturePageRoute<void>(builder: (_) => page),
    );
  }
  await tester.pumpAndSettle();
  return tester.widget<BlockEditor>(find.byType(BlockEditor)).controller;
}

Future<void> _saveScreenshot(WidgetTester tester) async {
  if (!_capture) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('build/qa/rich-editor/phase2-writing.png').writeAsBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

List<String> _imeCalls(WidgetTester tester) =>
    tester.testTextInput.log.map((call) => call.method).toList();

void main() {
  testWidgets('new thread keeps the full voice prompt at 360dp', (
    tester,
  ) async {
    installVoiceFixture();
    await _open(tester, 99996, width: 360);
    final voice = find.byType(VoiceBar);
    final label = tester.renderObject<RenderParagraph>(find.text('按住说话'));
    final strip = find.byType(ComposerToolStrip);
    expect(label.didExceedMaxLines, isFalse);
    expect(tester.getCenter(voice).dx, tester.getCenter(strip).dx);
    expect(
      tester.getRect(voice).right,
      lessThanOrEqualTo(tester.getRect(find.byType(ComposerImageTool)).left),
    );
  });

  testWidgets('photo drag fades and locks the header, tools and object panel', (
    tester,
  ) async {
    installVoiceFixture();
    final editor = await _open(tester, 100010);
    tester.view.resetViewInsets();
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    await tester.enterText(find.widgetWithText(TextField, '标题'), '装机记录');
    editor.insertPhotosAfter(0, [const EditorPhoto(37)], isGif: (_) => false);
    await tester.pumpAndSettle();

    final photo = find.byKey(const ValueKey('editor-image-photo-37'));
    await tester.ensureVisible(photo);
    await tester.tap(photo);
    await tester.pumpAndSettle();
    final toolbar = find.byType(NavigationToolbar);
    final strip = find.byType(ComposerToolStrip);
    final panel = find.byType(EditorObjectPanel);
    final publish = find.widgetWithText(AppButton, '发表');
    final cancel = find.widgetWithText(AppButton, '取消');
    final aa = find.text('Aa');
    final panelClose = find.byKey(const ValueKey('editor-object-close'));
    final hitTargets = [publish, cancel, aa, panelClose];
    final taps = hitTargets.map(tester.getCenter).toList();
    final publishBeforeLift = tester.widget<AppButton>(publish).onPressed!;
    for (final target in hitTargets) {
      expect(target.hitTestable(), findsOneWidget);
    }

    double opacity(Finder child) => tester
        .renderObject<RenderAnimatedOpacity>(
          find.ancestor(of: child, matching: find.byType(AnimatedOpacity)),
        )
        .opacity
        .value;

    final finger = await tester.startGesture(tester.getCenter(photo));
    await tester.pump(const Duration(seconds: 1));
    final status = find.byKey(const ValueKey('image-drag-status'));
    expect(status, findsOneWidget);
    expect(tester.widget<AppButton>(publish).onPressed, isNull);
    for (final target in hitTargets) {
      expect(target.hitTestable(), findsNothing);
    }
    for (final tap in taps) {
      await tester.tapAt(tap);
    }
    publishBeforeLift();
    await tester.pump(AppMotion.fade ~/ 2);
    for (final chrome in [toolbar, strip, panel]) {
      expect(opacity(chrome), allOf(greaterThan(0), lessThan(1)));
    }
    await tester.pump(AppMotion.fade ~/ 2);
    for (final chrome in [toolbar, strip, panel]) {
      expect(opacity(chrome), 0);
    }
    expect(tester.getRect(toolbar).contains(tester.getCenter(status)), isTrue);
    expect(find.text('发表中'), findsNothing);
    expect(find.text('图片未上传，请重试'), findsNothing);
    expect(find.byType(FormattingSurface), findsNothing);

    await finger.up();
    await tester.pumpAndSettle();
    for (final target in hitTargets) {
      expect(target.hitTestable(), findsOneWidget);
    }
    expect(status, findsNothing);
  });

  testWidgets(
    'Android BACK after Aa dismissal hides the IME before leaving the editor',
    (tester) async {
      installVoiceFixture();
      final editor = await _open(tester, 100004, pushed: true);
      await tester.enterText(_fields, '装机记录');
      await tester.pumpAndSettle();
      final paragraph = editor.activeParagraph;
      final selection = paragraph.editingController.selection;

      final aa = find.text('Aa');
      await tester.longPress(aa);
      await tester.pumpAndSettle();
      expect(find.text('大标题'), findsOneWidget);
      await tester.tapAt(tester.getCenter(aa));
      await tester.pumpAndSettle();
      expect(find.text('大标题'), findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(paragraph.focusNode.hasFocus, isTrue);

      tester.testTextInput.log.clear();
      // The device forwarded a commit without a preceding predictive start.
      await predictive(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.byType(NewThreadPage), findsOneWidget);
      expect(paragraph.focusNode.hasFocus, isTrue);
      expect(paragraph.editingController.selection, selection);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(_imeCalls(tester), contains('TextInput.hide'));
      expect(_imeCalls(tester), isNot(contains('TextInput.clearClient')));

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await predictive(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.byType(NewThreadPage), findsNothing);
      expect(find.text('离线版块'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Android Cancel still leaves the editor while the IME is visible',
    (tester) async {
      installVoiceFixture();
      await _open(tester, 100005, pushed: true);
      await tester.enterText(_fields, '装机记录');
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(NewThreadPage), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'writing canvas taps move the caret and bring back the IME',
    (tester) async {
      installVoiceFixture();
      final editor = await _open(tester, 100001);
      await tester.enterText(_fields, 'abcdef');
      await tester.pump();
      final caret = editor.activeParagraph.editingController;
      final editable = tester.state<EditableTextState>(
        find.descendant(of: _fields, matching: find.byType(EditableText)),
      );
      final render = editable.renderEditable;
      final start = render.localToGlobal(
        render.getLocalRectForCaret(const TextPosition(offset: 2)).center,
      );
      await tester.tapAt(start);
      await tester.pump();
      expect(caret.selection.extentOffset, 2);

      final title = find.widgetWithText(TextField, '标题');
      await tester.tap(title);
      await tester.pump();
      expect(editor.activeParagraph.focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isTrue);
      final canvas = tester.getRect(find.byType(CustomScrollView));
      final blank = Offset(canvas.center.dx, canvas.bottom - 12);
      await tester.tapAt(blank);
      await tester.pump();
      expect(editor.activeParagraph.focusNode.hasFocus, isTrue);
      expect(caret.selection.extentOffset, 7);
      expect(tester.testTextInput.isVisible, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'formatting tap hands the new paragraph and caret to Android',
    (tester) async {
      installVoiceFixture();
      final messenger = tester.binding.defaultBinaryMessenger;
      const touchChannel = MethodChannel('chh/editor_touch');
      final touches = <String>[];
      messenger.setMockMethodCallHandler(touchChannel, (call) async {
        touches.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(touchChannel, null));
      final editor = await _open(tester, 100002);
      await tester.enterText(_fields, 'first\nsecond');
      await tester.pumpAndSettle();
      expect(editor.activeBlockIndex, 1);
      tester.view.resetViewInsets();

      await tester.tap(find.text('Aa'));
      await tester.pump();
      final first = find.byKey(const ValueKey('format-paragraph-0'));
      final row = tester.getRect(first);
      await tester.tapAt(row.centerRight - const Offset(10, 0));
      await tester.pump();
      expect(
        tester
            .widget<FormattingSurface>(find.byType(FormattingSurface))
            .session
            .caret,
        (index: 0, offset: 5),
      );

      touches.clear();
      tester.testTextInput.log.clear();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      expect(editor.activeBlockIndex, 0);
      expect(editor.caretOffset, 5);
      expect(editor.activeParagraph.focusNode.hasFocus, isTrue);
      expect(_imeCalls(tester), contains('TextInput.show'));
      expect(touches, ['editorTapped']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final (formatting, imeVisible, gap, fid) in [
    (false, false, 16.0, 100006),
    (false, true, 2.0, 100007),
    (true, false, 16.0, 100008),
    (true, false, 2.0, 100009),
  ]) {
    testWidgets(
      '${formatting ? 'formatting' : 'writing'} blank ${gap}dp below the last '
      'paragraph places the caret at the end and opens the IME '
      '(initially visible: $imeVisible)',
      (tester) async {
        installVoiceFixture();
        final editor = await _open(tester, fid);
        await tester.enterText(_fields, 'first\nsecond');
        await tester.pumpAndSettle();
        await tester.tap(_fields.first);
        await tester.pumpAndSettle();
        expect(editor.activeBlockIndex, 0);

        if (formatting) {
          await tester.tap(find.text('Aa'));
        } else if (!imeVisible) {
          tester.testTextInput.hide();
        }
        if (!imeVisible) tester.view.resetViewInsets();
        await tester.pump();
        expect(tester.testTextInput.isVisible, imeVisible);

        final last = formatting
            ? find.byKey(const ValueKey('format-paragraph-1'))
            : find.descendant(
                of: _fields.last,
                matching: find.byType(EditableText),
              );
        final rect = tester.getRect(last);
        final x = gap == 2 ? rect.left / 2 : rect.left + 5;
        await tester.tapAt(Offset(x, rect.bottom + gap));
        await tester.pumpAndSettle();
        expect(find.byType(FormattingSurface), findsNothing);
        expect(editor.activeBlockIndex, 1);
        expect(editor.caretOffset, 'second'.length);
        expect(editor.activeParagraph.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
      },
    );
  }

  testWidgets('writing resumes at a paragraph found by scrolling in Aa', (
    tester,
  ) async {
    installVoiceFixture();
    final editor = await _open(tester, 100003);
    await tester.enterText(
      _fields,
      List.generate(60, (index) => 'Paragraph $index').join('\n'),
    );
    await tester.pumpAndSettle();
    expect(editor.activeBlockIndex, 59);
    expect(tester.testTextInput.isVisible, isTrue);
    tester.view.resetViewInsets();
    await tester.tap(find.text('Aa'));
    await tester.pump();

    final canvas = find.byType(CustomScrollView);
    tester.widget<CustomScrollView>(canvas).controller!.jumpTo(900);
    await tester.pump();
    final viewport = tester.getRect(canvas);
    final index = Iterable<int>.generate(60).firstWhere((index) {
      final row = find.byKey(ValueKey('format-paragraph-$index'));
      return row.evaluate().isNotEmpty &&
          viewport.deflate(64).contains(tester.getCenter(row));
    });
    final row = find.byKey(ValueKey('format-paragraph-$index'));
    await tester.tapAt(tester.getRect(row).centerRight - const Offset(10, 0));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();

    expect(index, greaterThan(15));
    expect(editor.activeBlockIndex, index);
    expect(editor.caretOffset, 'Paragraph $index'.length);
    expect(editor.activeParagraph.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('Aa drawer stays open and preserves the writing IME', (
    tester,
  ) async {
    installVoiceFixture();
    final editor = await _open(tester, 99996);
    await tester.enterText(_fields, '装机记录');
    await tester.pump();
    final active = editor.activeParagraph;
    final oldSelection = active.editingController.selection;
    final ime = tester.testTextInput;
    ime.log.clear();

    final aa = find.text('Aa');
    final finger = await tester.startGesture(tester.getCenter(aa));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 419));
    expect(find.text('大标题'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('大标题'), findsOneWidget);
    expect(find.text('居中'), findsNothing);
    await _saveScreenshot(tester);
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('引用'), findsOneWidget);
    expect(active.block.type, ParagraphType.body);
    await tester.tap(find.text('引用'));
    await tester.pumpAndSettle();
    expect(active.block.type, ParagraphType.quote);
    expect(find.text('引用'), findsOneWidget);
    await tester.tapAt(tester.getCenter(aa));
    await tester.pumpAndSettle();
    expect(find.text('引用'), findsNothing);
    expect(find.byType(FormattingSurface), findsNothing);
    expect(active.focusNode.hasFocus, isTrue);
    expect(active.editingController.selection, oldSelection);
    expect(ime.isVisible, isTrue);
    expect(
      _imeCalls(tester),
      isNot(contains(anyOf('TextInput.hide', 'TextInput.clearClient'))),
    );
  });

  testWidgets('formatting dock gives its space to IME without opening a gap', (
    tester,
  ) async {
    installVoiceFixture();
    final editor = await _open(tester, 100011);
    await tester.enterText(_fields, '离线输入');
    await tester.tap(find.text('Aa'));
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final panel = find.byType(FormattingPanel);
    final viewport = find.byType(CustomScrollView);
    final dock = tester.getRect(panel);
    final editorBottom = tester.getBottomLeft(viewport).dy;
    final panelState = tester.state(panel);
    final strip = find.byType(ComposerToolStrip);
    final position = tester
        .widget<CustomScrollView>(viewport)
        .controller!
        .position;
    final ime = tester.testTextInput;
    ime.log.clear();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pump();
    expect(find.byType(BlockEditor), findsOneWidget);
    expect(tester.state(panel), same(panelState));
    expect(tester.getRect(panel), dock);
    expect(tester.getBottomLeft(viewport).dy, editorBottom);
    await tester.pump(const Duration(milliseconds: 80));
    expect(_imeCalls(tester), contains('TextInput.show'));
    expect(editor.activeParagraph.focusNode.hasFocus, isTrue);
    expect(tester.getRect(panel), dock);

    final writingStrip = tester.widget(strip);
    final writingEditor = tester.widget(find.byType(BlockEditor));
    for (final inset in [12.0, dock.height / 2, dock.height - 1]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pump(const Duration(microseconds: 8333));
      expect(tester.state(panel), same(panelState));
      expect(tester.getRect(panel), dock);
      expect(tester.getBottomLeft(viewport).dy, editorBottom);
      expect(tester.widget(strip), same(writingStrip));
      expect(tester.widget(find.byType(BlockEditor)), same(writingEditor));
    }
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(of: panel, matching: find.byType(IgnorePointer))
                .first,
          )
          .ignoring,
      isTrue,
    );

    tester.view.viewInsets = FakeViewPadding(bottom: dock.height + 24);
    await tester.pump();
    expect(tester.getBottomLeft(viewport).dy, editorBottom - 24);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(panel, findsNothing);
    expect(tester.getBottomLeft(viewport).dy, editorBottom - 24);
    expect(tester.widget(strip), same(writingStrip));
    expect(tester.widget(find.byType(BlockEditor)), same(writingEditor));
    expect(
      tester.widget<CustomScrollView>(viewport).controller!.position,
      same(position),
    );
    expect(
      _imeCalls(tester).where((method) => method == 'TextInput.setClient'),
      hasLength(1),
    );
    expect(editor.activeParagraph.block.text, '离线输入');
  });

  testWidgets('topic Aa releases the dock if the IME never supplies an inset', (
    tester,
  ) async {
    installVoiceFixture();
    await _open(tester, 100013);
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    tester.view.resetViewInsets();
    await tester.enterText(_fields, '离线输入');
    await tester.pumpAndSettle();
    final strip = find.byType(ComposerToolStrip);
    final writingBottom = tester.getBottomLeft(strip).dy;

    await tester.tap(find.text('Aa'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pump();
    final panel = find.byType(FormattingPanel);
    expect(panel, findsOneWidget);
    expect(tester.getBottomLeft(strip).dy, lessThan(writingBottom));
    final writingEditor = tester.widget(find.byType(BlockEditor));

    await tester.pump(const Duration(milliseconds: 351));
    await tester.pump();
    expect(panel, findsNothing);
    expect(tester.getBottomLeft(strip).dy, writingBottom);
    expect(tester.widget(find.byType(BlockEditor)), same(writingEditor));
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('Aa switches to the model body and restores keyboard and caret', (
    tester,
  ) async {
    installVoiceFixture();
    final editor = await _open(tester, 99999);
    await tester.enterText(_fields, '装机显卡');
    final active = editor.activeParagraph;
    active.editingController.selection = const TextSelection.collapsed(
      offset: 4,
    );
    await tester.pump();
    final ime = tester.testTextInput;
    expect(ime.isVisible, isTrue);
    final caretOffset = editor.caretOffset;
    final editable = active.editable;

    ime.log.clear();
    await tester.tap(find.text('Aa'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.byType(BlockEditor), findsNothing);
    expect(active.editable, same(editable));
    expect(active.focusNode.hasFocus, isFalse);
    expect(active.focusNode.canRequestFocus, isFalse);
    final session = tester
        .widget<FormattingSurface>(find.byType(FormattingSurface))
        .session;
    expect(session.selectedText, isNull);
    expect(session.caretOffset, caretOffset);
    expect(ime.isVisible, isFalse);
    expect(_imeCalls(tester), contains('TextInput.hide'));
    await tester.tap(find.byKey(const ValueKey('format-alignment')));
    await tester.pump();
    expect(active.block.alignment, ParagraphAlignment.center);
    await tester.tap(find.text('选整段'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 230));
    expect(session.selectedText, '装机显卡');
    await tester.tap(find.byKey(const ValueKey('format-emphasis')));
    await tester.pump();
    final style = active.block.styles.single;
    expect((style.start, style.end, style.style.bold), (0, 4, true));

    tester.view.resetViewInsets();
    ime.log.clear();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    // The already-laid-out client can connect after UP, before drawing the
    // writing surface or receiving any IME insets.
    await tester.idle();
    expect(find.byType(FormattingSurface), findsOneWidget);
    expect(active.focusNode.hasFocus, isTrue);
    final input = ime.log
        .where(
          (call) => const {
            'TextInput.setClient',
            'TextInput.setEditingState',
            'TextInput.show',
          }.contains(call.method),
        )
        .toList();
    expect(input.map((call) => call.method), [
      'TextInput.setClient',
      'TextInput.setEditingState',
      'TextInput.show',
    ]);
    final initialState = input[1].arguments as Map;
    expect(initialState['text'], active.editingController.text);
    expect(initialState['selectionBase'], 4);
    expect(initialState['selectionExtent'], 4);
    await tester.pumpAndSettle();
    expect(find.byType(FormattingSurface), findsNothing);
    expect(active.editable, same(editable));
    expect(active.focusNode.canRequestFocus, isTrue);
    expect(tester.widget<TextField>(_fields).textAlign, TextAlign.center);
    expect(
      active.editingController.selection,
      const TextSelection.collapsed(offset: 4),
    );
    expect(ime.isVisible, isTrue);
    expect(
      _imeCalls(tester).where((call) => call == 'TextInput.show'),
      hasLength(1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    final reopened = await _open(tester, 99999);
    final saved = reopened.activeParagraph.block;
    expect(saved.text, '装机显卡');
    expect(saved.alignment, ParagraphAlignment.center);
    expect(saved.styles.single.style.bold, isTrue);
  });

  testWidgets('Aa stages the covered dock and retains the editor viewport', (
    tester,
  ) async {
    installVoiceFixture();
    final editor = await _open(tester, 100012, width: 360);
    await tester.enterText(_fields, 'first\nsecond');
    await tester.pumpAndSettle();
    final document = editor.document;
    final caret = editor.caretOffset;
    final title = find.widgetWithText(TextField, '标题');
    final titleElement = tester.element(title);
    final viewport = find.byType(CustomScrollView);
    final scrollable = find
        .descendant(of: viewport, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    final panel = find.byType(FormattingPanel);

    await tester.tap(find.text('Aa'));
    await tester.pump(const Duration(microseconds: 8333));
    final surface = tester.widget<FormattingSurface>(
      find.byType(FormattingSurface),
    );
    expect(surface.session.display.value, same(document));
    expect(surface.session.caretOffset, caret);
    expect(tester.element(title), same(titleElement));
    expect(tester.state<ScrollableState>(scrollable).position, same(position));
    expect(tester.testTextInput.isVisible, isFalse);
    expect(panel, findsNothing);
    final bottom = tester.getBottomLeft(viewport);

    await tester.pump(const Duration(microseconds: 8333));
    expect(panel, findsOneWidget);
    expect(tester.getBottomLeft(viewport), bottom);
    tester.view.resetViewInsets();
    await tester.pump();

    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.element(title), same(titleElement));
    expect(tester.state<ScrollableState>(scrollable).position, same(position));
    expect(editor.document, same(document));
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets(
    'voice writes into the active block and a composing edit takes over',
    (tester) async {
      final speech = installVoiceFixture();
      final editor = await _open(tester, 99997);
      await tester.enterText(_fields, '结构\n前后');
      await tester.pumpAndSettle();
      final active = editor.activeParagraph;
      final controller = active.editingController;

      final voice = find.byType(VoiceBar);
      final tools = find.byType(ComposerToolStrip);
      expect(tester.getCenter(voice).dx, tester.getCenter(tools).dx);
      final dictation = tester.widget<VoiceBar>(voice).controller;
      await tester.tap(_fields.first);
      await tester.pump();
      expect(dictation.editor, isNot(same(controller)));
      await tester.tap(_fields.last);
      await tester.pump();
      expect(dictation.editor, same(controller));
      controller.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump();

      final ime = tester.testTextInput;
      ime.log.clear();
      await tester.tap(voice);
      await tester.pump();
      expect(dictation.value.phase, DictationPhase.locked);
      expect(dictation.editorLocked, isTrue);
      expect(tester.widget<TextField>(_fields.last).readOnly, isFalse);
      speech.emitText(const SpeechText(finalized: '定稿', interim: '听写'));
      await tester.pump(const Duration(milliseconds: 300));
      final blocks = editor.document.blocks.cast<ParagraphBlock>();
      expect(blocks.map((block) => block.text), ['结构', '前定稿听写后']);
      expect(dictation.value.insertedRange, const TextRange(start: 2, end: 6));

      const edit = TextEditingValue(
        text: '\u200B前定稿听写ni后',
        selection: TextSelection.collapsed(offset: 8),
        composing: TextRange(start: 6, end: 8),
      );
      ime.updateEditingValue(edit);
      await tester.pumpAndSettle();
      expect(controller.value, edit);
      expect(dictation.value.phase, DictationPhase.idle);
      expect(dictation.editorLocked, isFalse);
      expect(dictation.canUndo, isFalse);
      expect(speech.isActive, isFalse);
      expect(ime.isVisible, isTrue);
      expect(
        _imeCalls(tester),
        isNot(contains(anyOf('TextInput.hide', 'TextInput.clearClient'))),
      );
    },
  );
}
