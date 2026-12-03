import 'dart:async';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/formatting_edge_gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shared_sheet_back_test.dart' show predictive;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Android sends visible edge rectangles and skips duplicate updates',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(FormattingEdgeGestures.channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          FormattingEdgeGestures.channel,
          null,
        ),
      );

      const viewport = Rect.fromLTRB(0, 120, 390, 550);
      final gestures = FormattingEdgeGestures();
      await gestures.update(viewport, 280);
      await gestures.update(viewport, 280);
      await gestures.update(viewport, 160);
      await gestures.update(viewport, 571);
      await gestures.update(viewport, 540);
      await gestures.clear();
      await gestures.clear();

      expect(
        calls.map((call) => call.method),
        List.filled(5, 'setExclusionRects'),
      );
      expect(calls.map((call) => call.arguments), [
        [
          [0, 180, 24, 380],
          [366, 180, 390, 380],
        ],
        [
          [0, 120, 24, 260],
          [366, 120, 390, 260],
        ],
        [],
        [
          [0, 440, 24, 550],
          [366, 440, 390, 550],
        ],
        [],
      ]);
    },
  );

  test('iOS skips the Android exclusion channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(FormattingEdgeGestures.channel, (
      _,
    ) async {
      calls++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        FormattingEdgeGestures.channel,
        null,
      ),
    );

    final gestures = FormattingEdgeGestures();
    await gestures.update(const Rect.fromLTRB(0, 120, 390, 550), 280);
    await gestures.clear();
    expect(calls, 0);
  });

  test(
    'Android keeps only the newest geometry while the platform is busy',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final firstReply = Completer<void>();
      final secondReply = Completer<void>();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(FormattingEdgeGestures.channel, (
        call,
      ) {
        calls.add(call);
        return calls.length == 1 ? firstReply.future : secondReply.future;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          FormattingEdgeGestures.channel,
          null,
        ),
      );

      const viewport = Rect.fromLTRB(0, 120, 390, 550);
      final gestures = FormattingEdgeGestures();
      final first = gestures.update(viewport, 280);
      final obsolete = gestures.update(viewport, 290);
      final latest = gestures.update(viewport, 300);
      expect(calls, hasLength(1));
      firstReply.complete();
      await pumpEventQueue();
      expect(calls.map((call) => call.arguments), [
        [
          [0, 180, 24, 380],
          [366, 180, 390, 380],
        ],
        [
          [0, 200, 24, 400],
          [366, 200, 390, 400],
        ],
      ]);

      final stillObsolete = gestures.update(viewport, 310);
      final cleared = gestures.clear();
      final replacement = FormattingEdgeGestures();
      final reopened = replacement.update(viewport, 320);
      final lateClear = gestures.clear();
      expect(calls, hasLength(2));
      secondReply.complete();
      await Future.wait([
        first,
        obsolete,
        latest,
        stillObsolete,
        cleared,
        reopened,
        lateClear,
      ]);
      expect(calls, hasLength(3));
      expect(calls.last.arguments, [
        [0, 220, 24, 420],
        [366, 220, 390, 420],
      ]);
      await replacement.clear();
      expect(calls, hasLength(4));
      expect(calls.last.arguments, isEmpty);
    },
  );

  testWidgets(
    'formatting reserves the in-app edge drag until writing resumes',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(body: Text('论坛')),
        ),
      );
      final route = AppEdgeGesturePageRoute<void>(
        builder: (_) => const Scaffold(body: Text('正文')),
      );
      navigator.currentState!.push(route);
      await tester.pumpAndSettle();

      route.setEdgeBackEnabled(false);
      await tester.pump();
      final android = defaultTargetPlatform == TargetPlatform.android;
      expect(route.popGestureEnabled, android);
      expect(route.popDisposition, RoutePopDisposition.pop);
      await tester.dragFrom(const Offset(2, 280), const Offset(650, 0));
      await tester.pumpAndSettle();
      expect(find.text('正文'), findsOneWidget);

      if (android) {
        await predictive(tester, 'startBackGesture');
        await predictive(tester, 'updateBackGestureProgress', .4);
        await tester.pump();
        expect(route.animation!.value, closeTo(.6, .01));
        await predictive(tester, 'cancelBackGesture');
        await tester.pumpAndSettle();
      }

      route.setEdgeBackEnabled(true);
      await tester.pump();
      expect(route.popGestureEnabled, isTrue);
      await tester.dragFrom(const Offset(2, 280), const Offset(650, 0));
      await tester.pumpAndSettle();
      expect(find.text('论坛'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
