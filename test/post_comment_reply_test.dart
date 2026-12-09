import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/parser/space_parser.dart';
import 'package:chh_app/data/post_interaction_repository.dart';
import 'package:chh_app/models/post_interaction.dart';
import 'package:chh_app/widgets/post_feedback.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Post _post({Uri? commentUrl}) => Post(
  pid: 20,
  floor: 2,
  author: '作者',
  timeRaw: '',
  content: const [],
  actions: PostActionCapabilities(commentUrl: commentUrl),
);

List<PostComment> _comments() => const [
  PostComment(
    author: '新评论者',
    uid: '3003',
    text: '回复目标',
    timeRaw: '2026-01-04 09:10',
    id: '90000301',
    replyToAuthor: '目标评论者',
    replyToUid: '3001',
  ),
  PostComment(
    author: '中间评论者',
    uid: '3002',
    text: '中间',
    timeRaw: '2026-01-04 08:10',
    id: '90000300',
  ),
  PostComment(
    author: '目标评论者',
    uid: '3001',
    text: '目标原话',
    timeRaw: '2026-01-04 05:06',
    id: '90000299',
  ),
];

class _Fake extends ChhFetcher implements AjaxFormFetcher {
  final gets = <Uri>[];
  final posts = <({Uri url, Map<String, String> fields})>[];
  final String body;
  _Fake(this.body);
  @override
  String get name => 'fake';
  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    gets.add(url);
    return ChhResponse(
      200,
      '<form id="commentform" action="forum.php?mod=post&amp;action=reply&amp;comment=yes&amp;tid=10&amp;pid=20">'
      '<input name="formhash" value="fresh"><textarea name="message" maxlength="80"></textarea></form>',
    );
  }

  @override
  Future<ChhResponse> postForm(Uri url, Map<String, String> form) async {
    posts.add((url: url, fields: Map.of(form)));
    return ChhResponse(200, body);
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<ChhResponse> postAjaxForm(Uri url, Map<String, String> form) =>
      postForm(url, form);
}

