/// 真机曾出现的页签切换灰屏回归：版块收起后首次进消息页必须正常绘制。
///
/// 灰屏现场（90.0.37 真机截图）：底栏正常、消息页整页单色灰 (191,183,183)，
/// 漆红渐变/纸面/列表全部无像素。这里用离线假数据重现切换序列，
/// 并直接采样帧像素断言页面真的画了内容。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/data/message_repository.dart';
import 'package:chh_app/data/portal_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/parser/header_parser.dart';
import 'package:chh_app/pages/feed_page.dart';
import 'package:chh_app/pages/forum_index_view.dart';
import 'package:chh_app/pages/home_page.dart';
import 'package:chh_app/pages/me_page.dart';
import 'package:chh_app/pages/messages_page.dart';
import 'package:chh_app/ui/chrome_button.dart';
import 'package:chh_app/ui/nav_bar.dart';
import 'package:chh_app/widgets/app_shell.dart';
import 'package:chh_app/ui/segmented.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/space_fixtures.dart';

class _EmptyPortal extends PortalRepository {
  _EmptyPortal() : super(ChhClient(fetchers: []));

  @override
  Future<PortalHighlights> highlights({bool refresh = false}) async =>
      const PortalHighlights(banners: [], reviews: [], news: []);
}

class _EmptyGuide extends ForumRepository {
  _EmptyGuide() : super(ChhClient(fetchers: []));

  @override
  Future<ThreadListPage> guide({
    String view = 'new',
    String? type,
    int page = 1,
    bool refresh = false,
  }) async => ThreadListPage(
    threads: const [],
    page: PageInfo(current: page, hasNext: false),
  );
}

class _FakeMessages extends MessageRepository {
  _FakeMessages() : super(ChhClient(fetchers: []));
  @override
  Future<Paged<Notice>> notices({
    NoticeView view = NoticeView.all,
    String? type,
    int page = 1,
    bool refresh = false,
  }) async => Paged(
    items: const [
      Notice(
        id: 'notice-1',
        category: 'post',
        actor: '坛友',
        occurredAtText: '2026-11-10 10:30',
        summary: '坛友回复了你的装机帖',
      ),
    ],
    page: PageInfo(current: page, hasNext: false),
  );

  @override
  Future<Paged<PmConversation>> conversations({
    PmFilter filter = PmFilter.privatePm,
    int page = 1,
    bool refresh = false,
  }) async => Paged(
    items: const [
      PmConversation(
        id: 'conversation-1',
        peer: '对方',
        preview: '最近一条消息',
        timeRaw: '2026-11-10 10:30',
        viewUrl: 'https://www.chiphell.com/home.php?mod=space&do=pm',
      ),
    ],
    page: PageInfo(current: page, hasNext: false),
  );
}

final GlobalKey _boundary = GlobalKey();

Future<ui.Image> _frame(WidgetTester tester) async {
  final boundary =
      _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = (await tester.runAsync(() => boundary.toImage()))!;
  return image;
}

Future<List<List<int>>> _sampleRows(WidgetTester tester) async {
  final image = await _frame(tester);
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  final w = image.width;
  final rgba = bytes!.buffer.asUint8List();
  List<int> at(int x, int y) {
    final o = (y * w + x) * 4;
    return [rgba[o], rgba[o + 1], rgba[o + 2]];
  }

  final rows = [at(30, 60), at(30, 120), at(w ~/ 2, 400), at(w ~/ 2, 700)];
  image.dispose();
  return rows;
}

void _expectNotGrey(String where, List<int> px) {
  final isFlatGrey =
      px.every((c) => (c - px.first).abs() < 6) &&
      px.first > 150 &&
      px.first < 230;
  expect(
    isFlatGrey,
    isFalse,
    reason: '$where sampled $px looks like the grey screen',
  );
}

Widget _app(Widget home, {Brightness brightness = Brightness.light}) =>
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(theme: buildAppTheme(brightness), home: home),
    );

