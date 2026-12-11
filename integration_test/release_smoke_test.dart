// 发版前在 iOS 模拟器上跑的冒烟：继续读落位、帖内搜索、评分刻度。
// flutter test integration_test/release_smoke_test.dart -d <模拟器>
import 'package:chh_app/core/reading_prefs.dart';
import 'package:chh_app/data/thread_read_index.dart';
import 'package:chh_app/design/reading.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/widgets/rating_preview_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _tid = 881001;

Post _post(int floor) => Post(
  pid: 1000 + floor,
  floor: floor,
  author: 'user$floor',
  authorUid: '$floor',
  timeRaw: '2026-12-10 10:00',
  content: [TextBlock('第$floor楼：${'这是一段较长的正文，用来检查真机上的排版、滚动和落位。' * 4}')],
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('quiet resume lands on the stored floor and search finds text', (
    tester,
  ) async {
    final prefs = ReadingPrefsController(directory: () async => null);
    addTearDown(prefs.dispose);
    await prefs.set(const ReadingPrefs(commentMode: CommentViewMode.floors));
    final posts = [for (var floor = 1; floor <= 40; floor++) _post(floor)];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: ReadingScope(
          controller: prefs,
          child: ThreadDetailPage(
            tid: _tid,
            title: '发版冒烟',
            initialThreaded: false,
            debugResumePosition: const ThreadReadPosition(
              stream: ThreadReadPositionStream.thread,
              pid: 1020,
              floor: 20,
              page: 1,
              ratio: 0,
              at: 20,
            ),
            loadPage: (number, _, _) async => ThreadDetail(
              tid: _tid,
              fid: 10,
              title: '发版冒烟',
              replyCount: posts.length - 1,
              posts: posts,
              page: const PageInfo(current: 1, hasNext: false),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    final marker = find.text('上次读到这里');
    expect(marker, findsOneWidget);
    // The stored floor follows the marker, near the top of the screen.
    final floor20 = find.textContaining('第20楼：');
    expect(floor20, findsWidgets);
    final markerTop = tester.getTopLeft(marker).dy;
    expect(
      markerTop,
      lessThan(
        tester.view.physicalSize.height / tester.view.devicePixelRatio / 3,
      ),
    );
    expect(tester.getTopLeft(floor20.first).dy, greaterThan(markerTop));

    await tester.tap(find.byTooltip('帖内搜索'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    final field = find.descendant(
      of: find.byKey(const ValueKey('thread-search-field')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, '第33楼');
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('找到 1 处'), findsOneWidget);
  });

  testWidgets('rating scale picks, drags and steps without sending', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () =>
                    showRatingPreviewSheet(context, tid: _tid, post: _post(3)),
                child: const Text('打开评分'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开评分'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('评给'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rating-cell-3')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('评后剩 27'), findsOneWidget);
    // Drag across the scale to its top end.
    final scale = find.byKey(const ValueKey('interaction-score'));
    await tester.timedDrag(
      scale,
      Offset(tester.getSize(scale).width, 0),
      const Duration(milliseconds: 400),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('评后剩 25'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rating-preview-1')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('rating-cell-12')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('rating-step-up')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('评后剩 77'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('interaction-send')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text(ratingPreviewNotSent), findsOneWidget);
  });
}