Future<void> _mount(
  WidgetTester tester, {
  required ValueChanged<List<PostComment>> onChanged,
}) async {
  var comments = _comments();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: SingleChildScrollView(
            child: OpeningFeedback(
              comments: comments,
              canReply: true,
              onReply: (comment) async {
                await Future<void>.delayed(Duration.zero);
                setState(() {
                  comments = [
                    const PostComment(
                      author: '新回复',
                      uid: 'viewer',
                      text: '刚发送的点评',
                      id: '90000302',
                    ),
                    ...comments,
                  ];
                });
                onChanged(comments);
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('comment reply needs login, group permission and floor entry', () {
    final link = Uri.parse(
      'https://www.chiphell.com/forum.php?mod=misc&action=comment&tid=10&pid=20',
    );
    const denied = UserGroupPermissions(name: '访客', canComment: false);
    const allowed = UserGroupPermissions(name: '正式', canComment: true);
    expect(canReplyToComment(_post(), loggedIn: false), isFalse);
    expect(
      canReplyToComment(
        _post(commentUrl: link),
        loggedIn: true,
        permissions: denied,
      ),
      isFalse,
    );
    expect(canReplyToComment(_post(), loggedIn: true), isFalse);
    expect(
      canReplyToComment(
        _post(commentUrl: link),
        loggedIn: true,
        permissions: allowed,
      ),
      isTrue,
    );
  });

  testWidgets('reply target expands, scrolls and highlights earlier comment', (
    tester,
  ) async {
    var updated = false;
    await _mount(tester, onChanged: (_) => updated = true);
    await tester.tap(find.text('回复 目标评论者：'));
    await tester.pumpAndSettle();
    expect(find.text('目标原话'), findsOneWidget);
    final target = tester.renderObject(find.text('目标原话'));
    expect(target.attached, isTrue);
    expect(updated, isFalse);
  });

  testWidgets('successful reply is placed first and callback completes', (
    tester,
  ) async {
    var updated = false;
    await _mount(tester, onChanged: (_) => updated = true);
    await tester.tap(find.text('回复').first);
    await tester.pumpAndSettle();
    expect(find.text('刚发送的点评'), findsOneWidget);
    expect(find.text('点评 4'), findsOneWidget);
    expect(updated, isTrue);
  });

  testWidgets('ordinary comments stay unchanged', (tester) async {
    const comments = [PostComment(author: '普通评论者', uid: '3002', text: '普通点评')];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(body: OpeningFeedback(comments: comments)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('普通点评'), findsOneWidget);
    expect(find.text('回复'), findsNothing);
  });

  testWidgets('highlight paints behind the comment without changing layout', (
    tester,
  ) async {
    Future<Rect> geometry() async {
      final paint = tester.widget<CustomPaint>(
        find
            .byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.painter?.runtimeType.toString() == '_HighlightPainter',
            )
            .first,
      );
      return Rect.fromPoints(
        tester.getTopLeft(find.byWidget(paint)),
        tester.getBottomRight(find.byWidget(paint)),
      );
    }

    const comments = [
      PostComment(
        author: '回复者',
        text: '回复正文',
        id: '90000301',
        replyToAuthor: '目标评论者',
        replyToUid: '3001',
      ),
      PostComment(author: '目标评论者', uid: '3001', text: '目标原话', id: '90000300'),
    ];
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: OpeningFeedback(comments: comments),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final before = await geometry();

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OpeningFeedback(
                comments: comments,
                highlightedCommentId: '90000301',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final after = await geometry();
    expect(after, before);
  });

  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      testWidgets('comment highlight ends at fill in $style $brightness', (
        tester,
      ) async {
        const comments = [
          PostComment(
            author: '回复者',
            text: '回复正文',
            id: '90000301',
            replyToAuthor: '目标评论者',
            replyToUid: '3001',
          ),
          PostComment(
            author: '目标评论者',
            uid: '3001',
            text: '目标原话',
            id: '90000300',
          ),
        ];
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: buildAppTheme(brightness, style),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: OpeningFeedback(
                    comments: comments,
                    highlightedCommentId: '90000301',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final paint = tester.widget<CustomPaint>(
          find
              .byWidgetPredicate(
                (widget) =>
                    widget is CustomPaint &&
                    widget.painter?.runtimeType.toString() ==
                        '_HighlightPainter',
              )
              .first,
        );
        final tokens = tokensFor(brightness, style);
        expect(find.byWidget(paint), paints..rrect(color: tokens.fill));
      });
    }
  }

  test('fake transport submits rpid and normalizes denied reply', () async {
    final success = _Fake(
      '<root><![CDATA[<script>succeedhandle_comment("", "点评发表成功", {});'
      '</script>]]></root>',
    );
    final repository = PostInteractionRepository(
      ChhClient(fetchers: [success]),
      sessionIdentity: () => 'fake-user',
    );
    final form = await repository.commentForm(tid: 10, pid: 20, rpid: 90000299);
    final result = await repository.submitComment(
      form: form,
      message: '合成回复',
      rpid: 90000299,
    );
    expect(result.isSuccess, isTrue);
    expect(success.gets, hasLength(2));
    expect(success.gets.last.queryParameters['rpid'], '90000299');
    expect(success.posts.single.fields['rpid'], '90000299');

    final denied = _Fake(
      '<root><![CDATA[<script>errorhandle_comment('
      '"抱歉，您不能点评此帖或帖子尚未找到", {});</script>]]></root>',
    );
    final deniedRepository = PostInteractionRepository(
      ChhClient(fetchers: [denied]),
      sessionIdentity: () => 'fake-user',
    );
    final form2 = await deniedRepository.commentForm(
      tid: 10,
      pid: 20,
      rpid: 90000299,
    );
    final deniedResult = await deniedRepository.submitComment(
      form: form2,
      message: '合成回复',
      rpid: 90000299,
    );
    expect(deniedResult.kind, PostResultKind.permissionDenied);
    expect(deniedResult.message, '没有点评权限');
    expect(denied.gets, hasLength(2));
    expect(denied.posts, hasLength(1));
    expect(denied.posts.single.fields['rpid'], '90000299');
  });
}
