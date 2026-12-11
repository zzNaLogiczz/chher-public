import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/search/thread_search.dart';
import 'package:chh_app/search/thread_search_highlight.dart';
import 'package:chh_app/search/thread_search_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThreadSearchHit hit(
  int floor, {
  ThreadSearchHitKind kind = .text,
  String source = 'power supply',
}) => ThreadSearchHit(
  pid: floor,
  floor: floor,
  page: 1,
  kind: kind,
  author: 'author$floor',
  timeRaw: '2026-12-01 12:00',
  source: source,
);

void main() {
  Future<void> mount(
    WidgetTester tester,
    Widget sheet, {
    double keyboard = 0,
  }) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light, AppearanceStyle.cinnabar),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: SearchKeyboardInset(
              bottom: keyboard,
              child: Stack(
                children: [
                  Positioned(left: 0, right: 0, bottom: 0, child: sheet),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ThreadSearchSheet sheet({
    String query = 'power',
    List<ThreadSearchHit> hits = const [],
    int selected = -1,
    ThreadSearchSheetHeight height = .half,
    ThreadSearchProgress progress = const ThreadSearchProgress(.complete),
    int? positionFloor,
    int? lastFloor,
    ValueChanged<int>? onSelect,
    VoidCallback? onDismiss,
    ValueChanged<ThreadSearchSheetHeight>? onHeightChanged,
  }) => ThreadSearchSheet(
    query: query,
    onChanged: (_) {},
    onSubmit: () {},
    onDismiss: onDismiss ?? () {},
    progress: progress,
    hits: hits,
    selected: selected,
    height: height,
    onHeightChanged: onHeightChanged,
    positionFloor: positionFloor,
    lastFloor: lastFloor,
    floorsPerPage: 30,
    onSelect: onSelect ?? (_) {},
    onPrevious: () {},
    onNext: () {},
    onRetry: () {},
  );

  testWidgets('opens focused on an opaque surface with an empty list', (
    tester,
  ) async {
    await mount(tester, sheet(query: '', height: .input));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
    expect(field.decoration!.filled, isFalse);
    expect(field.decoration!.focusedBorder, InputBorder.none);
    expect(find.text('搜索本帖'), findsOneWidget);
    // An empty query is not a search that found nothing.
    expect(find.textContaining('整帖都没有'), findsNothing);
    expect(find.textContaining('没有找到'), findsNothing);
    final context = tester.element(find.byType(ThreadSearchSheet));
    final surface = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('thread-search-surface')),
    );
    final decoration = surface.decoration as BoxDecoration;
    expect(decoration.color, AppTokens.of(context).surface);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('thread-search-surface'))).dy,
      closeTo(844 - 560, 1),
    );
  });

  testWidgets('a query with no hits says so with the word', (tester) async {
    await mount(tester, sheet(query: 'nas'));
    expect(find.text('没有找到'), findsOneWidget);
    expect(find.textContaining('整帖都没有「nas」'), findsOneWidget);
  });

  testWidgets('tapping a hit after the position row selects that hit', (
    tester,
  ) async {
    final selected = <int>[];
    await mount(
      tester,
      sheet(hits: [hit(29)], positionFloor: 6, onSelect: selected.add),
    );
    expect(find.text('当前位置 #6'), findsOneWidget);
    await tester.tap(find.text('#29'));
    expect(selected, [0]);
  });

  testWidgets('finished scan counts the real last floor, never 1200', (
    tester,
  ) async {
    await mount(tester, sheet(hits: [hit(29)], lastFloor: 49));
    expect(find.text('找到 1 处'), findsOneWidget);
    expect(find.text('已搜完全部 49 楼'), findsOneWidget);
    expect(find.textContaining('1200'), findsNothing);
  });

  testWidgets('scanning names the floors being read', (tester) async {
    await mount(
      tester,
      sheet(
        hits: const [],
        progress: const ThreadSearchProgress(.scanning, currentPage: 32),
      ),
    );
    expect(find.text('还没找到'), findsOneWidget);
    expect(find.text('正在搜 931–960 楼'), findsOneWidget);
    expect(find.textContaining('正在往后找'), findsOneWidget);
  });

  testWidgets('selection exposes stepper and disables exhausted ends', (
    tester,
  ) async {
    await mount(
      tester,
      sheet(hits: [hit(20), hit(40)], selected: 0, positionFloor: 30),
    );
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('#20'), findsWidgets);
    final previous = tester.widget<InkWell>(
      find.byKey(const ValueKey('thread-search-previous')),
    );
    final next = tester.widget<InkWell>(
      find.byKey(const ValueKey('thread-search-next')),
    );
    expect(previous.onTap, isNull);
    expect(next.onTap, isNotNull);
  });

  testWidgets('results stay above the keyboard in the input state', (
    tester,
  ) async {
    await mount(
      tester,
      sheet(hits: [for (var i = 1; i <= 12; i++) hit(i * 10)], height: .input),
      keyboard: 300,
    );
    final list = tester.getRect(find.byType(CustomScrollView));
    expect(list.bottom, lessThanOrEqualTo(844 - 300 + 1));
    expect(list.height, greaterThan(100));
  });

  testWidgets('snippet starts near the match and colours it', (tester) async {
    const long = '这是一段很长很长很长很长很长很长很长很长的开头，然后才提到 power 这个词';
    await mount(tester, sheet(hits: [hit(8, source: long)]));
    final rich = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .firstWhere((text) => text.contains('power'));
    expect(rich, startsWith('…'));
    expect(rich, isNot(contains('这是一段')));
  });

  testWidgets('floor jump row leads with the jump', (tester) async {
    await mount(
      tester,
      sheet(
        query: '128',
        hits: [
          const ThreadSearchHit(
            pid: 128,
            floor: 128,
            page: 5,
            kind: .floorJump,
            author: 'someone',
            source: 'first line\nsecond line',
          ),
        ],
      ),
    );
    expect(find.text('跳到 #128'), findsOneWidget);
    expect(find.text('first line'), findsOneWidget);
  });

  testWidgets('dragging down without a selection closes the sheet', (
    tester,
  ) async {
    var dismissed = false;
    await mount(
      tester,
      sheet(hits: [hit(20)], onDismiss: () => dismissed = true),
    );
    await tester.fling(
      find.byKey(const ValueKey('thread-search-handle')),
      const Offset(0, 120),
      800,
    );
    await tester.pump();
    expect(dismissed, isTrue);
  });

  testWidgets('handle switches between mini and half after selection', (
    tester,
  ) async {
    ThreadSearchSheetHeight height = .mini;
    await mount(
      tester,
      sheet(
        hits: [hit(20), hit(40)],
        selected: 0,
        height: height,
        onHeightChanged: (value) => height = value,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('thread-search-handle')));
    await tester.pump();
    expect(height, ThreadSearchSheetHeight.half);
  });

  test('body and comment highlights use search scope', () {
    const highlight = SearchHighlight(
      terms: ['power'],
      currentSource: 'comment power',
    );
    const base = TextStyle();
    final span = highlightedTextSpan('body power', base, highlight);
    expect(
      span.children!.map((child) => child.toPlainText()),
      contains('power'),
    );
    final current = highlightedTextSpan(
      'comment power',
      base,
      highlight,
      currentStyle: base.copyWith(backgroundColor: Colors.red),
    );
    final currentChild = current.children!.last;
    expect(
      currentChild.style?.backgroundColor?.toARGB32(),
      Colors.red.toARGB32(),
    );
  });

  test(
    'author hits preview the post text, comment hits name the commenter',
    () {
      const post = Post(
        pid: 3,
        floor: 3,
        author: 'Hulu',
        timeRaw: '2026-12-11 09:53',
        content: [TextBlock('读书一般也可以考个编制')],
        comments: [
          PostComment(
            author: '路人',
            text: 'power 不够',
            timeRaw: '2026-12-11 10:00',
          ),
        ],
      );
      final byAuthor = firstHit(post, 1, searchTerms('hulu'))!;
      expect(byAuthor.kind, ThreadSearchHitKind.author);
      expect(byAuthor.previewText, '读书一般也可以考个编制');
      final byComment = firstHit(post, 1, searchTerms('power'))!;
      expect(byComment.author, '路人');
      expect(byComment.timeRaw, '2026-12-11 10:00');
    },
  );
}