Future<void> _pumpShell(
  WidgetTester tester,
  _FakeMessages messages, {
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final previousBadges = chhSession.badges;
  addTearDown(() => chhSession.badges = previousBadges);
  chhSession.badges = const HeaderBadges(notices: 3, messages: 2);
  await tester.pumpWidget(
    _app(
      HomePage(
        initialiseSession: () async {},
        screenBuilders: {
          AppDestination.feed: (_) => FeedPage(
            portalRepository: _EmptyPortal(),
            forumRepository: _EmptyGuide(),
          ),
          AppDestination.me: (_) => MePage(repository: FixtureSpace()),
          AppDestination.forums: (_) => ForumIndexView(
            loadForums: (_) async => [
              ForumCategory(
                name: '交流区',
                forums: List.generate(
                  300,
                  (i) => Forum(fid: i + 1, name: '版块 $i'),
                ),
              ),
            ],
          ),
          AppDestination.messages: (_) => MessagesTabPage(repository: messages),
        },
      ),
      brightness: brightness,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _expectTabTop(
  WidgetTester tester,
  String phase, {
  required bool lacquer,
  String? screenshot,
}) async {
  final image = await _frame(tester);
  final bytes = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!.buffer.asUint8List();
  final canvas = AppTokens.of(tester.element(find.byType(TabHeader))).canvas;
  // Probe the status band to catch blank/grey frames during tab switches.
  for (final y in [1, 4, 12, 24]) {
    for (final x in [20, image.width ~/ 2]) {
      final i = (y * image.width + x) * 4;
      final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2];
      if (lacquer) {
        expect(r - g, greaterThan(30), reason: '$phase ($x,$y): $r,$g,$b');
        expect(r - b, greaterThan(30), reason: '$phase ($x,$y): $r,$g,$b');
      } else {
        expect(
          Color.fromARGB(bytes[i + 3], r, g, b),
          canvas,
          reason: '$phase ($x,$y)',
        );
      }
    }
  }
  if (screenshot != null) {
    final png = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.png),
    );
    final file = File('build/qa/texture-1216/$screenshot');
    await tester.runAsync(() async {
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png!.buffer.asUint8List());
    });
  }
  image.dispose();
}

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byType(AppBottomNavigation),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'tab title baselines follow the visible eyebrow in $style $brightness',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          tester.view.padding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.reset);
          final previousBadges = chhSession.badges;
          final loggedIn = chhSession.loggedIn;
          addTearDown(() {
            chhSession.badges = previousBadges;
            chhSession.loggedIn = loggedIn;
          });
          chhSession.loggedIn = false;
          chhSession.badges = const HeaderBadges(notices: 3, messages: 2);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness, style),
              home: HomePage(
                initialiseSession: () async {},
                screenBuilders: {
                  AppDestination.feed: (_) => FeedPage(
                    portalRepository: _EmptyPortal(),
                    forumRepository: _EmptyGuide(),
                  ),
                  AppDestination.forums: (_) => ForumIndexView(
                    loadForums: (_) async => const [
                      ForumCategory(
                        name: '本地分区',
                        forums: [Forum(fid: 1, name: '本地版块')],
                      ),
                    ],
                  ),
                  AppDestination.messages: (_) =>
                      MessagesTabPage(repository: _FakeMessages()),
                  AppDestination.me: (_) => MePage(repository: FixtureSpace()),
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          final header = find.byType(TabHeader);

          Offset titlePosition(String label) {
            final title = find.descendant(
              of: header,
              matching: find.text(label),
            );
            final box = tester.renderObject<RenderBox>(title);
            return box.localToGlobal(
              Offset(
                0,
                box.getDryBaseline(box.constraints, TextBaseline.alphabetic)!,
              ),
            );
          }

          final initial = titlePosition('精选');
          expect(initial.dx, 28);
          expect(
            find.descendant(of: header, matching: find.textContaining('日 星期')),
            findsOneWidget,
          );
          final action = find.byKey(ChromeButton.surfaceKey).hitTestable();
          expect(tester.getSize(action), const Size.square(44));
          expect(tester.getTopRight(action).dx, 374);
          for (final label in ['版块', '消息', '我的', '精选']) {
            await tester.tap(
              find.descendant(
                of: find.byType(AppBottomNavigation),
                matching: find.text(label),
              ),
            );
            await tester.pump();
            // The directory count appears when its fixture resolves.
            final noEyebrow = initial.translate(0, -20);
            expect(
              titlePosition(label),
              label == '精选' ? initial : noEyebrow,
              reason: '$label first frame',
            );
            await tester.pumpAndSettle();
            expect(
              titlePosition(label),
              label == '精选' || label == '版块' ? initial : noEyebrow,
            );
            final mast = find.byKey(const ValueKey('tab-mast-background'));
            expect(
              find.descendant(of: mast, matching: find.text('chh')),
              style == AppearanceStyle.cinnabar && label == '精选'
                  ? findsOneWidget
                  : findsNothing,
              reason: label,
            );
            if (label == '版块') {
              expect(find.text('1 个版块'), findsOneWidget);
            } else if (label == '消息') {
              final segments = find.byWidgetPredicate(
                (widget) => widget is AppSegmented<int> && !widget.compact,
              );
              Finder count(String value) =>
                  find.descendant(of: segments, matching: find.text(value));
              Finder total() => find.descendant(
                of: find.byType(AppBottomNavigation),
                matching: find.text('5'),
              );
              expect(total(), findsOneWidget);
              expect(count('3'), findsOneWidget);
              expect(count('2'), findsOneWidget);
              expect(tester.widget<TabHeader>(header).eyebrow, isNull);
              chhSession.badges = const HeaderBadges(notices: 0, messages: 0);
              // ignore: invalid_use_of_protected_member
              chhSession.notifyListeners();
              await tester.pumpAndSettle();
              expect(total(), findsNothing);
              expect(count('3'), findsNothing);
              expect(count('2'), findsNothing);
              expect(count('0'), findsNothing);
              expect(tester.widget<TabHeader>(header).eyebrow, isNull);
            } else if (label == '我的') {
              expect(tester.widget<TabHeader>(header).eyebrow, isNull);
            }
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'cinnabar $brightness tabs cover the top on first and intermediate frames',
      (tester) async {
        await _pumpShell(tester, _FakeMessages(), brightness: brightness);
        for (var round = 0; round < 2; round++) {
          for (final label in ['版块', '消息', '我的', '精选']) {
            await tester.tap(
              find.descendant(
                of: find.byType(AppBottomNavigation),
                matching: find.text(label),
              ),
            );
            await tester.pump();
            await _expectTabTop(
              tester,
              '$brightness $label round=$round first',
              lacquer: label == '精选',
            );
            await tester.pump(const Duration(milliseconds: 16));
            await _expectTabTop(
              tester,
              '$brightness $label round=$round 16ms',
              lacquer: label == '精选',
            );
            await tester.pump(const Duration(milliseconds: 64));
            await _expectTabTop(
              tester,
              '$brightness $label round=$round 80ms',
              lacquer: label == '精选',
              screenshot: round == 0 && label == '消息'
                  ? 'fixture-${brightness.name}-messages-80ms.png'
                  : null,
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        }
      },
    );

    testWidgets(
      'cinnabar $brightness directory inserts the count only after a successful retry',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final first = Completer<List<ForumCategory>>();
        final retry = Completer<List<ForumCategory>>();
        var requests = 0;
        await tester.pumpWidget(
          _app(
            ForumIndexView(
              loadForums: (refresh) {
                requests++;
                expect(refresh, requests > 1);
                return requests == 1 ? first.future : retry.future;
              },
            ),
            brightness: brightness,
          ),
        );
        final title = find.descendant(
          of: find.byType(TabHeader),
          matching: find.text('版块'),
        );
        expect(title, findsOneWidget);
        final origin = tester.getTopLeft(title);
        Future<void> check(String phase, {bool loaded = false}) async {
          expect(title, findsOneWidget, reason: phase);
          expect(
            tester.getTopLeft(title),
            loaded ? origin.translate(0, 20) : origin,
            reason: phase,
          );
          await _expectTabTop(
            tester,
            '$brightness forum $phase',
            lacquer: false,
          );
        }

        await check('loading');
        await tester.pump(const Duration(milliseconds: 200));
        await check('delayed');
        first.completeError(StateError('offline fixture'));
        await tester.pump();
        await check('failure first frame');
        await tester.pumpAndSettle();
        expect(find.text('加载失败'), findsOneWidget);
        await check('failure settled');
        await tester.tap(find.text('重试'));
        await tester.pump();
        expect(requests, 2);
        await check('retry waiting');
        retry.complete([
          ForumCategory(
            name: '本地分区',
            forums: [Forum(fid: 1, name: '本地版块')],
          ),
        ]);
        await tester.pump();
        // FutureBuilder still has its waiting snapshot on this frame.
        await check('success first frame');
        await tester.pump(const Duration(milliseconds: 80));
        await check('success intermediate', loaded: true);
        await tester.pumpAndSettle();
        expect(find.text('本地版块'), findsOneWidget);
        await check('success settled', loaded: true);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('collapsed forums then first visit to messages still paints', (
    tester,
  ) async {
    final messages = _FakeMessages();
    await _pumpShell(tester, messages);

    // 复现真机灰屏序列：打开版块并滚到大标题收起，再首次切到消息
    await _tapTab(tester, '版块');
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -650),
    );
    await tester.pumpAndSettle();
    await _tapTab(tester, '消息');

    expect(find.text('消息'), findsWidgets);
    final rows = await _sampleRows(tester);
    // 消息页大标题区应为纸色
    _expectNotGrey('title band', rows[1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('alternating message segments in tab mode keeps painting', (
    tester,
  ) async {
    // 真机现场:一级页形态下交替点 提醒/私信 数轮后整页单色灰——
    // 根因是显式 controller swap 让普通 position attach 进 NestedScrollView
    // 内层控制器(框架断言,release 下 as 强转抛错炸帧)。
    // 两段各自保留滚动控制器，共用顶栏，切换不交换 position。
    final messages = _FakeMessages();
    await _pumpShell(tester, messages);
    await _tapTab(tester, '消息');

    for (var round = 0; round < 4; round++) {
      for (final segment in ['私信', '提醒']) {
        await tester.tap(find.text(segment).hitTestable().first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 300));
        final error = tester.takeException();
        if (error != null) fail('segment=$segment round=$round threw: $error');
      }
    }
    final rows = await _sampleRows(tester);
    _expectNotGrey('after alternating segments', rows[2]);

    // 切换协调仍在:列表上滑,大标题跟随收起
    final list = find.byType(CustomScrollView).hitTestable().first;
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    final controller = tester.widget<CustomScrollView>(list).controller!;
    expect(controller.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('rapid tab cycling keeps every destination painted', (
    tester,
  ) async {
    final messages = _FakeMessages();
    await _pumpShell(tester, messages);

    for (var round = 0; round < 3; round++) {
      for (final label in ['版块', '消息', '我的', '精选']) {
        await tester.tap(
          find.descendant(
            of: find.byType(AppBottomNavigation),
            matching: find.text(label),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 200));
        final rows = await _sampleRows(tester);
        _expectNotGrey('$label round $round full frame', rows[2]);
        expect(tester.takeException(), isNull);
      }
    }
  });
}
