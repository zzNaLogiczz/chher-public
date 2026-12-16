import 'dart:async';

import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/icons.dart';
import 'package:chh_app/design/list_end_tokens.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/ui/chrome_button.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/parser/thread_list_parser.dart';
import 'package:chh_app/models/thread_list_time.dart';
import 'package:chh_app/models/thread_sort.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/pages/forum_threads_page.dart';
import 'package:chh_app/ui/picker.dart';
import 'package:chh_app/ui/plain_rows.dart';
import 'package:chh_app/widgets/browse_controls.dart';
import 'package:chh_app/widgets/browse_thread_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThreadSummary _thread(int id, {String? last}) => ThreadSummary(
  tid: id,
  title: '本地帖子 $id',
  author: '测试读者',
  replies: 12,
  views: 120,
  typeName: '硬件',
  lastPostTimeRaw: last,
);

class _Forums extends ForumRepository {
  _Forums() : super(ChhClient(fetchers: []));
  Completer<ThreadListPage>? pendingSort;
  int reads = 0;
  List<ThreadType> types = const [ThreadType(typeid: 101, name: '硬件')];
  @override
  Future<List<ThreadType>> threadTypes(int fid, {bool refresh = false}) async =>
      types;
  @override
  Future<ThreadListPage> threadList(
    int fid, {
    int page = 1,
    int? typeid,
    String? filter,
    String? orderby,
    bool refresh = false,
  }) async {
    reads++;
    if (orderby == 'dateline' && pendingSort != null) {
      return pendingSort!.future;
    }
    return result;
  }

  ThreadListPage get result => ThreadListPage(
    threads: [for (var n = 0; n < 80; n++) _thread(n)],
    page: const PageInfo(current: 1, hasNext: false),
  );
}

