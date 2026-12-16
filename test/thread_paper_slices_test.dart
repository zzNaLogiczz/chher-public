import 'package:chh_app/design/thread_page_tokens.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'threaded_thread_page_test.dart' as fixture;

const _corner = Radius.circular(ThreadPageTokens.cardRadius);

bool _paper(Widget widget) {
  if (widget is! DecoratedBox) return false;
  final decoration = widget.decoration;
  if (decoration is! BoxDecoration) return false;
  final type = decoration.runtimeType.toString();
  return type == '_Slice' ||
      (type == '_Finish' &&
          decoration.borderRadius == BorderRadius.circular(_corner.x));
}

void main() {
  testWidgets(
    'opening and comments sit on the page; only the last comment keeps the end inset',
    (tester) async {
      await fixture.pump(
        tester,
        ThreadDetailPage(
          preloadPages: 1,
          tid: 123,
          title: '示例讨论',
          // Enough floors that preparing entries spans several frames while
          // the first rows are already on screen.
          loadPage: (_, _, _) async =>
              fixture.page([for (var n = 1; n <= 60; n++) fixture.post(n)]),
        ),
      );
      final papers = find.byWidgetPredicate(_paper);
      for (final n in [1, 2, 3]) {
        expect(
          find.ancestor(
            of: find.text('正文$n', findRichText: true),
            matching: papers,
          ),
          findsNothing,
        );
      }
      Iterable<Padding> tails() => tester
          .widgetList<Padding>(find.byType(Padding))
          .where(
            (p) =>
                p.padding ==
                const EdgeInsets.only(bottom: ThreadPageTokens.commentsBottom),
          );
      // Rows are built while the first read is still preparing entries; none
      // of them may keep the closing inset of the true last floor.
      expect(find.text('正文60', findRichText: true), findsNothing);
      expect(tails(), isEmpty);
      await fixture.bottom(tester);
      expect(tails(), hasLength(1));
      expect(
        find.ancestor(
          of: find.text('正文60', findRichText: true),
          matching: find.byWidget(tails().single),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
