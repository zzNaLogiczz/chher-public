import 'package:chh_app/design/theme.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the name takes the free line before the time shrinks it', (
    tester,
  ) async {
    for (final scale in [1.0, 1.3]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 390,
                    child: PostCard.header(
                      post: const Post(
                        pid: 101,
                        floor: 3,
                        author: 'xavi',
                        authorGroupId: 48,
                        timeRaw: '12:34',
                        content: [],
                      ),
                      isOpening: false,
                      commentStyle: true,
                      onMore: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final name = find.text('xavi');
      final painter = TextPainter(
        text: TextSpan(
          text: 'xavi',
          style: DefaultTextStyle.of(
            tester.element(name),
          ).style.merge(tester.widget<Text>(name).style),
        ),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.linear(scale),
        maxLines: 1,
      )..layout();
      expect(
        tester.getSize(name).width,
        greaterThanOrEqualTo(painter.width - .5),
        reason: 'scale $scale',
      );
      painter.dispose();
      expect(tester.takeException(), isNull);
    }
  });
}
