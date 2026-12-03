import 'dart:async';

import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/ui/reading_bar.dart';
import 'package:chh_app/widgets/anchored_reading_list.dart';
import 'package:chh_app/widgets/image_stack_gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inline_forum_parser.dart';

const _firstPhoto = 'https://example.invalid/photo-first.png';
const _secondPhoto = 'https://example.invalid/photo-second.png';
const _body = 'First-screen body';
const _after = 'Text after the gallery';
const _frame = Duration(microseconds: 8333);

class _Forum extends ChhFetcher {
  final response = Completer<ChhResponse>();
  int requests = 0;

  @override
  String get name => 'offline thread viewport';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) {
    requests++;
    return response.future;
  }
}

void main() {
  testWidgets(
    'staged cold and cached entry keep the body and finish the reader',
    (tester) async {
      tester.view.physicalSize = const Size(360, 792);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final forum = _Forum();
      final repository = ForumRepository(
        ChhClient(
          fetchers: [forum],
          threadRequestInterval: Duration.zero,
          dispatchParser: parseForumInline,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  AppEdgeGesturePageRoute<void>(
                    builder: (_) => ThreadDetailPage(
                      tid: 42042,
                      title: 'Offline viewport',
                      repository: repository,
                      observedReplies: 2,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      final gallery = find.byType(ImageStackGallery);
      final body = find.text(_body);
      final list = find.byType(AnchoredReadingList);
      final reader = find.byType(ThreadDetailPage);
      final enteringReader = find.byType(ThreadDetailPage, skipOffstage: false);
      final html =
          '''
<html><body><div id="wp"><h1 id="thread_subject">Offline viewport</h1>
<div id="postlist">
<table id="pid101"><tr><td>
<div class="authi"><strong><a href="space-uid-10.html">Opening author</a></strong></div>
<a id="postnum101">楼主</a></td><td id="postmessage_101">
<p>$_body</p>
<img src="$_firstPhoto" width="1200" height="900">
<img src="$_secondPhoto" width="1200" height="900">
<p>$_after</p></td></tr></table>
<table id="pid102"><tr><td><div class="authi"><strong><a href="space-uid-20.html">Reader A</a></strong></div>
<a id="postnum102">2#</a></td><td id="postmessage_102">First reply</td>
</tr></table>
<table id="pid103"><tr><td><div class="authi"><strong><a href="space-uid-30.html">Reader B</a></strong></div>
<a id="postnum103">3#</a></td><td id="postmessage_103">Second reply</td>
</tr></table></div></div></body></html>
''';
      for (final warm in [false, true]) {
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pump(_frame);
        if (!warm) {
          final animation = ModalRoute.of(
            tester.element(enteringReader),
          )!.animation!;
          for (var i = 0; i < 90 && !animation.isCompleted; i++) {
            await tester.pump(_frame);
          }
          expect(animation.isCompleted, isTrue);
          await tester.pump(_frame);
          expect(body, findsNothing);
          expect(forum.requests, 1);
          forum.response.complete(ChhResponse(200, html));
          await tester.pump(_frame);
          expect(body, findsOneWidget);
          expect(gallery, findsNothing);
        } else {
          await tester.pump(_frame);
          expect(body, findsOneWidget);
        }
        final initialBody = tester.widget(body);
        await tester.pumpAndSettle();

        expect(tester.widget(body), same(initialBody));
        expect(tester.widget<ImageStackGallery>(gallery).urls, [
          _firstPhoto,
          _secondPhoto,
        ]);
        expect(find.byType(ReadingBar), findsOneWidget);
        final scroll = tester.widget<AnchoredReadingList>(list).controller;
        final position = scroll.position;
        tester.view.padding = FakeViewPadding(top: warm ? 10 : 8);
        await tester.pumpAndSettle();
        expect(scroll.position, same(position));
        for (var i = 0; i < 5 && scroll.position.extentAfter > 0; i++) {
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
        }
        expect(find.text(_after), findsOneWidget);
        expect(find.text('First reply'), findsOneWidget);
        expect(find.text('Second reply'), findsOneWidget);
        expect(forum.requests, 1);

        Navigator.of(tester.element(reader)).pop();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
  );
}