Future<void> _phone(WidgetTester tester, {double width = 390}) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _forum(
  WidgetTester tester,
  _Forums repo,
  int fid, {
  double width = 390,
  double textScale = 1,
}) async {
  await _phone(tester, width: width);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: ForumThreadsPage(fid: fid, title: '硬件讨论', repository: repo),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pick(
  WidgetTester tester,
  Finder control,
  String value, {
  bool pendingContent = false,
}) async {
  await tester.tap(control);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pump(const Duration(milliseconds: 200));
  if (pendingContent) {
    // Settle the picker while the pending list keeps breathing.
    await tester.pump(const Duration(seconds: 1));
  } else {
    await tester.pumpAndSettle();
  }
}

void main() {
  test('全站置顶只接受源站标记，不按顺序猜测', () {
    final rows = parseThreadList(
      '''<table>
      <tbody id="stickthread_91001"><tr><th><a class="xst">示例甲</a></th></tr></tbody>
      <tbody id="stickthread_91002"><tr><th><i title="全局置顶"></i><a class="xst">示例乙</a></th></tr></tbody></table>''',
    ).threads;
    expect(rows.map((row) => row.siteSticky), [false, true]);
  });
  for (final bottomInset in [0.0, 34.0]) {
    testWidgets('forum footer follows the final card with inset $bottomInset', (
      tester,
    ) async {
      tester.view.padding = FakeViewPadding(bottom: bottomInset);
      tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await _forum(tester, _Forums(), 2105);
      final marker = find.text('没有更多了');
      final scroll = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(marker, 500, scrollable: scroll);
      final position = tester.state<ScrollableState>(scroll).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();

      final row = find.byKey(const ValueKey('forum-card-79'));
      final meta = find.descendant(of: row, matching: find.text('测试读者'));
      expect(
        find.ancestor(of: marker, matching: find.byType(ForumThreadCardSlice)),
        findsNothing,
      );
      final markerRect = tester.getRect(marker);
      final cardBottom = tester.getRect(row).bottom;
      expect(cardBottom - tester.getRect(meta).bottom, closeTo(16, 1));
      expect(
        markerRect.top - cardBottom,
        closeTo(ListEndTokens.markerGap, .01),
      );
      expect(
        844 - bottomInset - markerRect.bottom,
        closeTo(ListEndTokens.navigationGap + ListEndTokens.markerGap, .01),
      );
      expect(find.byTooltip('发帖').hitTestable(), findsNothing);
    });
  }

  testWidgets(
    'category filter is a navigation icon and sorting belongs to the list',
    (tester) async {
      await _forum(tester, _Forums(), 2103);
      final category = find.byTooltip('分类筛选');
      expect(find.byType(PickerButton<int>), findsNothing);
      expect(find.byKey(const ValueKey('forum-filters')), findsNothing);
      expect(tester.getSize(category).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(category).width, greaterThanOrEqualTo(44));
      final icon = find.descendant(
        of: category,
        matching: find.byIcon(AppIcons.filter),
      );
      expect(tester.widget<Icon>(icon).color, AppTokens.light.text);
      expect(
        tester
            .widget<ChromeGroup>(find.byType(ChromeGroup))
            .items
            .first
            .selected,
        isFalse,
      );
      final paintedBackgrounds = tester
          .widgetList<DecoratedBox>(
            find.descendant(of: category, matching: find.byType(DecoratedBox)),
          )
          .where(
            (box) =>
                box.decoration is BoxDecoration &&
                (box.decoration as BoxDecoration).color != null,
          );
      expect(paintedBackgrounds, isEmpty);
      expect(
        tester
            .widget<ChromeGroup>(find.byType(ChromeGroup))
            .items
            .map((item) => item.tooltip),
        ['分类筛选', '搜索帖子', '收藏版块'],
      );
      await tester.tap(category);
      await tester.pumpAndSettle();
      expect(find.text('选择分类'), findsOneWidget);
      await tester.tap(find.text('硬件').last);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.widget<Icon>(icon).color, AppTokens.light.accent);
      expect(
        tester
            .widget<ChromeGroup>(find.byType(ChromeGroup))
            .items
            .first
            .selected,
        isTrue,
      );
      await _pick(tester, category, '全部分类');
      expect(tester.widget<Icon>(icon).color, AppTokens.light.text);
      expect(
        tester
            .widget<ChromeGroup>(find.byType(ChromeGroup))
            .items
            .first
            .selected,
        isFalse,
      );
      expect(find.byType(PickerButton<ThreadSort>), findsOneWidget);
      final sort = find.byTooltip('排序');
      expect(tester.getSize(sort).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(sort).width, greaterThanOrEqualTo(44));
      await tester.tap(sort);
      await tester.pumpAndSettle();
      expect(find.text('排序方式'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('forums without categories do not reserve a filter header', (
    tester,
  ) async {
    await _forum(tester, _Forums()..types = const [], 2107);
    expect(find.byKey(const ValueKey('forum-filters')), findsNothing);
    expect(find.byType(PickerButton<int>), findsNothing);
    expect(find.byTooltip('排序').hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<ChromeGroup>(find.byType(ChromeGroup))
          .items
          .map((item) => item.tooltip),
      ['分类筛选', '搜索帖子', '收藏版块'],
    );
    expect(
      tester
          .widget<ChromeGroup>(find.byType(ChromeGroup))
          .items
          .first
          .onPressed,
      isNull,
    );
    expect(
      tester.widget<BrowseScaffold>(find.byType(BrowseScaffold)).pinnedHeader,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 320.0]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        '${width}dp and ${textScale}x retain reachable category and sorting',
        (tester) async {
          await _forum(
            tester,
            _Forums(),
            2104,
            width: width,
            textScale: textScale,
          );
          for (final control in [
            find.byTooltip('分类筛选'),
            find.byTooltip('排序'),
            find.byTooltip('搜索帖子'),
            find.byTooltip('收藏版块'),
          ]) {
            expect(tester.getSize(control).height, greaterThanOrEqualTo(44));
            expect(tester.getSize(control).width, greaterThanOrEqualTo(44));
            expect(control.hitTestable(), findsOneWidget);
          }
          for (final item
              in tester.widget<ChromeGroup>(find.byType(ChromeGroup)).items) {
            expect(item.onPressed, isNotNull);
          }
          expect(find.text('硬件讨论'), findsWidgets);
          for (final title in find.text('硬件讨论').evaluate()) {
            expect(
              tester.getSize(find.byWidget(title.widget)).width,
              greaterThan(0),
            );
          }
          await _pick(tester, find.byTooltip('分类筛选'), '硬件');
          expect(
            tester
                .widget<ChromeGroup>(find.byType(ChromeGroup))
                .items
                .first
                .selected,
            isTrue,
          );
          await _pick(tester, find.byTooltip('排序'), '最新发布');
          expect(
            tester
                .widget<PickerButton<ThreadSort>>(
                  find.byType(PickerButton<ThreadSort>),
                )
                .value,
            ThreadSort.posted,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final width in [390.0, 320.0]) {
    testWidgets(
      'short and long categories retain reachable sorting at $width',
      (tester) async {
        final repo = _Forums()
          ..types = const [
            ThreadType(typeid: 101, name: '硬件'),
            ThreadType(typeid: 102, name: '机箱风道与水冷散热深度讨论区'),
          ];
        await _forum(tester, repo, width == 390 ? 2105 : 2106, width: width);
        final sort = find.byTooltip('排序');
        final originalSort = tester.getRect(sort);
        for (final category in ['机箱风道与水冷散热深度讨论区', '硬件', '全部分类']) {
          await _pick(tester, find.byTooltip('分类筛选'), category);
          expect(sort.hitTestable(), findsOneWidget);
          if (category == '全部分类') {
            expect(tester.getRect(sort).top, closeTo(originalSort.top, .1));
          } else {
            expect(tester.getRect(sort).top, greaterThan(originalSort.top));
            expect(
              find.byKey(const ValueKey('forum-filter-clear')).hitTestable(),
              findsOneWidget,
            );
          }
          expect(tester.getRect(sort).left, closeTo(originalSort.left, .1));
          expect(tester.getRect(sort).size, originalSort.size);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('user scroll hides compose and reverse scroll restores it', (
    tester,
  ) async {
    await _forum(tester, _Forums(), 2101);
    final transform = find.byKey(const ValueKey('forum-compose-visibility'));
    expect(tester.widget<Transform>(transform).transform.storage[13], 0);
    final button = tester.getSize(find.byTooltip('发帖'));
    expect(button.height, 48);
    expect(button.width, greaterThan(button.height));
    expect(find.text('发帖'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('发帖'), findsOneWidget);
    semantics.dispose();
    await tester.drag(find.byType(ListView), const Offset(0, -550));
    await tester.pumpAndSettle();
    expect(tester.widget<Transform>(transform).transform.storage[13], 100);
    expect(find.byTooltip('发帖').hitTestable(), findsNothing);
    final reverse = await tester.startGesture(
      tester.getCenter(find.byType(ListView)),
    );
    await reverse.moveBy(const Offset(0, 25));
    await tester.pump();
    await reverse.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(
      tester.widget<Transform>(transform).transform.storage[13],
      inExclusiveRange(0, 100),
    );
    await reverse.moveBy(const Offset(0, 175));
    await reverse.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Transform>(transform).transform.storage[13], 0);
    expect(find.byTooltip('发帖').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'category navigation stays pinned while list sorting scrolls with content',
    (tester) async {
      final repo = _Forums();
      await _forum(tester, repo, 2102);
      final category = find.byTooltip('分类筛选');
      final pinned = tester.getRect(category);
      void expectPinned() {
        expect(tester.getRect(category), pinned);
      }

      await tester.drag(find.byType(ListView), const Offset(0, -550));
      await tester.pumpAndSettle();
      expectPinned();
      expect(find.byTooltip('排序').hitTestable(), findsNothing);
      await tester.drag(find.byType(ListView), const Offset(0, 1200));
      await tester.pumpAndSettle();
      expectPinned();
      expect(find.byTooltip('排序').hitTestable(), findsOneWidget);
      repo.pendingSort = Completer<ThreadListPage>();
      await _pick(tester, find.byTooltip('排序'), '最新发布', pendingContent: true);
      expect(repo.pendingSort!.isCompleted, isFalse);
      expectPinned();
      repo.pendingSort!.complete(repo.result);
      await tester.pumpAndSettle();
      expectPinned();
      await _pick(tester, find.byTooltip('分类筛选'), '硬件');
      expectPinned();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'date sections continue across pagination without inventing unknown dates',
    (tester) async {
      await _phone(tester);
      final now = DateTime(2026, 11, 4, 12);
      final reads = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: BrowseScaffold(
            title: '分组列表',
            body: BrowseThreadList(
              loader: (page, {bool refresh = false}) async {
                reads.add(page);
                return Paged(
                  items: page == 1
                      ? [
                          _thread(1, last: '2026-11-04 10:30'),
                          _thread(2, last: '2026-11-04 09:30'),
                        ]
                      : [
                          _thread(3, last: '2026-11-04 08:30'),
                          _thread(4, last: '2026-11-03 18:30'),
                          _thread(5),
                        ],
                  page: PageInfo(current: page, hasNext: page == 1),
                );
              },
              sectionLabel: (thread) => ThreadListTime.of(
                thread,
                ThreadSort.latest,
                now: now,
              ).section,
              itemBuilder: (_, thread) => ThreadRow(thread: thread),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var n = 0; n < 4 && !reads.contains(2); n++) {
        await tester.drag(find.byType(ListView), const Offset(0, -250));
        await tester.pumpAndSettle();
      }
      expect(reads, [1, 2]);
      // This small fixture remains entirely laid out in the viewport/cache.
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('昨天'), findsOneWidget);
      expect(find.text('更早'), findsNothing);
      expect(find.text('本地帖子 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a thousand rows remain lazy while scrolling', (tester) async {
    await _phone(tester);
    final built = <int>{};
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: BrowseScaffold(
          title: '长列表',
          body: BrowseThreadList(
            loader: (page, {bool refresh = false}) async => Paged(
              items: [for (var n = 0; n < 1000; n++) _thread(n)],
              page: const PageInfo(current: 1, hasNext: false),
            ),
            itemBuilder: (_, thread) {
              built.add(thread.tid);
              return ThreadRow(thread: thread);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(built.length, lessThan(40));
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(built.length, lessThan(60));
    expect(built.length, greaterThan(5));
    expect(tester.takeException(), isNull);
  });
}
