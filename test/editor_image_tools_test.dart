import 'dart:ui' as ui;

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_block.dart';
import 'package:chh_app/editor/editor_image_tools.dart';
import 'package:chh_app/editor/paragraph_type_tool.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  const layoutsByCount = <int, List<(ImageLayout, String)>>{
    2: [(ImageLayout.sideBySide, '左右'), (ImageLayout.stacked, '上下')],
    3: [(ImageLayout.triptych, '三联'), (ImageLayout.oneLargeTwoSmall, '一大两小')],
    4: [(ImageLayout.gridFour, '田字'), (ImageLayout.oneLargeThreeSmall, '一大三小')],
    5: [(ImageLayout.grid, '宫格'), (ImageLayout.oneLargeFourSmall, '一大四小')],
  };
  for (var count = 2; count <= 10; count++) {
    testWidgets('opens and switches the layout choices for $count photos', (
      tester,
    ) async {
      var block = ImageBlock(
        photos: [for (var i = 0; i < count; i++) EditorPhoto(i)],
      );
      final choices = [
        (ImageLayout.sequential, '逐张'),
        ...layoutsByCount[count] ?? [(ImageLayout.grid, '宫格')],
        (ImageLayout.originalRatio, '原比例'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 411,
                child: StatefulBuilder(
                  builder: (context, setState) => SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 100),
                      child: EditorImageView(
                        block: block,
                        source: (_) => null,
                        intrinsicSize: (photo) => photo.id.isEven
                            ? const Size(4, 3)
                            : const Size(3, 4),
                        items: const {},
                        enabled: true,
                        onLayoutChanged: (layout) => setState(
                          () => block = block.copyWith(layout: layout),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final tag = _key('editor-image-layout-tag-0');
      await tester.tap(tag);
      await tester.pumpAndSettle();
      for (final layout in ImageLayout.values) {
        expect(
          _key('image-layout-${layout.name}'),
          choices.any((choice) => choice.$1 == layout)
              ? findsOneWidget
              : findsNothing,
        );
      }
      var previousX = double.negativeInfinity;
      for (final (layout, label) in choices) {
        final option = _key('image-layout-${layout.name}');
        expect(
          find.descendant(of: option, matching: find.text(label)),
          findsOneWidget,
        );
        final x = tester.getCenter(option).dx;
        expect(x, greaterThan(previousX));
        previousX = x;
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(block.layout, layout);
        expect(option, findsOneWidget);
      }
      await tester.tapAt(const Offset(3, 150));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: tag, matching: find.text('原比例')),
        findsOneWidget,
      );
    });
  }

  testWidgets('original ratio preview reflows after a crop', (tester) async {
    Widget preview(Rect? crop) => MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: EditorImageView(
              block: ImageBlock(
                photos: [
                  EditorPhoto(0, crop: crop),
                  const EditorPhoto(1),
                ],
                layout: ImageLayout.originalRatio,
              ),
              source: (_) => null,
              intrinsicSize: (_) => const Size(1600, 1000),
              items: const {},
            ),
          ),
        ),
      ),
    );
    final first = _key('editor-image-photo-0');
    final second = _key('editor-image-photo-1');
    await tester.pumpWidget(preview(null));
    expect(tester.getSize(first).aspectRatio, closeTo(1.6, 1e-9));
    final originalHeight = tester.getSize(second).height;
    await tester.pumpWidget(preview(const Rect.fromLTWH(0, 0, .5, 1)));
    expect(tester.getSize(first).aspectRatio, closeTo(.8, 1e-9));
    expect(tester.getSize(second).height, greaterThan(originalHeight));
    expect(
      tester.getRect(second).left - tester.getRect(first).right,
      closeTo(4.5, 1e-9),
    );
  });

  testWidgets('Aa opens a persistent drawer with the writing keyboard up', (
    tester,
  ) async {
    final types = <ParagraphType>[];
    var enteredFormatting = 0;
    var learned = 0;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(focusNode: focus),
                const Spacer(),
                TextFieldTapRegion(
                  child: ParagraphTypeTool(
                    type: ParagraphType.body,
                    enabled: true,
                    onTypeSelected: types.add,
                    onTap: () => enteredFormatting++,
                    onDrawerOpenedByPress: () => learned++,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byType(TextField));
    expect(tester.testTextInput.isVisible, isTrue);
    final aa = find.text('Aa');
    final gesture = await tester.startGesture(tester.getCenter(aa));
    await tester.pump(const Duration(milliseconds: 420));
    await gesture.up();
    await tester.pumpAndSettle();
    final quote = _key('paragraph-type-quote');
    expect(quote, findsOneWidget);
    expect(focus.hasFocus, isTrue);
    expect(learned, 1);
    expect(enteredFormatting, 0);
    await tester.tap(quote);
    await tester.pumpAndSettle();
    expect(types, [ParagraphType.quote]);
    expect(quote, findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(aa, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(quote, findsNothing);
    expect(enteredFormatting, 0);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(aa);
    expect(enteredFormatting, 1);
  });

  testWidgets('caption edits in place and completes with the keyboard action', (
    tester,
  ) async {
    final changes = <String>[];
    var completed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: EditorImageCaptionField(
            caption: '桌面',
            onChanged: changes.add,
            onDone: () => completed++,
          ),
        ),
      ),
    );
    expect(find.text('桌面'), findsOneWidget);
    await tester.enterText(_key('image-caption-field'), '装机后的桌面');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(changes, ['装机后的桌面']);
    expect(completed, 1);
  });

  testWidgets(
    'crop ratio and dragging a corner return bounded normalized coordinates',
    (tester) async {
      final provider = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(120, 60);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        return MemoryImage(bytes!.buffer.asUint8List());
      }))!;
      Rect? result;
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Builder(
            builder: (context) {
              page = context;
              return Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await showEditorImageCrop(
                      context,
                      image: provider,
                    );
                  },
                  child: const Text('打开'),
                ),
              );
            },
          ),
        ),
      );
      await tester.runAsync(() => precacheImage(provider, page));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      for (final choice in ['原比例', '1:1', '4:3', '3:4', '16:9']) {
        expect(find.text(choice), findsOneWidget);
      }
      await tester.tap(find.text('1:1'));
      await tester.pump();
      final opposite = tester.getCenter(_key('image-crop-corner-0'));
      final corner = tester.getCenter(_key('image-crop-corner-3'));
      final gesture = await tester.startGesture(corner);
      await gesture.moveBy(const Offset(-24, -24));
      await tester.pump();
      await gesture.moveBy(const Offset(-30, -30));
      await gesture.up();
      await tester.pump();
      expect(tester.getCenter(_key('image-crop-corner-0')), opposite);
      expect(
        (tester.getCenter(_key('image-crop-corner-3')) - corner).distance,
        greaterThan(30),
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.left, closeTo(.25, 1e-9));
      expect(result!.top, closeTo(0, 1e-9));
      expect(result!.width * 2, closeTo(result!.height, 1e-9));
      expect(result!.height, lessThan(1));
    },
  );
}
