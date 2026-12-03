import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_text_style.dart';
import 'package:chh_app/editor/formatting_panel.dart';
import 'package:chh_app/editor/formatting_session.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _tile(FormatTool tool) => find.byKey(ValueKey('format-${tool.name}'));
Finder _option(FormatChoice choice) =>
    find.byKey(ValueKey('format-choice-${choice.name}'));
Finder _pressHint() => find.byKey(const ValueKey('format-press-hint'));
Finder _drawer() => find.byKey(const ValueKey('editor-drawer'));
Finder _finger() => find.byKey(const ValueKey('drawer-press-demo-finger'));

class _PanelFixture {
  late final FormattingTutorial tutorial;
  late final FormattingSession session;
  late EditorDocument document;
  final choices = <FormatTool, FormatChoice>{};
  int commits = 0;
  int outsideTaps = 0;

  ParagraphBlock get block => document.blocks.single as ParagraphBlock;

  Future<void> mount(
    WidgetTester tester, {
    bool selected = false,
    bool learnedPress = false,
    bool reduceMotion = true,
  }) async {
    tutorial = FormattingTutorial(directory: () async => null);
    tutorial.markSelectionLearned();
    if (learnedPress) tutorial.markPressLearned();
    document = const EditorDocument([ParagraphBlock(text: '显卡，搭配优质风扇。')]);
    session = FormattingSession(
      document: document,
      activeIndex: 0,
      caretOffset: 0,
      tutorial: tutorial,
      onCommit: (index, block, {required insertDivider}) {
        commits++;
        return document = EditorDocument([block]);
      },
    );
    if (selected) session.selectAround(paragraph: false);
    addTearDown(session.dispose);
    addTearDown(tutorial.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => outsideTaps++,
                    child: const SizedBox.expand(),
                  ),
                ),
                FormattingPanel(
                  session: session,
                  enabled: true,
                  rememberedChoices: choices,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _openByHold(WidgetTester tester, FormatTool tool) async {
  final gesture = await tester.startGesture(tester.getCenter(_tile(tool)));
  await tester.pump(const Duration(milliseconds: 419));
  expect(_drawer(), findsNothing);
  await tester.pump(const Duration(milliseconds: 1));
  expect(_drawer(), findsOneWidget);
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _tapAndWaitForLesson(WidgetTester tester, FormatTool tool) async {
  await tester.tap(_tile(tool));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _showTeachDrawer(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 460));
  await tester.pump(const Duration(milliseconds: 150));
}

void main() {
  testWidgets('font drawer teaches, applies and remembers Kai', (tester) async {
    final fixture = _PanelFixture();
    await fixture.mount(tester, selected: true);
    await _tapAndWaitForLesson(tester, FormatTool.font);
    expect(find.text('按住，选宋体、楷体或等宽'), findsOneWidget);
    await tester.tapAt(const Offset(100, 100));
    await tester.pumpAndSettle();

    await _openByHold(tester, FormatTool.font);
    final choices = [
      FormatChoice.serif,
      FormatChoice.kai,
      FormatChoice.monospace,
      FormatChoice.defaultFont,
    ];
    final optionPositions = [
      for (final choice in choices) tester.getCenter(_option(choice)).dx,
    ];
    expect(optionPositions, orderedEquals([...optionPositions]..sort()));
    expect(
      find.descendant(of: _option(FormatChoice.kai), matching: find.text('楷体')),
      findsOneWidget,
    );
    await tester.tap(_option(FormatChoice.kai));
    await tester.pumpAndSettle();

    expect(fixture.choices[FormatTool.font], FormatChoice.kai);
    final style = fixture.block.styles.single.style;
    expect(style.font, EditorFont.kai);
    final contentStyle = editorInlineTextStyle(
      style,
      const TextStyle(fontFamily: 'EditorDefault'),
      tokensFor(Brightness.light, AppearanceStyle.cinnabar),
    );
    expect(contentStyle.fontFamily, 'ChhersKai');
    expect(contentStyle.fontFamilyFallback, ['EditorDefault']);

    await tester.tapAt(const Offset(100, 100));
    await tester.pumpAndSettle();
    final glyph = find.descendant(
      of: _tile(FormatTool.font),
      matching: find.text('楷'),
    );
    expect(tester.widget<Text>(glyph).style!.fontFamily, 'ChhersKai');
  });

  testWidgets('holds for 420 ms; release and selection keep the drawer open', (
    tester,
  ) async {
    final fixture = _PanelFixture();
    await fixture.mount(tester, selected: true);
    await _openByHold(tester, FormatTool.color);

    expect(fixture.tutorial.pressLearned, isTrue);
    expect(fixture.commits, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(_option(FormatChoice.blue), findsOneWidget);
    await tester.tap(_option(FormatChoice.blue));
    await tester.pumpAndSettle();
    expect(
      fixture.block.styles.single.style.color,
      FormatChoice.blue.color!.toARGB32(),
    );
    expect(fixture.choices[FormatTool.color], FormatChoice.blue);
    expect(_option(FormatChoice.green), findsOneWidget);
    await tester.tap(_option(FormatChoice.green));
    await tester.pumpAndSettle();
    expect(
      fixture.block.styles.single.style.color,
      FormatChoice.green.color!.toARGB32(),
    );
    expect(fixture.commits, 2);

    await tester.tapAt(const Offset(100, 100));
    await tester.pumpAndSettle();
    expect(_drawer(), findsNothing);
    expect(fixture.outsideTaps, 0);
    await tester.tapAt(const Offset(100, 100));
    expect(fixture.outsideTaps, 1);
  });

  testWidgets(
    'reduced motion keeps drawer and options at their final positions',
    (tester) async {
      final fixture = _PanelFixture();
      await fixture.mount(tester, selected: true);
      final gesture = await tester.startGesture(
        tester.getCenter(_tile(FormatTool.color)),
      );
      await tester.pump(const Duration(milliseconds: 420));
      final origin = tester.getTopLeft(_drawer());
      final option = tester.getTopLeft(_option(FormatChoice.blue));
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.getTopLeft(_drawer()), origin);
      expect(tester.getTopLeft(_option(FormatChoice.blue)), option);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.getTopLeft(_drawer()), origin);
      expect(tester.getTopLeft(_option(FormatChoice.blue)), option);
    },
  );

  testWidgets('normal motion moves the drawer and staggers option entry', (
    tester,
  ) async {
    final fixture = _PanelFixture();
    await fixture.mount(tester, selected: true, reduceMotion: false);
    final gesture = await tester.startGesture(
      tester.getCenter(_tile(FormatTool.color)),
    );
    await tester.pump(const Duration(milliseconds: 420));
    final start = tester.getTopLeft(_drawer());
    await tester.pump(const Duration(milliseconds: 75));
    expect(tester.getTopLeft(_drawer()).dy, lessThan(start.dy));
    expect(
      tester.getTopLeft(_option(FormatChoice.red)).dy,
      lessThan(tester.getTopLeft(_option(FormatChoice.gray)).dy),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(_option(FormatChoice.red)).dy,
      closeTo(tester.getTopLeft(_option(FormatChoice.gray)).dy, .01),
    );
  });

  testWidgets(
    'upward pull opens at 16; shorter pulls and sideways motion cancel',
    (tester) async {
      final fixture = _PanelFixture();
      await fixture.mount(tester);
      final anchor = tester.getCenter(_tile(FormatTool.heading));

      var gesture = await tester.startGesture(anchor);
      await gesture.moveBy(const Offset(0, -15));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(fixture.commits, 0);
      expect(_drawer(), findsNothing);

      gesture = await tester.startGesture(anchor);
      await gesture.moveBy(const Offset(11, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(fixture.commits, 0);
      expect(_drawer(), findsNothing);

      gesture = await tester.startGesture(anchor);
      await gesture.moveBy(const Offset(0, -16));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_option(FormatChoice.smallHeading), findsOneWidget);
      expect(fixture.tutorial.pressLearned, isTrue);
      expect(fixture.commits, 0);

      // The shield consumes the first tap on another formatting tile.
      await tester.tap(_tile(FormatTool.quote), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_drawer(), findsNothing);
      expect(fixture.commits, 0);
      await tester.tap(_tile(FormatTool.quote));
      expect(fixture.block.type, ParagraphType.quote);
    },
  );

  testWidgets('two different changing taps teach; a third skips the lesson', (
    tester,
  ) async {
    final fixture = _PanelFixture();
    await fixture.mount(tester);
    await _tapAndWaitForLesson(tester, FormatTool.heading);
    expect(_pressHint(), findsOneWidget);
    expect(_finger(), findsOneWidget);
    expect(find.text('按住，选大标题或正文'), findsOneWidget);
    expect(fixture.block.type, ParagraphType.smallHeading);
    fixture.session.playSwipeDemo();
    expect(fixture.session.swipeDemoActive, isFalse);
    await _showTeachDrawer(tester);
    expect(_drawer(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1250));
    await tester.pumpAndSettle();
    expect(_drawer(), findsNothing);
    expect(_pressHint(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1150));
    expect(_pressHint(), findsNothing);

    // A second tap to the same family still applies and does not use a slot.
    await _tapAndWaitForLesson(tester, FormatTool.heading);
    expect(fixture.block.type, ParagraphType.body);
    expect(_pressHint(), findsNothing);
    await _tapAndWaitForLesson(tester, FormatTool.list);
    expect(fixture.block.type, ParagraphType.unorderedList);
    expect(_pressHint(), findsOneWidget);
    // Touching elsewhere interrupts the teaching animation during the fill.
    await tester.tapAt(const Offset(100, 100));
    await tester.pumpAndSettle();
    expect(_pressHint(), findsNothing);
    expect(_finger(), findsNothing);
    await _tapAndWaitForLesson(tester, FormatTool.alignment);
    expect(fixture.block.alignment, ParagraphAlignment.center);
    expect(_pressHint(), findsNothing);
    expect(_drawer(), findsNothing);
  });

  testWidgets(
    'after learning only unchanged taps teach; tapping a choice adopts',
    (tester) async {
      final fixture = _PanelFixture();
      await fixture.mount(tester, selected: true, learnedPress: true);

      await _tapAndWaitForLesson(tester, FormatTool.color);
      expect(_pressHint(), findsNothing);
      expect(fixture.commits, 1);

      await _tapAndWaitForLesson(tester, FormatTool.color);
      expect(_pressHint(), findsOneWidget);
      expect(fixture.commits, 1);
      await _showTeachDrawer(tester);
      await tester.tap(_option(FormatChoice.blue));
      await tester.pumpAndSettle();
      expect(_pressHint(), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(_drawer(), findsOneWidget);
      expect(
        fixture.block.styles.single.style.color,
        FormatChoice.blue.color!.toARGB32(),
      );
      expect(fixture.commits, 2);

      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(_drawer(), findsNothing);
      await _tapAndWaitForLesson(tester, FormatTool.color);
      await _showTeachDrawer(tester);
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(_drawer(), findsNothing);
      expect(_pressHint(), findsNothing);
      expect(fixture.commits, 2);
    },
  );

  testWidgets(
    'no selection offers sentence/paragraph and inline tap only demos swipe',
    (tester) async {
      final fixture = _PanelFixture();
      await fixture.mount(tester);
      expect(find.text('选整句'), findsOneWidget);
      expect(find.text('选整段'), findsOneWidget);
      expect(find.text('清除格式'), findsNothing);

      await tester.tap(_tile(FormatTool.emphasis));
      await tester.pump();
      expect(fixture.session.swipeDemoActive, isTrue);
      expect(
        find.byKey(const ValueKey('format-selection-count')),
        findsNothing,
      );
      expect(_pressHint(), findsNothing);
      expect(fixture.commits, 0);

      await tester.tap(find.text('选整句'));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 字'), findsOneWidget);
      expect(fixture.session.swipeDemoActive, isFalse);
      expect(find.text('清除格式'), findsNothing);
      await tester.tap(_tile(FormatTool.highlight));
      await tester.pumpAndSettle();
      expect(find.text('清除格式'), findsOneWidget);
      await tester.tap(find.text('清除格式'));
      await tester.pumpAndSettle();
      expect(find.text('清除格式'), findsNothing);

      await tester.tap(find.bySemanticsLabel('取消选择'));
      await tester.pumpAndSettle();
      expect(fixture.session.caretOffset, 2);
      await tester.tap(find.text('选整段'));
      await tester.pumpAndSettle();
      expect(fixture.session.selectedText, fixture.block.text);
    },
  );
}
