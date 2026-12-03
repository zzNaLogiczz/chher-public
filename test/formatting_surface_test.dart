import 'dart:ui' show PointerDeviceKind;

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/formatting_panel.dart';
import 'package:chh_app/editor/formatting_session.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _text = '装机显卡风扇。华硕散热片';
const _style = TextStyle(fontSize: 16, height: 1.75);
const _lens = ValueKey('format-magnifier');

Finder _key(String name) => find.byKey(ValueKey(name));

Future<FormattingSession> _open(
  WidgetTester tester, {
  int caretOffset = 0,
  List<EditorBlock> blocks = const [
    ParagraphBlock(text: _text),
    ParagraphBlock(text: '新的段落板卡'),
  ],
  bool reduceMotion = true,
  FormattingTutorial? tutorial,
  NotificationListenerCallback<ScrollNotification>? onScroll,
  VoidCallback? onEndTap,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 720);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  if (tutorial == null) {
    tutorial = FormattingTutorial(directory: () async => null)
      ..markSelectionLearned();
    addTearDown(tutorial.dispose);
  }
  await tutorial.load();
  var document = EditorDocument(blocks);
  final session = FormattingSession(
    document: document,
    activeIndex: 0,
    caretOffset: caretOffset,
    tutorial: tutorial,
    onCommit: (index, block, {required insertDivider}) {
      final next = List.of(document.blocks)..[index] = block;
      if (insertDivider) next.insert(index + 1, const DividerBlock());
      return document = EditorDocument(next);
    },
  );
  final surfaceKey = GlobalKey<State<FormattingSurface>>();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: onScroll,
                child: FormattingSurface.withGripTargets(
                  surfaceKey: surfaceKey,
                  child: CustomScrollView(
                    slivers: [
                      const SliverToBoxAdapter(child: SizedBox(height: 144)),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: FormattingSurface(
                          key: surfaceKey,
                          session: session,
                          style: _style,
                          onEndTap: onEndTap,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            FormattingPanel(session: session, enabled: true),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  addTearDown(session.dispose);
  return session;
}

Rect _glyph(WidgetTester tester, int offset, {int block = 0}) {
  final paragraph = _key('format-paragraph-$block');
  final rect = tester.getRect(paragraph);
  final context = tester.element(paragraph);
  final surface = tester.widget<FormattingSurface>(
    find.byType(FormattingSurface),
  );
  final text =
      (surface.session.display.value.blocks[block] as ParagraphBlock).text;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(_style),
    ),
    textDirection: TextDirection.ltr,
  )..layout(minWidth: rect.width, maxWidth: rect.width);
  final box = painter
      .getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + 1),
      )
      .single
      .toRect();
  final line = painter.computeLineMetrics().firstWhere(
    (line) => box.center.dy <= line.baseline + line.descent,
  );
  painter.dispose();
  return Rect.fromLTRB(
    box.left,
    line.baseline - line.ascent,
    box.right,
    line.baseline + line.descent,
  ).shift(rect.topLeft);
}

Offset _character(WidgetTester tester, int offset, {int block = 0}) =>
    _glyph(tester, offset, block: block).center + const Offset(0, 5);

Future<void> _select(WidgetTester tester, int from, int to) async {
  final pointer = await tester.startGesture(_character(tester, from));
  await pointer.moveTo(_character(tester, to));
  await pointer.up();
  await tester.pump();
}

