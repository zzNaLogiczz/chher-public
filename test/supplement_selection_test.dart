import 'package:chh_app/design/theme.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _paragraph = 'First paragraph with several words to select.';
const _frame = Duration(microseconds: 8333);

const _post = Post(
  pid: 77,
  floor: 1,
  author: '作者',
  timeRaw: '',
  content: [TextBlock('合成首楼正文')],
  notes: [
    PostNote(PostNoteKind.supplement, '补充内容 (2026-11-15 11:30): $_paragraph'),
  ],
);

Future<void> _mount(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 792);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: const Scaffold(
        body: Padding(
          padding: EdgeInsets.only(top: 350),
          child: PostCard.footer(post: _post, isOpening: true),
        ),
      ),
    ),
  );
}

Future<TestGesture> _press(WidgetTester tester) => tester.startGesture(
  tester.getTopLeft(find.byType(EditableText)) + const Offset(15, 10),
);

void main() {
  final variant = TargetPlatformVariant({TargetPlatform.android});
  testWidgets(
    'supplement stages its loupe and keeps Android selection actions',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (
        method,
      ) async {
        calls.add(method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await _mount(tester, 540);
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      final strings = MaterialLocalizations.of(editor.context);
      final copy = find.text(strings.copyButtonLabel);
      final share = find.text(strings.shareButtonLabel);
      final selectAll = find.text(strings.selectAllButtonLabel);

      final hold = await _press(tester);
      await tester.pump(kLongPressTimeout + const Duration(microseconds: 1));
      final selection = editor.textEditingValue.selection;
      expect(selection.isCollapsed, isFalse);
      expect(editor.widget.showSelectionHandles, isTrue);
      expect(find.byType(TextMagnifier), findsNothing);
      expect(copy, findsNothing);

      await tester.pump(_frame);
      expect(find.byType(TextMagnifier), findsOneWidget);
      expect(copy, findsNothing);

      await hold.up();
      await tester.pump(_frame);
      expect(find.byType(TextMagnifier), findsNothing);
      expect(find.byType(TextSelectionToolbar), findsNothing);
      expect(copy, findsOneWidget);
      expect(share, findsOneWidget);
      expect(selectAll, findsOneWidget);
      final position = tester.getTopLeft(copy);

      for (var i = 0; i < 42; i++) {
        await tester.pump(_frame);
        expect(tester.getTopLeft(copy), position);
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tap(selectAll);
      await tester.pumpAndSettle();
      expect(
        editor.textEditingValue.selection.textInside(_paragraph),
        _paragraph,
      );
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(
        calls
            .singleWhere((call) => call.method == 'Clipboard.setData')
            .arguments,
        {'text': _paragraph},
      );
    },
    variant: variant,
  );

  testWidgets(
    'supplement keeps the framework overflow menu on narrow screens',
    (tester) async {
      await _mount(tester, 174);
      final editor = tester.state<EditableTextState>(find.byType(EditableText));
      final strings = MaterialLocalizations.of(editor.context);
      final hold = await _press(tester);
      await tester.pump(kLongPressTimeout + _frame);
      await hold.up();
      await tester.pumpAndSettle(_frame);
      expect(find.byType(TextSelectionToolbar), findsOneWidget);
      expect(
        find.byTooltip(strings.moreButtonTooltip).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip(strings.moreButtonTooltip).hitTestable());
      await tester.pumpAndSettle(_frame);
      expect(
        find.text(strings.selectAllButtonLabel).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
    variant: variant,
  );
}
