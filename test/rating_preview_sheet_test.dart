import 'package:chh_app/data/post_interaction_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/models/post_interaction.dart';
import 'package:chh_app/widgets/post_action_menu.dart';
import 'package:chh_app/widgets/rating_preview_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _post = Post(pid: 20, floor: 2, author: '测试作者', timeRaw: '', content: []);

Future<void> _host(
  WidgetTester tester,
  Future<void> Function(BuildContext) open,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => open(context),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the test build offers the sample when rating is not allowed', (
    tester,
  ) async {
    PostMenuAction? selected;
    await _host(tester, (context) async {
      selected = await showPostActionMenu(
        context,
        post: _post,
        opening: false,
        loggedIn: true,
        blocked: false,
        isSelf: false,
        ratingPreview: true,
        checkRating: () async => throw const PostInteractionException(
          PostResult(PostResultKind.permissionDenied, '没有权限'),
        ),
      );
    });
    expect(find.text('此楼层无评分权限，测试包可看示例'), findsOneWidget);
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    expect(selected, PostMenuAction.ratingPreview);
  });

  testWidgets('a rating the account can make still opens the real form', (
    tester,
  ) async {
    PostMenuAction? selected;
    await _host(tester, (context) async {
      selected = await showPostActionMenu(
        context,
        post: _post,
        opening: false,
        loggedIn: true,
        blocked: false,
        isSelf: false,
        ratingPreview: true,
        checkRating: () async => PostRateForm(
          tid: 10,
          pid: 20,
          action: Uri(),
          pageUrl: Uri(),
          formhash: 'fixture',
          scoreTypes: const [
            RateScoreType(
              fieldName: 'score1',
              label: '邪恶指数',
              min: -4,
              max: 4,
              remaining: 4,
            ),
          ],
        ),
      );
    });
    expect(find.textContaining('测试包'), findsNothing);
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    expect(selected, PostMenuAction.rating);
  });

  testWidgets('the sample sheet switches ranges and never sends', (
    tester,
  ) async {
    await _host(
      tester,
      (context) => showRatingPreviewSheet(context, tid: 10, post: _post),
    );
    expect(find.text('测试包示例，不会发送到论坛'), findsOneWidget);
    // The sample chips hug their labels instead of each filling a row.
    for (var i = 0; i < 4; i++) {
      expect(
        tester.getSize(find.byKey(ValueKey('rating-preview-$i'))).width,
        lessThan(195),
      );
    }
    expect(find.byKey(const ValueKey('rating-cell--5')), findsOneWidget);
    expect(find.byKey(const ValueKey('rating-cell-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('rating-step-up')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rating-cell-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('interaction-send')));
    await tester.pumpAndSettle();
    expect(find.text(ratingPreviewNotSent), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rating-preview-1')));
    await tester.pumpAndSettle();
    expect(find.text(ratingPreviewNotSent), findsNothing);
    expect(find.byKey(const ValueKey('rating-step-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('rating-cell-30')), findsOneWidget);
    expect(find.byKey(const ValueKey('rating-cell--5')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rating-preview-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rating-cell--30')), findsOneWidget);
    expect(find.byKey(const ValueKey('rating-cell-30')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rating-preview-3')));
    await tester.pumpAndSettle();
    expect(find.text('额度剩 6'), findsOneWidget);
    expect(find.textContaining('今日还可评 6 分'), findsOneWidget);
  });
}