ScrollPosition _scroll(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position;

void main() {
  testWidgets('tap places caret before a glyph and after the last glyph', (
    tester,
  ) async {
    final session = await _open(tester, caretOffset: 4);
    expect(session.caretOffset, 4);
    expect(session.selection, isNull);
    final box = _glyph(tester, 2);
    await tester.tapAt(Offset(box.right - 1, box.center.dy + 5));
    await tester.pump();
    expect(session.caretOffset, 2);
    final row = tester.getRect(_key('format-paragraph-0'));
    await tester.tapAt(Offset(row.right - 2, box.center.dy + 5));
    await tester.pump();
    expect(session.caretOffset, _text.length);

    await _select(tester, 2, 5);
    await tester.tapAt(_character(tester, 9));
    await tester.pump();
    expect(session.selection, isNull);
    expect(session.caretOffset, 9);
  });

  testWidgets('touch hit point is raised five pixels compared with a mouse', (
    tester,
  ) async {
    final session = await _open(tester);
    final glyph = _glyph(tester, 2);
    final point = Offset(glyph.center.dx, glyph.bottom + 3);
    await tester.tapAt(point);
    await tester.pump();
    expect(session.activeIndex, 0);
    expect(session.caretOffset, 2);

    final mouse = await tester.startGesture(
      point,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.up();
    await tester.pump();
    expect(session.activeIndex, 1);
    expect(session.caretOffset, 2);
  });

  testWidgets(
    'horizontal selection includes both glyphs and ticks once per change',
    (tester) async {
      final session = await _open(tester);
      final haptics = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final point = _character(tester, 2);
      final pointer = await tester.startGesture(point);
      await pointer.moveBy(const Offset(7, 0));
      await tester.pump();
      expect(session.selection, isNull);
      await pointer.moveTo(_character(tester, 4));
      await tester.pump();
      expect(session.selectedText, _text.substring(2, 5));
      expect(find.text('已选 3 字'), findsOneWidget);
      expect(find.text('选整句'), findsNothing);
      expect(find.byKey(_lens), findsOneWidget);
      await pointer.moveTo(_character(tester, 5));
      await pointer.moveBy(const Offset(2, 0));
      await tester.pump();
      expect(session.selectedText, _text.substring(2, 6));
      expect(haptics, List.filled(2, 'HapticFeedbackType.selectionClick'));
      await pointer.up();
      await tester.pump();
      expect(session.isDragging, isFalse);
      expect(session.selectedText, _text.substring(2, 6));
    },
  );

  testWidgets('vertical drag scrolls without selecting', (tester) async {
    final session = await _open(
      tester,
      blocks: List.filled(28, const ParagraphBlock(text: _text)),
    );
    final pointer = await tester.startGesture(_character(tester, 0));
    for (var i = 0; i < 3; i++) {
      await pointer.moveBy(const Offset(0, -26));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_scroll(tester).pixels, greaterThan(0));
    expect(session.selection, isNull);
    expect(find.byKey(_lens), findsNothing);
    await pointer.up();
  });

  testWidgets(
    '400ms hold selects one glyph and drags through wrapped lines and paragraphs',
    (tester) async {
      final first = List.filled(4, _text).join();
      const second = '新的段落板卡';
      final session = await _open(
        tester,
        blocks: [
          ParagraphBlock(text: first),
          const ParagraphBlock(text: second),
        ],
      );
      final finger = await tester.startGesture(_character(tester, 2));
      await tester.pump(const Duration(milliseconds: 399));
      expect(session.selection, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(session.selectedText, first[2]);
      expect(find.byKey(_lens), findsOneWidget);

      await finger.moveTo(_character(tester, 28));
      await tester.pump(const Duration(milliseconds: 16));
      expect(session.selectedText, first.substring(2, 29));
      await finger.moveTo(_character(tester, 3, block: 1));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        session.selectedText,
        '${first.substring(2)}\n${second.substring(0, 4)}',
      );
      await finger.up();
      await tester.pump();
      expect(session.isDragging, isFalse);
    },
  );

  testWidgets(
    'both grips follow the displacement and a quick stationary grip taps the body',
    (tester) async {
      final session = await _open(tester);
      await _select(tester, 2, 5);
      final first = _glyph(tester, 2);
      final startGrip = Offset(first.left + 20, first.center.dy + 5);
      final start = await tester.startGesture(startGrip);
      await start.moveBy(const Offset(0, -5));
      await tester.pump();
      expect(find.byKey(_lens), findsOneWidget);
      expect(session.selectedText, _text.substring(2, 6));
      await start.moveBy(Offset(_glyph(tester, 0).center.dx - first.left, 0));
      await start.up();
      await tester.pump();
      expect(session.selectedText, _text.substring(0, 6));
      expect(session.selection!.edge, FormattingEdge.start);

      final last = _glyph(tester, 5);
      final endGrip = Offset(last.right - 20, last.center.dy + 5);
      final end = await tester.startGesture(endGrip);
      await end.moveBy(const Offset(0, 5));
      await tester.pump();
      expect(session.selectedText, _text.substring(0, 6));
      await end.moveBy(Offset(_glyph(tester, 7).center.dx - last.right, 0));
      await end.up();
      await tester.pump();
      expect(session.selectedText, _text.substring(0, 8));
      expect(session.selection!.edge, FormattingEdge.end);

      final quiet = await tester.startGesture(_character(tester, 7));
      await tester.pump(const Duration(milliseconds: 300));
      await quiet.up(timeStamp: const Duration(milliseconds: 300));
      await tester.pump();
      expect(session.selectedText, _text.substring(0, 8));
      await tester.tapAt(_character(tester, 7));
      await tester.pump();
      expect(session.selection, isNull);
      expect(session.caretOffset, 7);
    },
  );

  testWidgets('both grips capture touches beyond the paragraph hit bounds', (
    tester,
  ) async {
    var endTaps = 0;
    final session = await _open(
      tester,
      blocks: const [ParagraphBlock(text: _text)],
      onEndTap: () => endTaps++,
    );
    await _select(tester, 2, 5);
    final first = _glyph(tester, 2);
    final last = _glyph(tester, 5);
    final outside = await tester.startGesture(
      Offset(first.left - 23, first.top - 23),
    );
    await outside.moveBy(const Offset(12, 0));
    await outside.up();
    await tester.pump();
    expect(session.selectedText, _text.substring(2, 6));

    final start = await tester.startGesture(
      Offset(first.left + 20, first.top - 23),
    );
    await start.moveBy(const Offset(0, 5));
    await tester.pump();
    expect(find.byKey(_lens), findsOneWidget);
    expect(session.selectedText, _text.substring(2, 6));
    await start.moveBy(Offset(_glyph(tester, 0).center.dx - first.left, 0));
    await start.up();
    await tester.pump();
    expect(session.selectedText, _text.substring(0, 6));
    expect(session.selection!.edge, FormattingEdge.start);

    final end = await tester.startGesture(
      Offset(last.right - 20, last.bottom + 23),
    );
    await end.moveBy(const Offset(0, -5));
    await tester.pump();
    expect(find.byKey(_lens), findsOneWidget);
    expect(session.selectedText, _text.substring(0, 6));
    await end.moveBy(Offset(_glyph(tester, 7).center.dx - last.right, 0));
    await end.up();
    await tester.pump();
    expect(session.selectedText, _text.substring(0, 8));
    expect(session.selection!.edge, FormattingEdge.end);

    final trailing = _glyph(tester, 7);
    await tester.tapAt(Offset(trailing.right, trailing.bottom + 8));
    await tester.pump();
    expect(endTaps, 1);
  });

  testWidgets('an empty tail after an object invokes the document end tap', (
    tester,
  ) async {
    var endTaps = 0;
    await _open(
      tester,
      blocks: const [
        ParagraphBlock(text: _text),
        DividerBlock(),
        ParagraphBlock(),
      ],
      onEndTap: () => endTaps++,
    );
    await tester.tapAt(tester.getRect(_key('format-paragraph-2')).center);
    await tester.pump();
    expect(endTaps, 1);
  });

  testWidgets(
    'line remains sticky until the finger leaves its glyph frame by 10',
    (tester) async {
      final first = List.filled(4, _text).join();
      final session = await _open(
        tester,
        blocks: [ParagraphBlock(text: first)],
      );
      final line1 = _glyph(tester, 4);
      final line2 = _glyph(tester, 28);
      expect(line2.top, greaterThan(line1.top));
      final drag = await tester.startGesture(_character(tester, 0));
      await drag.moveTo(_character(tester, 4));
      final x = line2.center.dx;
      await drag.moveTo(Offset(x, line1.bottom + 9 + 5));
      await tester.pump();
      expect(session.selection!.end.offset, lessThan(29));
      await drag.moveTo(Offset(x, line1.bottom + 11 + 5));
      await tester.pump();
      expect(session.selection!.end.offset, 29);
      await drag.up();
    },
  );

  testWidgets('release jitter retreats to the endpoint before the last 80ms', (
    tester,
  ) async {
    final session = await _open(tester);
    final boundary = _glyph(tester, 5).left;
    final dy = _character(tester, 5).dy;
    final drag = await tester.startGesture(_character(tester, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await drag.moveTo(
      Offset(boundary - 2, dy),
      timeStamp: const Duration(milliseconds: 100),
    );
    expect(session.selectedText, _text.substring(0, 5));
    await tester.pump(const Duration(milliseconds: 70));
    await drag.moveTo(
      Offset(boundary + 2, dy),
      timeStamp: const Duration(milliseconds: 170),
    );
    expect(session.selectedText, _text.substring(0, 6));
    await tester.pump(const Duration(milliseconds: 20));
    await drag.up(timeStamp: const Duration(milliseconds: 190));
    await tester.pump();
    expect(session.selectedText, _text.substring(0, 5));
  });

  testWidgets(
    'edge autoscroll extends selection until the finger is released',
    (tester) async {
      final notifications = <ScrollNotification>[];
      final session = await _open(
        tester,
        blocks: List.filled(50, const ParagraphBlock(text: _text)),
        onScroll: (notification) {
          notifications.add(notification);
          return false;
        },
      );
      final drag = await tester.startGesture(_character(tester, 0));
      final across = _character(tester, 6);
      await drag.moveTo(across);
      final rect = tester.getRect(find.byType(CustomScrollView));
      await drag.moveTo(Offset(across.dx, rect.bottom - 4));
      await tester.pump();
      final firstEndpoint = session.selection!.end.index;
      for (var i = 0; i < 96; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_scroll(tester).pixels, greaterThan(550));
      expect(session.selection!.end.index, greaterThan(firstEndpoint));
      expect(notifications.whereType<ScrollStartNotification>(), hasLength(1));
      expect(
        notifications.whereType<ScrollUpdateNotification>(),
        hasLength(greaterThan(1)),
      );
      expect(notifications.whereType<ScrollEndNotification>(), isEmpty);
      await drag.up();
      final offset = _scroll(tester).pixels;
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scroll(tester).pixels, offset);
      expect(notifications.whereType<ScrollEndNotification>(), hasLength(1));
    },
  );

  testWidgets(
    'same-line finger movement does not restart a settled loupe ticker',
    (tester) async {
      await _open(tester);
      final point = _character(tester, 4);
      final drag = await tester.startGesture(_character(tester, 0));
      await drag.moveTo(point);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_key('format-magnifier'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);

      await drag.moveBy(const Offset(1, 0));
      expect(tester.binding.transientCallbackCount, 0);
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    },
  );

  testWidgets(
    'sentence, paragraph, format removal, and close use the model caret',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final session = await _open(
        tester,
        caretOffset: 2,
        blocks: const [
          ParagraphBlock(
            text: _text,
            styles: [InlineStyleRange(8, 11, EditorInlineStyle(bold: true))],
          ),
        ],
      );
      await tester.tap(find.text('选整句'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(session.selectedText, '装机显卡风扇');
      expect(find.text('清除格式'), findsNothing);
      await tester.tap(find.bySemanticsLabel('取消选择'));
      await tester.pump();
      semantics.dispose();
      expect(session.selection, isNull);
      expect(session.caretOffset, 6);
      await tester.tap(find.text('选整段'));
      await tester.pump();
      expect(session.selectedText, _text);
      await tester.tap(find.text('清除格式'));
      await tester.pump();
      expect(session.selectedText, _text);
      expect(session.canClear, isFalse);
      expect(find.text('清除格式'), findsNothing);
      final block = session.display.value.blocks.single as ParagraphBlock;
      expect(block.styles, isEmpty);
    },
  );

  testWidgets(
    'a text tool without selection demos a swipe with no status copy',
    (tester) async {
      final session = await _open(tester, reduceMotion: false);
      final original = session.display.value;
      await tester.tap(_key('format-color'));
      await tester.pump();
      expect(session.swipeDemoActive, isTrue);
      expect(session.display.value, same(original));
      expect(_key('format-swipe-hint'), findsNothing);
      expect(_key('format-press-hint'), findsNothing);
      expect(_key('format-selection-count'), findsNothing);
      await tester.tapAt(_character(tester, 7));
      await tester.pump();
      expect(session.swipeDemoActive, isFalse);
    },
  );

  testWidgets('first entry demos once, then learning removes the swipe hint', (
    tester,
  ) async {
    final tutorial = FormattingTutorial(directory: () async => null);
    addTearDown(tutorial.dispose);
    final first = await _open(tester, tutorial: tutorial, reduceMotion: false);
    expect(find.text('横着划过文字，就能选中'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 899));
    expect(first.swipeDemoActive, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(first.swipeDemoActive, isTrue);
    await tester.pump(const Duration(milliseconds: 2190));
    expect(first.swipeDemoActive, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());

    final reopened = await _open(
      tester,
      tutorial: tutorial,
      reduceMotion: false,
    );
    await tester.pump(const Duration(milliseconds: 901));
    expect(reopened.swipeDemoActive, isFalse);
    final hold = await tester.startGesture(_character(tester, 3));
    await tester.pump(const Duration(milliseconds: 400));
    await hold.up();
    await tester.pump();
    expect(tutorial.selectionLearned, isTrue);
    await tester.tapAt(_character(tester, 9));
    await tester.pump();
    expect(find.text('横着划过文字，就能选中'), findsNothing);
    expect(reopened.swipeDemoActive, isFalse);
  });

  testWidgets(
    'reduced motion keeps the selection and stops its lens fade by 150ms',
    (tester) async {
      final session = await _open(tester);
      final hold = await tester.startGesture(_character(tester, 4));
      await tester.pump(const Duration(milliseconds: 400));
      expect(session.selectedText, _text[4]);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(_lens), findsOneWidget);
      await hold.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.byKey(_lens), findsNothing);
      expect(session.selectedText, _text[4]);
    },
  );

  test('magnifier dimensions, center scaling, and horizontal edge clamps', () {
    const screen = Size(390, 844);
    expect(FormattingMagnifierGeometry.size, const Size(168, 54));
    expect(FormattingMagnifierGeometry.radius, 19);
    expect(FormattingMagnifierGeometry.scale, 1.5);
    final fingerGap = FormattingMagnifierGeometry.bounds(
      const Offset(180, 260),
      screen,
      lineTop: 250,
    );
    expect(fingerGap, const Rect.fromLTWH(96, 166, 168, 54));
    final lineGap = FormattingMagnifierGeometry.bounds(
      const Offset(0, 300),
      screen,
      lineTop: 215,
    );
    expect(lineGap, const Rect.fromLTWH(8, 151, 168, 54));
    final right = FormattingMagnifierGeometry.bounds(
      const Offset(390, 300),
      screen,
      lineTop: 215,
    );
    expect(right.right, 382);
    const focus = Offset(30, 40);
    expect(
      FormattingMagnifierGeometry.paintOrigin(focus) +
          focus * FormattingMagnifierGeometry.scale,
      const Offset(84, 27),
    );
  });
}
