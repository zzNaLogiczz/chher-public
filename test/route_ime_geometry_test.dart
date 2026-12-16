import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chh_app/core/touch_sampling.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/formatting_panel.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/design/list_end_tokens.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/forum_threads_page.dart';
import 'package:chh_app/pages/home_page.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/ui/plain_rows.dart';
import 'package:chh_app/widgets/app_shell.dart';
import 'package:chh_app/widgets/composer_sheet.dart';
import 'package:chh_app/widgets/composer/composer_tool_strip.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

import 'shared_sheet_back_test.dart' show predictive;
import 'support/composer_voice_fixture.dart';
import 'support/inline_forum_parser.dart';

const _output = String.fromEnvironment('CHH_ROUTE_IME_OUTPUT');
const _baseline = bool.fromEnvironment('CHH_ROUTE_IME_BASELINE');
const _tapBaseline = bool.fromEnvironment('CHH_EDITOR_TAP_BASELINE');
const _step = Duration(microseconds: 8333);
const _keyboard = 308.0;
const _fid = 290;
final _home = find.byType(HomePage, skipOffstage: false);
final _forum = find.byType(ForumThreadsPage, skipOffstage: false);
final _detail = find.byType(ThreadDetailPage, skipOffstage: false);
final _topicEditor = find.byType(NewThreadPage);
final _replyViewport = find.byType(SheetViewport);
final _editor = find
    .descendant(of: find.byType(BlockEditor), matching: find.byType(TextField))
    .first;
final _list = find.descendant(
  of: _forum,
  matching: find.byType(ListView, skipOffstage: false),
  skipOffstage: false,
);
final _nested = find.descendant(
  of: _forum,
  matching: find.byType(NestedScrollView, skipOffstage: false),
  skipOffstage: false,
);
final _rows = find.descendant(
  of: _list,
  matching: find.byType(ThreadRow, skipOffstage: false),
  skipOffstage: false,
);

class _LocalForum extends ChhFetcher {
  final _reader = File('test_data/thread_synthetic.html').readAsStringSync();
  final _listing =
      '''
<html><body><table>
${List.generate(36, (i) => '''
<tbody id="normalthread_${900100 + i}"><tr>
<th><a class="xst" href="thread-${900100 + i}-1-1.html">离线主题 $i</a></th>
<td class="by"><cite>离线作者</cite><em>2026-01-02 03:04</em></td>
<td class="num"><a>8</a><em>1434</em></td>
<td class="by"><cite>离线回复者</cite><em>2026-01-03 04:05</em></td>
</tr></tbody>
''').join()}
</table></body></html>
''';

  @override
  String get name => 'fix3 local routes';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    final body = switch (url.queryParameters['mod']) {
      'forumdisplay' => _listing,
      'post' when url.queryParameters['action'] == 'newthread' =>
        '''
<form id="postform" action="forum.php?mod=post&amp;action=newthread&amp;fid=$_fid&amp;topicsubmit=yes">
<input type="hidden" name="formhash" value="offline">
<textarea name="message"></textarea></form>''',
      _ when url.path.startsWith('/thread-') => _reader,
      _ => throw StateError('Unexpected fixture read: $url'),
    };
    return ChhResponse(200, body);
  }

  @override
  Future<ChhResponse> postForm(Uri url, Map<String, String> form) =>
      throw StateError('Fixture must never post');

  @override
  Future<ChhResponse> postMultipart(
    Uri url,
    Map<String, String> fields,
    UploadFile file,
  ) => throw StateError('Fixture must never upload');
}

void _inset(WidgetTester tester, double bottom) {
  bottom = (bottom * 4).roundToDouble() / 4;
  tester.view.viewInsets = FakeViewPadding(bottom: bottom * 4);
  tester.view.padding = FakeViewPadding(
    top: 96,
    bottom: bottom < 24 ? (24 - bottom) * 4 : 0,
  );
}

void _setup(WidgetTester tester) {
  tester.view.devicePixelRatio = 4;
  tester.view.physicalSize = const Size(1440, 3168);
  tester.view.viewPadding = const FakeViewPadding(top: 96, bottom: 96);
  addTearDown(tester.view.reset);
  _inset(tester, 0);
  installVoiceFixture();
  useInlineForumParser(chhClient);
  final fetchers = List<ChhFetcher>.of(chhClient.fetchers);
  chhClient.fetchers
    ..clear()
    ..add(_LocalForum());
  addTearDown(() {
    chhClient.fetchers
      ..clear()
      ..addAll(fetchers);
  });
  FormattingTutorial.shared.markSelectionLearned();
}

