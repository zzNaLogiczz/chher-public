import 'dart:io';

import 'package:chh_app/data/smiley_store.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/voice/fake_speech_engine.dart';
import 'package:chh_app/voice/speech_engine.dart';
import 'package:chh_app/widgets/composer/dictation_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _prefix = '\u200B';
const _initial = EditorDocument([ParagraphBlock()]);

Future<BlockEditorController> _open(
  WidgetTester tester, {
  EditorDocument document = _initial,
  SmileyCatalog? catalog,
}) async {
  final controller = BlockEditorController(document)..catalog = catalog;
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: CustomScrollView(slivers: [BlockEditor(controller: controller)]),
      ),
    ),
  );
  await tester.showKeyboard(find.byType(EditableText).first);
  await tester.pump();
  return controller;
}

Future<void> _edit(
  WidgetTester tester,
  String text, {
  int? caret,
  TextRange composing = TextRange.empty,
}) async {
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret ?? text.length),
      composing: composing,
    ),
  );
  await tester.pump();
}

Iterable<ParagraphBlock> _paragraphs(BlockEditorController editor) =>
    editor.document.blocks.whereType<ParagraphBlock>();

void _expectInputKept(WidgetTester tester) {
  final input = tester.testTextInput;
  expect(input.isVisible, isTrue);
  expect(input.hasAnyClients, isTrue);
  expect(input.log.map((it) => it.method), isNot(contains('TextInput.hide')));
  expect(
    input.log.map((it) => it.method),
    isNot(contains('TextInput.clearClient')),
  );
  expect(
    input.log.map((it) => it.method),
    isNot(contains('TextInput.setClient')),
  );
}

void main() {
  test('photo insertion groups consecutive stills around a GIF', () {
    final editor = BlockEditorController(_initial);
    addTearDown(editor.dispose);
    final photos = List.generate(6, EditorPhoto.new);
    final inserted = editor.insertPhotosAfter(
      0,
      photos,
      isGif: (photo) => photo.id == 2 || photo.id == 5,
    );

    expect(inserted.map((group) => group.photos.map((photo) => photo.id)), [
      [0, 1],
      [2],
      [3, 4],
      [5],
    ]);
    expect(
      inserted.map((group) => group.layout),
      everyElement(ImageLayout.sequential),
    );
  });

  test('deletion undo preserves edits made after removing a group member', () {
    const group = ImageBlock(
      photos: [EditorPhoto(1), EditorPhoto(2)],
      layout: ImageLayout.sideBySide,
    );
    final editor = BlockEditorController(
      const EditorDocument([ParagraphBlock(), group, ParagraphBlock()]),
    );
    addTearDown(editor.dispose);
    final undo = editor.deleteObject(group, member: group.photos.first)!;
    final remaining = editor.document.blocks.whereType<ImageBlock>().single;
    expect(remaining.layout, ImageLayout.sequential);
    editor.replaceImage(remaining, remaining.copyWith(caption: '新说明'));

    undo();
    final restored = editor.document.blocks.whereType<ImageBlock>().single;
    expect(restored.photos, group.photos);
    expect(restored.layout, ImageLayout.sideBySide);
    expect(restored.caption, '新说明');
  });

  test('each divider can be moved, deleted and restored independently', () {
    final editor = BlockEditorController(
      const EditorDocument([
        ParagraphBlock(text: '第一段'),
        DividerBlock(),
        ParagraphBlock(text: '第二段'),
        DividerBlock(),
        ParagraphBlock(text: '第三段'),
      ]),
    );
    addTearDown(editor.dispose);
    final dividers = editor.document.blocks.whereType<DividerBlock>().toList();
    expect(dividers.first, isNot(same(dividers.last)));

    editor.moveObject(dividers.last, 0);
    expect(editor.document.blocks.first, same(dividers.last));
    final undo = editor.deleteObject(dividers.first)!;
    final original = editor.activeParagraph.block;
    editor.commitFormatting(
      editor.activeBlockIndex,
      original.copyWith(type: ParagraphType.quote),
      insertDivider: false,
    );
    undo();

    expect(editor.document.blocks.first, same(dividers.last));
    expect(editor.document.blocks[2], same(dividers.first));
    expect(editor.activeParagraph.block.type, ParagraphType.quote);
  });

  testWidgets('IME keeps n → ni → 你 composition and committed text', (
    tester,
  ) async {
    final editor = await _open(
      tester,
      document: const EditorDocument([ParagraphBlock(text: '前后')]),
    );
    final text = editor.activeParagraph.editingController;
    tester.testTextInput.log.clear();

    await _edit(
      tester,
      '$_prefix前n后',
      caret: 3,
      composing: const TextRange(start: 2, end: 3),
    );
    expect(text.value.composing, const TextRange(start: 2, end: 3));
    expect(text.text, '$_prefix前n后');
    await _edit(
      tester,
      '$_prefix前ni后',
      caret: 4,
      composing: const TextRange(start: 2, end: 4),
    );
    expect(text.value.composing, const TextRange(start: 2, end: 4));
    expect(text.text, '$_prefix前ni后');
    await _edit(tester, '$_prefix前你后', caret: 3);
    expect(text.value.composing, TextRange.empty);
    expect(_paragraphs(editor).single.text, '前你后');
    expect(text.selection.extentOffset, 3);
    _expectInputKept(tester);
  });

  testWidgets('return and software deletion of U+200B keep the input client', (
    tester,
  ) async {
    final editor = await _open(
      tester,
      document: const EditorDocument([ParagraphBlock(text: '前后')]),
    );
    final paragraph = editor.activeParagraph;
    final editable = paragraph.editable;
    final input = tester.testTextInput;
    input.log.clear();
    await _edit(tester, '$_prefix前\n后', caret: 3);
    await input.receiveAction(TextInputAction.newline);
    await tester.pump();

    expect(_paragraphs(editor).map((p) => p.text), ['前', '后']);
    expect(find.byType(EditableText), findsNWidgets(2));
    expect(editor.activeParagraph, same(paragraph));
    expect(paragraph.editable, same(editable));
    expect(paragraph.editingController.selection.extentOffset, 1);
    expect(paragraph.focusNode.hasFocus, isTrue);
    _expectInputKept(tester);

    // Android deleteSurroundingText can send only this invisible-character edit.
    await _edit(tester, '后', caret: 0);
    expect(_paragraphs(editor).single.text, '前后');
    expect(find.byType(EditableText), findsOneWidget);
    expect(paragraph.editable, same(editable));
    expect(paragraph.editingController.text, '$_prefix前后');
    expect(paragraph.editingController.selection.extentOffset, 2);
    _expectInputKept(tester);
  });

  testWidgets('backspace merges empty blocks and stops at the document start', (
    tester,
  ) async {
    final editor = await _open(
      tester,
      document: const EditorDocument([ParagraphBlock(text: '内容')]),
    );
    final input = tester.testTextInput;
    input.log.clear();
    await _edit(tester, '$_prefix内容\n');
    expect(_paragraphs(editor).map((p) => p.text), ['内容', '']);
    await _edit(tester, '', caret: 0);
    expect(_paragraphs(editor).single.text, '内容');
    await _edit(tester, '$_prefix内容', caret: 0);
    expect(editor.activeParagraph.editingController.selection.extentOffset, 1);
    await _edit(tester, '内容', caret: 0);
    expect(_paragraphs(editor).single.text, '内容');
    expect(editor.activeParagraph.editingController.selection.extentOffset, 1);
    _expectInputKept(tester);
  });

  testWidgets(
    'a 60-paragraph paste reveals the caret and keeps the IME client',
    (tester) async {
      final editor = await _open(tester);
      final paragraph = editor.activeParagraph;
      final editable = paragraph.editable!;
      final input = tester.testTextInput;
      input.log.clear();

      final lines = List.generate(60, (index) => '第 $index 段');
      await _edit(tester, _prefix + lines.join('\n'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(_paragraphs(editor).map((block) => block.text), lines);
      expect(editor.activeBlockIndex, 59);
      expect(editor.caretOffset, lines.last.length);
      expect(paragraph.editable, same(editable));
      expect(paragraph.focusNode.hasFocus, isTrue);
      final viewport = tester.getRect(find.byType(CustomScrollView));
      final render = editable.renderEditable;
      final caret = render.localToGlobal(
        render
            .getLocalRectForCaret(paragraph.editingController.selection.extent)
            .center,
      );
      expect(viewport.contains(caret), isTrue);
      expect(find.byType(EditableText).evaluate(), hasLength(lessThan(40)));
      _expectInputKept(tester);

      await _edit(tester, '$_prefix${lines.last}续');
      expect(_paragraphs(editor).last.text, '${lines.last}续');
      _expectInputKept(tester);
    },
  );

  testWidgets(
    'splitting a focused paragraph above the cache reveals its caret',
    (tester) async {
      final editor = await _open(
        tester,
        document: EditorDocument([
          const ParagraphBlock(text: '前后'),
          for (var index = 1; index < 120; index++)
            ParagraphBlock(text: '第 $index 段'),
        ]),
      );
      final paragraph = editor.activeParagraph;
      final editable = paragraph.editable!;
      final view = find.byType(CustomScrollView);
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(of: view, matching: find.byType(Scrollable)).first,
          )
          .position;
      scroll.jumpTo(1600);
      await tester.pumpAndSettle();
      expect(paragraph.focusNode.hasFocus, isTrue);
      expect(paragraph.editable, same(editable));
      tester.testTextInput.log.clear();

      await _edit(tester, '$_prefix前\n后', caret: 3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_paragraphs(editor).take(2).map((block) => block.text), [
        '前',
        '后',
      ]);
      expect(editor.activeParagraph, same(paragraph));
      expect(paragraph.editable, same(editable));
      expect(scroll.pixels, lessThan(100));
      _expectInputKept(tester);
    },
  );

  const shortcuts = {
    '# ': ParagraphType.largeHeading,
    '## ': ParagraphType.smallHeading,
    '- ': ParagraphType.unorderedList,
    '* ': ParagraphType.unorderedList,
    '1. ': ParagraphType.orderedList,
    '> ': ParagraphType.quote,
  };
  for (final MapEntry(key: marker, value: type) in shortcuts.entries) {
    testWidgets('shortcut "$marker" applies $type and can undo format', (
      tester,
    ) async {
      final editor = await _open(tester);
      final input = tester.testTextInput;
      input.log.clear();
      await _edit(tester, _prefix + marker.trimRight());
      expect(_paragraphs(editor).single.type, ParagraphType.body);
      await _edit(tester, _prefix + marker);
      expect(_paragraphs(editor).single.type, type);
      expect(_paragraphs(editor).single.text, isEmpty);
      final undo = find.text('撤销格式');
      expect(undo, findsOneWidget);
      await _edit(tester, '$_prefix后续文字');
      await tester.tap(undo);
      await tester.pump();
      expect(_paragraphs(editor).single.type, ParagraphType.body);
      expect(_paragraphs(editor).single.text, '$marker后续文字');
      expect(undo, findsNothing);
      _expectInputKept(tester);
    });
  }

  testWidgets(
    'divider shortcut keeps a writable paragraph and expires after 3s',
    (tester) async {
      final editor = await _open(tester);
      tester.testTextInput.log.clear();
      await _edit(tester, '$_prefix---');
      expect(editor.document.blocks, [
        isA<DividerBlock>(),
        isA<ParagraphBlock>(),
      ]);
      expect(editor.activeParagraph.block.text, isEmpty);
      final undo = find.text('撤销格式');
      await tester.tap(undo);
      await tester.pump();
      expect(_paragraphs(editor).single.text, '---');
      expect(editor.document.blocks, hasLength(1));
      await _edit(tester, '$_prefix--');
      await _edit(tester, '$_prefix---');
      await tester.pump(const Duration(milliseconds: 2999));
      expect(undo, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(undo, findsNothing);
      _expectInputKept(tester);
    },
  );

  testWidgets('software backspace removes a complete forum smiley', (
    tester,
  ) async {
    final catalog = SmileyCatalog.parse(
      File('test/fixtures/common_smilies_var.js').readAsStringSync(),
      siteBase: Uri.parse('http://127.0.0.1:8090'),
    );
    final editor = await _open(tester, catalog: catalog);
    final field = editor.activeParagraph.editingController;
    await _edit(tester, '$_prefix正文{:2_25:}');
    expect(editor.activeParagraph.block.text, '正文{:2_25:}');
    await _edit(tester, '$_prefix正文{:2_25:');
    expect(editor.activeParagraph.block.text, '正文');
    expect(field.text, '$_prefix正文');
    expect(field.selection.extentOffset, 3);
  });

  testWidgets('stock selection clamps at the sentinel and copies plain text', (
    tester,
  ) async {
    final editor = await _open(
      tester,
      document: const EditorDocument([ParagraphBlock(text: '可复制')]),
    );
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final paragraph = editor.activeParagraph;
    final editable = paragraph.editable!;
    editable.selectAll(SelectionChangedCause.keyboard);
    expect(paragraph.editingController.selection.start, 1);
    editable.copySelection(SelectionChangedCause.keyboard);
    await tester.pump();
    expect(clipboard, ['可复制']);
  });

  testWidgets(
    'changing paragraph type and alignment preserves selection and IME',
    (tester) async {
      final editor = await _open(
        tester,
        document: const EditorDocument([ParagraphBlock(text: '居中')]),
      );
      final paragraph = editor.activeParagraph;
      final controller = paragraph.editingController;
      controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      await tester.pump();
      tester.testTextInput.log.clear();
      for (final type in ParagraphType.values) {
        editor.setParagraphType(type);
        await tester.pump();
        expect(paragraph.block.type, type);
        expect(
          controller.selection,
          const TextSelection(baseOffset: 1, extentOffset: 3),
        );
        _expectInputKept(tester);
      }
      editor.setAlignment(ParagraphAlignment.center);
      await tester.pump();
      expect(paragraph.editable!.widget.textAlign, TextAlign.center);
      _expectInputKept(tester);
    },
  );

  testWidgets('lazy document keeps the active editor available offscreen', (
    tester,
  ) async {
    final editor = await _open(
      tester,
      document: EditorDocument([
        for (var index = 0; index < 600; index++)
          ParagraphBlock(text: '第 $index 段'),
      ]),
    );
    expect(_paragraphs(editor), hasLength(600));
    expect(find.byType(EditableText).evaluate().length, lessThan(40));

    final paragraph = editor.activeParagraph;
    final editable = paragraph.editable;
    paragraph.focusNode.unfocus();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(paragraph.editable, same(editable));
    expect(find.byType(EditableText).evaluate().length, lessThan(40));
    editor.restoreKeyboard();
    await tester.pumpAndSettle();
    expect(paragraph.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets(
    'switching paragraphs retargets dictation and accepts composing',
    (tester) async {
      final editor = BlockEditorController(
        const EditorDocument([
          ParagraphBlock(text: '前'),
          ParagraphBlock(text: '后'),
        ]),
      );
      final engine = FakeSpeechEngine();
      final dictation = DictationController(
        editor: editor.activeParagraph.editingController,
        createEngine: () => engine,
      );
      void retarget() {
        dictation.retarget(editor.activeParagraph.editingController);
      }

      editor.addListener(retarget);
      addTearDown(() {
        editor.removeListener(retarget);
        dictation.dispose();
        editor.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: CustomScrollView(
              slivers: [BlockEditor(controller: editor, dictation: dictation)],
            ),
          ),
        ),
      );
      final fields = find.byType(EditableText);
      await tester.showKeyboard(fields.first);
      dictation.start();
      await tester.pump();
      engine.emitText(const SpeechText(finalized: '', interim: '听写'));
      await tester.pump();
      expect(dictation.editorLocked, isTrue);
      expect(_paragraphs(editor).first.text, '前听写');
      tester.testTextInput.log.clear();

      await tester.tap(fields.last);
      await tester.pump();
      expect(dictation.editorLocked, isFalse);
      expect(dictation.editor, same(editor.activeParagraph.editingController));
      expect(engine.isActive, isFalse);
      await _edit(
        tester,
        '$_prefix后n',
        composing: const TextRange(start: 2, end: 3),
      );
      await _edit(
        tester,
        '$_prefix后ni',
        composing: const TextRange(start: 2, end: 4),
      );
      await _edit(tester, '$_prefix后你');
      expect(_paragraphs(editor).map((p) => p.text), ['前听写', '后你']);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        isNot(contains('TextInput.hide')),
      );
    },
  );
}