class _InsetsProbe extends StatelessWidget {
  const _InsetsProbe(this.routeName, {required this.child});
  final String routeName;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    MediaQuery.of(context);
    return child;
  }
}

Future<void> _mount(WidgetTester tester, {FocusNode? ownInput}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: HomePage(
        initialiseSession: () async {},
        screenBuilders: {
          AppDestination.feed: (context) => _InsetsProbe(
            'home',
            child: Center(
              child: TextButton(
                onPressed: () => unawaited(
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _InsetsProbe(
                        'forum',
                        child: ownInput == null
                            ? _forumPage
                            : Stack(
                                fit: StackFit.expand,
                                children: [
                                  _forumPage,
                                  Positioned(
                                    top: 36,
                                    left: 44,
                                    width: 140,
                                    child: Material(
                                      child: TextField(focusNode: ownInput),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
                child: const Text('打开离线版块'),
              ),
            ),
          ),
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('打开离线版块'));
  await tester.pumpAndSettle();
  expect(_rows, findsWidgets);
}

const _forumPage = ForumThreadsPage(fid: _fid, title: '离线版块');

NestedScrollViewState _scroll(WidgetTester tester) => tester.state(_nested);

MediaQueryData _media(WidgetTester tester, Finder finder) =>
    tester.element(finder).getInheritedWidgetOfExactType<MediaQuery>()!.data;

Map<String, double> _forumGeometry(WidgetTester tester) {
  final nested = _scroll(tester);
  final list = tester.widget<ListView>(_list);
  return {
    'outerOffset': nested.outerController.offset,
    'offset': nested.innerController.offset,
    'maxExtent': nested.innerController.position.maxScrollExtent,
    'viewport': nested.innerController.position.viewportDimension,
    'bottomPadding': (list.padding! as EdgeInsets).bottom,
    'bottomInset': _media(tester, _forum).viewInsets.bottom,
  };
}

Set<Element> _rowElements() => _rows.evaluate().toSet();

Future<void> _scrollNearEnd(WidgetTester tester) async {
  final nested = _scroll(tester);
  nested.outerController.jumpTo(
    nested.outerController.position.maxScrollExtent,
  );
  nested.innerController.jumpTo(
    nested.innerController.position.maxScrollExtent - 30,
  );
  await tester.pumpAndSettle();
  // Finish the reverse gesture past the 100 dp compose travel.
  await tester.drag(_list, const Offset(0, 124));
  await tester.pumpAndSettle();
  expect(nested.innerController.position.extentAfter, lessThan(200));
  expect(find.bySemanticsLabel('发帖').hitTestable(), findsOneWidget);
}

Future<void> _openEditor(
  WidgetTester tester,
  String flow, {
  String text = '你好',
}) async {
  if (flow == 'topic') {
    await tester.tap(find.bySemanticsLabel('发帖'));
    await tester.pumpAndSettle();
    expect(find.byType(NewThreadPage), findsOneWidget);
  } else {
    if (_detail.evaluate().isEmpty) {
      await tester.tap(find.text('离线主题 0'));
      await tester.pumpAndSettle();
      expect(_detail, findsOneWidget);
    }
    await tester.tap(find.text('写回复…'));
    await tester.pumpAndSettle();
  }
  await tester.enterText(_editor, text);
  await tester.pumpAndSettle();
}

Future<List<Map<String, Object?>>> _sampleEditorTap(
  WidgetTester tester, {
  required double rate,
  required Duration phase,
  Offset? target,
}) async {
  final binding = tester.binding;
  tester.view.display.refreshRate = rate;
  final sampling = TouchSampling(frames: 2);
  DateTime? dispatchedUp;
  void record(PointerEvent event) {
    if (event is PointerUpEvent && event.pointer == 201) {
      dispatchedUp = binding.clock.now();
    }
  }

  binding.pointerRouter.addGlobalRoute(record);
  try {
    await tester.pump(phase);
    final origin = binding.clock.now();
    final stamp = Duration(microseconds: origin.microsecondsSinceEpoch);
    final position = target ?? tester.getCenter(_editor);
    final start = tester.testTextInput.log.length;
    binding.handlePointerEvent(
      PointerDownEvent(timeStamp: stamp, position: position, pointer: 201),
    );
    await tester.idle();
    expect(tester.testTextInput.log, hasLength(start));
    binding.handlePointerEvent(
      PointerUpEvent(timeStamp: stamp, position: position, pointer: 201),
    );
    await tester.idle();
    final frames = <Map<String, Object?>>[];
    var previous = start;
    for (var i = 0; i <= 8; i++) {
      if (i > 0) await tester.pump(_step);
      final log = tester.testTextInput.log;
      frames.add({
        'frame': i,
        'upUs': binding.clock.now().difference(origin).inMicroseconds,
        'gestureUpUs': dispatchedUp?.difference(origin).inMicroseconds,
        'input': log.skip(previous).map((call) => call.method).toList(),
      });
      previous = log.length;
    }
    expect(
      tester.testTextInput.log
          .skip(start)
          .where((call) => call.method == 'TextInput.show'),
      hasLength(1),
    );
    return frames;
  } finally {
    binding.pointerRouter.removeGlobalRoute(record);
    sampling.dispose();
  }
}

class _FrameWork {
  _FrameWork(this.tester, {this.foreground});

  final WidgetTester tester;
  final Finder? foreground;
  final builds = <String, Map<String, int>>{};
  final layoutLines = <String>[];

  String? _route(Element element) {
    String? name(Widget widget) => switch (widget) {
      HomePage() => 'home',
      ForumThreadsPage() => 'forum',
      ThreadDetailPage() => 'detail',
      _InsetsProbe(:final routeName) => routeName,
      NewThreadPage() || SheetViewport() when foreground != null => 'editor',
      _ => null,
    };
    var route = name(element.widget);
    if (route != null) return route;
    element.visitAncestorElements((ancestor) {
      route = name(ancestor.widget);
      return route == null;
    });
    return route;
  }

  Map<String, Map<String, String>> _renderObjects() {
    final buckets = <String, Map<String, String>>{};
    for (final (name, finder) in [
      ('home', _home),
      ('forum', _forum),
      ('detail', _detail),
      if (foreground != null) ('editor', foreground!),
    ]) {
      final root = finder.evaluate().firstOrNull;
      if (root == null) continue;
      final objects = buckets[name] = {};
      void visit(Element element) {
        if (element is RenderObjectElement) {
          final render = element.renderObject;
          objects[render.toStringShort().split(' ').first] = render.runtimeType
              .toString();
        }
        element.visitChildren(visit);
      }

      visit(root);
    }
    return buckets;
  }

  Future<Map<String, Object?>> record(Future<void> Function() action) async {
    final before = _renderObjects();
    builds.clear();
    layoutLines.clear();
    final previousPrint = debugPrint;
    debugOnRebuildDirtyWidget = (element, _) {
      final route = _route(element);
      if (route == null) return;
      final bucket = builds.putIfAbsent(route, () => {});
      bucket.update(
        element.widget.runtimeType.toString(),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    };
    debugPrint = (message, {wrapWidth}) {
      if (message != null && message.startsWith('Laying out (')) {
        layoutLines.add(message);
      } else {
        previousPrint(message, wrapWidth: wrapWidth);
      }
    };
    debugPrintLayouts = true;
    FlutterTimeline.debugCollectionEnabled = true;
    FlutterTimeline.debugReset();
    late final Iterable<TimedBlock> timeline;
    try {
      await action();
      timeline = FlutterTimeline.debugCollect().timedBlocks;
    } finally {
      debugOnRebuildDirtyWidget = null;
      debugPrint = previousPrint;
      debugPrintLayouts = false;
      FlutterTimeline.debugCollectionEnabled = false;
    }
    final after = _renderObjects();
    final layouts = <String, Map<String, int>>{};
    for (final route in {...before.keys, ...after.keys}) {
      final objects = {...?before[route], ...?after[route]};
      final bucket = layouts[route] = {};
      for (final line in layoutLines) {
        final type =
            objects[line.substring(line.indexOf(') ') + 2).split(' ').first];
        if (type != null) bucket.update(type, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return {
      'builds': {
        for (final entry in builds.entries) entry.key: Map.of(entry.value),
      },
      'layouts': layouts,
      'timeline': [
        for (final event in timeline)
          if (['BUILD', 'LAYOUT', 'PAINT'].any(event.name.startsWith))
            [event.name, event.duration.round()],
      ],
    };
  }
}

Map<String, Map<String, int>> _workAt(
  Map<String, Object?> frame,
  String kind,
) => frame[kind]! as Map<String, Map<String, int>>;

int _workTotal(Map<String, int>? counts) =>
    counts?.values.fold<int>(0, (sum, count) => sum + count) ?? 0;

Map<String, double> _readerGeometry(WidgetTester tester, Finder view) {
  final position = tester.widget<CustomScrollView>(view).controller!.position;
  return {
    'offset': position.pixels,
    'maxExtent': position.maxScrollExtent,
    'viewport': position.viewportDimension,
    'padding': _media(tester, _detail).padding.bottom,
  };
}

class _TapTestBinding extends AutomatedTestWidgetsFlutterBinding
    with ImmediateTapBinding {}

void main() {
  if (!_tapBaseline) _TapTestBinding();
  final windows = <Map<String, Object?>>[];
  if (_output.isNotEmpty) {
    tearDownAll(() => File(_output).writeAsStringSync(jsonEncode(windows)));
  }
  for (final flow in ['topic', 'reply']) {
    for (final (rate, phase) in [
      (120.0, Duration.zero),
      (60.0, const Duration(microseconds: 250)),
    ]) {
      testWidgets(
        '$flow body tap at ${rate.toInt()} Hz reaches TextInput before layout',
        (tester) async {
          _setup(tester);
          await _mount(tester);
          await _openEditor(tester, flow);
          // Model a closed client before the touch, so reconnection order is
          // observable on the mock platform channel.
          tester.widget<TextField>(_editor).focusNode!.unfocus();
          await tester.pumpAndSettle();
          expect(tester.testTextInput.isVisible, isFalse);
          final frames = await _sampleEditorTap(
            tester,
            rate: rate,
            phase: phase,
          );
          windows.add({
            'bodyTap': flow,
            'rate': rate,
            'phaseUs': phase.inMicroseconds,
            'frames': frames,
          });
          final showFrame = frames.singleWhere(
            (frame) =>
                (frame['input']! as List<String>).contains('TextInput.show'),
          );
          expect(
            showFrame['input'],
            containsAllInOrder([
              'TextInput.setClient',
              'TextInput.setEditingState',
              'TextInput.show',
            ]),
          );
          expect(showFrame['frame'], _tapBaseline ? greaterThan(1) : 0);
          expect(
            tester.widget<TextField>(_editor).controller!.text,
            endsWith('你好'),
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
    testWidgets(
      '$flow body tap at blank space reopens the keyboard after Back',
      (tester) async {
        _setup(tester);
        await _mount(tester);
        await _openEditor(tester, flow, text: '');
        _inset(tester, _keyboard);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.binding.handlePopRoute();
        expect(tester.testTextInput.isVisible, isFalse);
        _inset(tester, 0);
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(_editor);
        expect(field.focusNode!.hasFocus, isTrue);
        final rect = tester.getRect(_editor);
        final frames = await _sampleEditorTap(
          tester,
          rate: 60,
          phase: const Duration(microseconds: 250),
          target: Offset(rect.center.dx, rect.bottom + 20),
        );
        windows.add({'bodyTap': flow, 'afterBack': true, 'frames': frames});
        final showFrame = frames.singleWhere(
          (frame) =>
              (frame['input']! as List<String>).contains('TextInput.show'),
        );
        expect(showFrame['frame'], _tapBaseline ? greaterThan(1) : 0);
        expect(showFrame['input'], isNot(contains('TextInput.setClient')));
        expect(tester.testTextInput.isVisible, isTrue);
        expect(field.controller!.text, hasLength(1)); // Paragraph sentinel.
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
    testWidgets('$flow route stack isolates every IME step', (tester) async {
      _setup(tester);
      await _mount(tester);
      final work = _FrameWork(
        tester,
        foreground: flow == 'topic' ? _topicEditor : _replyViewport,
      );
      final before = _forumGeometry(tester);
      final rows = _rowElements();
      await _openEditor(tester, flow);
      _inset(tester, _keyboard);
      await tester.pumpAndSettle();
      final editable = find.descendant(
        of: _editor,
        matching: find.byType(EditableText),
      );
      final originalClient = tester.state<EditableTextState>(editable);
      for (final forward in [true, false]) {
        // Device sampling waits for Aa to settle before tapping the keyboard.
        if (!forward) await tester.pumpAndSettle();
        final frames = <Map<String, Object?>>[];
        windows.add({
          'flow': flow,
          'forward': forward,
          'before': before,
          'frames': frames,
        });
        for (var i = 0; i <= 60; i++) {
          final elapsed = (i - (forward ? 7 : 10)).clamp(0, forward ? 24 : 25);
          final bottom =
              _keyboard * (forward ? 1 - elapsed / 24 : elapsed / 25);
          final inputStart = tester.testTextInput.log.length;
          final workDone = await work.record(() async {
            if (i == 0) {
              await tester.tap(
                forward
                    ? find.text('Aa')
                    : find.byIcon(Icons.keyboard_outlined),
              );
            } else {
              _inset(tester, bottom);
              await tester.pump(_step);
            }
          });
          final geometry = _forumGeometry(tester);
          final sameRows = _rowElements().containsAll(rows);
          final inputCalls = tester.testTextInput.log
              .skip(inputStart)
              .map((call) => call.method)
              .toList();
          frames.add({
            'frame': i,
            'elapsedUs': i * _step.inMicroseconds,
            'inset': (bottom * 4).roundToDouble() / 4,
            'textInput': inputCalls,
            ...workDone,
            'forum': geometry,
            'sameRows': sameRows,
            'handleTop': _top(
              tester,
              find.byKey(const ValueKey('composer-drag-handle')),
            ),
            'panelTop': _top(tester, find.byType(FormattingPanel)),
            'toolStripTop': _top(tester, find.byType(ComposerToolStrip)),
          });
          if (!_baseline) {
            final label = '$flow forward=$forward frame=$i';
            for (final kind in ['builds', 'layouts']) {
              final routes = _workAt(workDone, kind);
              for (final name in ['home', 'forum', 'detail']) {
                expect(
                  _workTotal(routes[name]),
                  0,
                  reason: '$label $name $kind',
                );
              }
            }
            if (flow == 'reply' &&
                i > 0 &&
                frames[i]['inset'] != frames[i - 1]['inset']) {
              final builds = _workAt(workDone, 'builds')['editor'];
              expect(builds?['RimGlow'] ?? 0, 0, reason: label);
              expect(builds?['SingleChildScrollView'] ?? 0, 0, reason: label);
            }
            if (!forward) {
              if (i == 0) {
                expect(
                  inputCalls,
                  containsAllInOrder([
                    'TextInput.setClient',
                    'TextInput.setEditingState',
                    'TextInput.show',
                  ]),
                  reason: label,
                );
              }
              expect(
                inputCalls.where((call) => call == 'TextInput.show'),
                hasLength(i == 0 ? 1 : 0),
                reason: label,
              );
            }
            expect(geometry, before, reason: label);
            expect(_rowElements(), rows, reason: label);
          }
        }
        if (forward) {
          expect(find.byType(FormattingSurface), findsOneWidget);
        } else {
          expect(find.byType(FormattingSurface), findsNothing);
          expect(tester.testTextInput.isVisible, isTrue);
          if (!_baseline) {
            expect(
              tester.state<EditableTextState>(editable),
              same(originalClient),
            );
          }
        }
      }
    });
  }

  // Baseline capture runs the same handoff fixture against the original code.
  if (_baseline) return;

  for (final action in ['pop', 'cancel', 'predictive']) {
    testWidgets('forum reuses scrolled geometry during $action', (
      tester,
    ) async {
      _setup(tester);
      await _mount(tester);
      await _scrollNearEnd(tester);
      final before = _forumGeometry(tester);
      final rows = _rowElements();
      final renderRows = {for (final row in rows) row.findRenderObject()};
      final work = _FrameWork(tester);
      final nav = Navigator.of(tester.element(_forum));
      final controls = <Map<String, Object?>>[];
      for (final ime in [false, true]) {
        final frames = <Map<String, Object?>>[];
        windows.add({
          'return': action,
          'ime': ime,
          'before': before,
          'frames': frames,
        });
        await _openEditor(tester, 'topic');
        final editor = find.byType(NewThreadPage);
        final route = ModalRoute.of(tester.element(editor))!;
        if (ime) {
          _inset(tester, _keyboard);
          await tester.pumpAndSettle();
        }
        if (action == 'predictive') {
          // Formatting leaves Back eligible while the old keyboard contracts.
          await tester.tap(find.text('Aa'));
          await tester.pumpAndSettle();
          expect(route.popDisposition, RoutePopDisposition.pop);
        }

        Future<void> frame(String name, [Future<void> Function()? step]) async {
          final workDone = await work.record(() async {
            if (step != null) await step();
            await tester.pump(_step);
          });
          final geometry = _forumGeometry(tester);
          expect(geometry, before, reason: name);
          expect(_rowElements(), rows, reason: name);
          expect(
            {for (final row in _rowElements()) row.findRenderObject()},
            renderRows,
            reason: name,
          );
          final builds = _workAt(workDone, 'builds')['forum'];
          final layouts = _workAt(workDone, 'layouts')['forum'];
          expect(builds?['ThreadRow'] ?? 0, 0, reason: name);
          expect(layouts?['RenderSliverList'] ?? 0, 0, reason: name);
          expect(layouts?['_RenderLayoutBuilder'] ?? 0, 0, reason: name);
          frames.add({'step': name, ...workDone, 'forum': geometry});
          if (ime) {
            final control = controls[frames.length - 1];
            expect(
              _workTotal(builds),
              lessThanOrEqualTo(
                _workTotal(_workAt(control, 'builds')['forum']),
              ),
              reason: '$name $builds',
            );
            expect(
              _workTotal(layouts),
              lessThanOrEqualTo(
                _workTotal(_workAt(control, 'layouts')['forum']) + 1,
              ),
              reason: '$name $layouts',
            );
          } else {
            controls.add(workDone);
          }
        }

        if (action == 'predictive') {
          final start = route.animation!.value;
          await frame(
            'gesture start',
            () => predictive(tester, 'startBackGesture'),
          );
          await frame(
            'preview',
            () => predictive(tester, 'updateBackGestureProgress', .45),
          );
          expect(route.animation!.value, lessThan(start));
          expect(tester.getTopLeft(editor).dx, greaterThan(0));
          await frame(
            'gesture cancel',
            () => predictive(tester, 'cancelBackGesture'),
          );
          for (var i = 0; i < 110; i++) {
            await frame('cancel spring $i');
            if (route.animation!.isCompleted) break;
          }
          expect(route.animation!.value, 1);
          await frame(
            'gesture restart',
            () => predictive(tester, 'startBackGesture'),
          );
          await frame(
            'preview again',
            () => predictive(tester, 'updateBackGestureProgress', .55),
          );
          await frame('commit', () => predictive(tester, 'commitBackGesture'));
        } else if (action == 'cancel') {
          await frame('Cancel', () => tester.tap(find.text('取消')));
        } else {
          await frame('pop', () async => nav.pop());
        }
        expect(nav.canPop(), isTrue);
        expect(route.isCurrent, isFalse);

        // The outgoing IME still has a nonzero platform inset when the lower
        // page is current and the first revealed frame has been laid out.
        for (var i = 1; i <= 120; i++) {
          if (ime && i <= 24) _inset(tester, _keyboard * (1 - i / 24));
          await frame('exit $i');
        }
        expect(
          editor,
          findsNothing,
          reason: 'animation at ${route.animation?.value}',
        );
        expect(find.byType(ForumThreadsPage), findsOneWidget);
      }
    });
  }

  for (final close in ['cancel', 'scrim']) {
    testWidgets('reply $close leaves reader and forum geometry in place', (
      tester,
    ) async {
      _setup(tester);
      await _mount(tester);
      final forum = _forumGeometry(tester);
      final rows = _rowElements();
      await _openEditor(tester, 'reply');
      final view = find
          .descendant(
            of: _detail,
            matching: find.byType(CustomScrollView, skipOffstage: false),
          )
          .first;
      final reader = _readerGeometry(tester, view);
      final readerView = tester.element(view);
      final work = _FrameWork(tester);
      final controls = <Map<String, Object?>>[];
      for (final ime in [false, true]) {
        final frames = <Map<String, Object?>>[];
        windows.add({
          'replyReturn': close,
          'ime': ime,
          'before': reader,
          'frames': frames,
        });
        if (ime) {
          await _openEditor(tester, 'reply');
          _inset(tester, _keyboard);
          await tester.pumpAndSettle();
          expect(_readerGeometry(tester, view), reader);
        }
        final sheet = find.byType(ComposerSheet);
        final route = ModalRoute.of(tester.element(sheet))!;
        for (var i = 0; i <= 120; i++) {
          final data = await work.record(() async {
            if (i == 0) {
              if (close == 'scrim') {
                await tester.tapAt(const Offset(12, 42));
              } else {
                await tester.tap(find.text('取消'));
              }
            } else if (ime && i <= 24) {
              _inset(tester, _keyboard * (1 - i / 24));
            }
            await tester.pump(_step);
          });
          final geometry = _readerGeometry(tester, view);
          expect(_forumGeometry(tester), forum);
          expect(_rowElements(), rows);
          expect(geometry, reader);
          expect(tester.element(view), same(readerView));
          expect(_workAt(data, 'builds')['detail']?['PostCard'] ?? 0, 0);
          if (ime) {
            for (final kind in ['builds', 'layouts']) {
              expect(
                _workTotal(_workAt(data, kind)['detail']),
                lessThanOrEqualTo(
                  _workTotal(_workAt(controls[i], kind)['detail']),
                ),
                reason: '$close frame $i detail $kind',
              );
            }
          } else {
            controls.add(data);
          }
          frames.add({'step': i, ...data, 'reader': geometry});
        }
        expect(route.isCurrent, isFalse);
        expect(sheet, findsNothing);
      }
    });
  }

  testWidgets('current forum receives its own keyboard before and after cover', (
    tester,
  ) async {
    _setup(tester);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await _mount(tester, ownInput: focus);
    final before = _forumGeometry(tester);
    final field = find.byType(TextField);
    await tester.showKeyboard(field);
    _inset(tester, 180);
    await tester.pumpAndSettle();
    expect(_forumGeometry(tester)['bottomInset'], 180);
    expect(_forumGeometry(tester)['viewport'], before['viewport']! - 180);
    expect(
      _forumGeometry(tester)['bottomPadding'],
      ListEndTokens.navigationGap,
    );
    focus.unfocus();
    _inset(tester, 0);
    await tester.pumpAndSettle();
    expect(_forumGeometry(tester), before);

    await _openEditor(tester, 'topic');
    _inset(tester, _keyboard);
    await tester.pumpAndSettle();
    expect(_forumGeometry(tester), before);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(_forumGeometry(tester), before);
    // A new client can take ownership before the platform emits another inset.
    await tester.showKeyboard(field);
    await tester.pump();
    expect(_forumGeometry(tester)['bottomInset'], _keyboard);
    expect(_forumGeometry(tester)['viewport'], before['viewport']! - _keyboard);
    _inset(tester, 12);
    await tester.pump();
    expect(
      _forumGeometry(tester)['bottomPadding'],
      12 + ListEndTokens.navigationGap,
    );
    _inset(tester, 0);
    await tester.pumpAndSettle();
    expect(_forumGeometry(tester), before);
  });

  testWidgets('fast forum fling keeps rows usable for entry and return', (
    tester,
  ) async {
    _setup(tester);
    await _mount(tester);
    await tester.fling(_list, const Offset(0, -540), 3600);
    await tester.pumpAndSettle();
    expect(_scroll(tester).innerController.offset, greaterThan(540));
    final before = _forumGeometry(tester);
    final rows = _rowElements();
    final shown = _rows.hitTestable();
    expect(shown, findsWidgets);
    await tester.tap(shown.last);
    await tester.pumpAndSettle();
    expect(find.byType(ThreadDetailPage), findsOneWidget);
    Navigator.of(tester.element(_detail)).pop();
    await tester.pumpAndSettle();
    expect(_forumGeometry(tester), before);
    expect(_rowElements(), rows);
  });
}

double? _top(WidgetTester tester, Finder widget) {
  return widget.evaluate().length == 1 ? tester.getTopLeft(widget).dy : null;
}
