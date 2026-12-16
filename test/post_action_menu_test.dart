import 'dart:async';
import 'dart:io';

import 'package:chh_app/data/account_levels.dart';
import 'package:chh_app/data/follow_index.dart';
import 'package:chh_app/data/post_interaction_repository.dart';
import 'package:chh_app/data/user_group_levels.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/models/post_interaction.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/parser/post_action_parser.dart';
import 'package:chh_app/widgets/post_action_menu.dart';
import 'package:chh_app/widgets/chhers_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

class _GroupClient extends ChhClient {
  final requests = <String?>[];
  final String restrictedPage;
  final String allowedPage;

  _GroupClient(this.restrictedPage, this.allowedPage) : super(fetchers: []);

  factory _GroupClient.fromFixtures() => _GroupClient(
    File('test/fixtures/user_groups/gid-41.html').readAsStringSync(),
    File('test/fixtures/user_groups/gid-48.html').readAsStringSync(),
  );

  @override
  Future<String> getHtml(
    Uri url, {
    bool refresh = false,
    bool fallback = true,
    bool Function()? shouldContinue,
  }) async {
    final gid = url.queryParameters['gid'];
    requests.add(gid);
    return switch (gid) {
      '41' => restrictedPage,
      '48' => allowedPage,
      _ => throw StateError('Unexpected gid $gid'),
    };
  }
}

UserProfile _profile(String uid, int gid) => UserProfile(
  uid: uid,
  sourceUid: uid,
  name: '帐号 $uid',
  group: gid == 41 ? '能天使' : '小恶魔',
  groupId: gid,
);

Post menuPost() => Post(
  pid: 20,
  floor: 2,
  author: '测试作者',
  authorUid: '25',
  timeRaw: '',
  content: const [],
  actions: parsePostActionCapabilities(
    html
        .parse(
          '<table id="pid20"><tr><td><div class="po"><a href="forum.php?mod=post&action=reply&tid=10&repquote=20">回复</a></div></td></tr></table>',
        )
        .getElementById('pid20')!,
    tid: 10,
    pid: 20,
  ),
);

PostRateForm form({int remaining = 4}) => PostRateForm(
  tid: 10,
  pid: 20,
  action: Uri.parse('https://www.chiphell.com/forum.php?mod=misc&action=rate'),
  pageUrl: interactionPageUrl(PostInteractionKind.rating, 10, 20),
  formhash: 'fixture',
  scoreTypes: [
    RateScoreType(
      fieldName: 'score1',
      label: '邪恶指数',
      min: -4,
      max: 4,
      remaining: remaining,
    ),
  ],
);

Future<void> openMenu(
  WidgetTester tester, {
  required Future<PostRateForm> Function() check,
  Post? post,
  bool loggedIn = true,
  bool isSelf = false,
  bool blocked = false,
  bool reducedMotion = false,
  ValueChanged<PostMenuAction?>? selected,
  Listenable? changes,
  String? Function()? identity,
  int Function()? revision,
  FollowIndex? follows,
  AccountLevels? levels,
  UserGroupLevels? groups,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              final result = await showPostActionMenu(
                context,
                post: post ?? menuPost(),
                opening: false,
                loggedIn: loggedIn,
                blocked: blocked,
                isSelf: isSelf,
                checkRating: check,
                sessionChanges: changes,
                sessionIdentity: identity,
                sessionRevision: revision,
                follows: follows,
                levels: levels,
                groups: groups,
              );
              selected?.call(result);
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('评分和点评按各账号新鲜的组权限决定', (tester) async {
    final client = _GroupClient.fromFixtures();
    var now = DateTime.utc(2026, 12, 3);
    final groups = UserGroupLevels(client, now: () => now);
    unawaited(groups.lookup(41));
    unawaited(groups.lookup(48));
    await tester.pump();
    final levels = AccountLevels(
      fetchProfile: (_) async => throw StateError('已有账号等级'),
      isActive: (_) => true,
    )..put(_profile('9001', 41));
    levels.put(_profile('9002', 48));
    var uid = '9001';
    var ratingChecks = 0;
    await openMenu(
      tester,
      identity: () => uid,
      levels: levels,
      groups: groups,
      post: const Post(
        pid: 20,
        floor: 2,
        author: '测试作者',
        timeRaw: '',
        content: [],
        actions: PostActionCapabilities(comment: PostActionPermission.denied),
      ),
      check: () async {
        ratingChecks++;
        return form();
      },
    );
    expect(find.text('评分'), findsNothing);
    expect(find.text('点评'), findsNothing);
    expect(ratingChecks, 0);
    expect(client.requests, ['41', '48']);

    expect(find.byTooltip('关闭'), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    uid = '9002';
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('评分'), findsOneWidget);
    expect(find.text('点评'), findsOneWidget);
    expect(find.text('此楼层无法点评'), findsOneWidget);
    expect(ratingChecks, 1);
    expect(client.requests, ['41', '48']);

    expect(find.byTooltip('关闭'), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    uid = '9001';
    now = now.add(const Duration(days: 7));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('评分'), findsOneWidget);
    expect(find.text('点评'), findsOneWidget);
    expect(ratingChecks, 2);
    expect(client.requests, ['41', '48', '41']);
  });

  testWidgets('后台补到权限后，已打开的菜单保持原有行数', (tester) async {
    final client = _GroupClient.fromFixtures();
    final groups = UserGroupLevels(client);
    final profile = Completer<UserProfile>();
    final profileRequests = <String>[];
    final levels = AccountLevels(
      fetchProfile: (uid) {
        profileRequests.add(uid);
        return profile.future;
      },
      isActive: (uid) => uid == '9001',
    );
    var ratingChecks = 0;
    await openMenu(
      tester,
      identity: () => '9001',
      levels: levels,
      groups: groups,
      check: () async {
        ratingChecks++;
        return form();
      },
    );
    expect(profileRequests, ['9001']);
    expect(client.requests, isEmpty);
    expect(find.text('评分'), findsOneWidget);
    expect(find.text('点评'), findsOneWidget);
    expect(ratingChecks, 1);

    profile.complete(_profile('9001', 41));
    await tester.pumpAndSettle();
    expect(client.requests, ['41']);
    expect(groups.fresh(41)?.canRate, isFalse);
    expect(find.text('评分'), findsOneWidget);
    expect(find.text('点评'), findsOneWidget);

    expect(find.byTooltip('关闭'), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('评分'), findsNothing);
    expect(find.text('点评'), findsNothing);
    expect(ratingChecks, 1);
    expect(profileRequests, ['9001']);
    expect(client.requests, ['41']);
  });

  testWidgets('关注行先于黑名单，切换后关闭菜单并反馈', (tester) async {
    final index = FollowIndex.forTesting(null);
    addTearDown(index.dispose);
    await openMenu(tester, check: () async => form(), follows: index);
    expect(
      tester.getTopLeft(find.text('关注')).dy,
      lessThan(tester.getTopLeft(find.text('加入黑名单')).dy),
    );
    await tester.ensureVisible(find.text('关注'));
    await tester.tap(find.text('关注'));
    for (
      var i = 0;
      i < 50 && find.text('测试作者 · 2 楼').evaluate().isNotEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    expect(find.text('测试作者 · 2 楼'), findsNothing);
    expect(index.isFollowed('25'), isTrue);
    expect(find.textContaining('已关注'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('取消关注'));
    await tester.tap(find.text('取消关注'));
    for (
      var i = 0;
      i < 50 && find.text('测试作者 · 2 楼').evaluate().isNotEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    expect(find.text('测试作者 · 2 楼'), findsNothing);
    expect(index.isFollowed('25'), isFalse);
    expect(find.text('已取消关注'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('测试作者 · 2 楼'), findsOneWidget);
    await index.setUid('901');
    await tester.pumpAndSettle();
    expect(find.text('测试作者 · 2 楼'), findsNothing);
    expect(index.isFollowed('25'), isFalse);
  });

  testWidgets('copy uses the reply text without repeating quoted context', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await openMenu(
      tester,
      check: () async => form(),
      post: const Post(
        pid: 20,
        floor: 2,
        author: '测试作者',
        timeRaw: '',
        content: [
          QuoteBlock([TextBlock('引用原文')]),
          TextBlock('第一段'),
          TextBlock('第二段'),
        ],
      ),
    );
    expect(tester.widget<Text>(find.text('第一段\n\n第二段')).maxLines, 2);
    await tester.tap(find.text('复制文字'));
    await tester.pumpAndSettle();
    expect(copied, '第一段\n\n第二段');
    expect(find.text('测试作者 · 2 楼'), findsNothing);
  });
  testWidgets('missing rating link preflights before allowing form entry', (
    tester,
  ) async {
    final gate = Completer<PostRateForm>();
    PostMenuAction? selected;
    var calls = 0;
    await openMenu(
      tester,
      check: () {
        calls++;
        return gate.future;
      },
      selected: (value) => selected = value,
    );
    expect(find.text('正在检查评分权限'), findsOneWidget);
    expect(find.byType(ChhersSpinner), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tester.tap(find.text('评分'));
    await tester.pump();
    expect(selected, isNull);
    expect(calls, 1);
    gate.complete(form());
    await tester.pumpAndSettle();
    expect(find.text('邪恶指数，今日可用 4'), findsOneWidget);
    expect(find.text('当前账号无评分权限'), findsNothing);
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    expect(selected, PostMenuAction.rating);
  });

  for (final kind in [
    PostResultKind.permissionDenied,
    PostResultKind.failed,
    PostResultKind.ratingQuotaExhausted,
  ]) {
    testWidgets('$kind has no retry button and checks again when reopened', (
      tester,
    ) async {
      var calls = 0;
      PostMenuAction? selected;
      await openMenu(
        tester,
        check: () async {
          if (++calls == 1) {
            throw PostInteractionException(PostResult(kind, 'fixture'));
          }
          return form();
        },
        selected: (value) => selected = value,
      );
      final hint = kind == PostResultKind.permissionDenied
          ? '此楼层无评分权限'
          : kind == PostResultKind.failed
          ? '暂未确认评分权限'
          : '暂无可用评分额度';
      expect(find.text(hint), findsOneWidget);
      expect(find.text('重新检查权限'), findsNothing);
      await tester.tap(find.text('评分'));
      await tester.pumpAndSettle();
      expect(selected, isNull);
      expect(calls, 1);
      expect(find.text('重试'), findsNothing);
      expect(find.byTooltip('重试评分检查'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('邪恶指数，今日可用 4'), findsOneWidget);
    });
  }

  for (final self in [false, true]) {
    testWidgets(
      self
          ? 'own post does not request rating form'
          : 'logged out asks for login without GET',
      (tester) async {
        var calls = 0;
        PostMenuAction? selected;
        await openMenu(
          tester,
          loggedIn: self,
          isSelf: self,
          check: () async {
            calls++;
            return form();
          },
          selected: (value) => selected = value,
        );
        expect(find.text(self ? '不能给自己的帖子评分' : '登录后可评分'), findsOneWidget);
        expect(find.text('去登录'), self ? findsNothing : findsOneWidget);
        await tester.tap(find.text('评分'));
        await tester.pumpAndSettle();
        expect(calls, 0);
        expect(selected, self ? isNull : PostMenuAction.login);
      },
    );
  }

  testWidgets('server login denial routes to login even with local auth', (
    tester,
  ) async {
    PostMenuAction? selected;
    await openMenu(
      tester,
      loggedIn: true,
      check: () async => throw const PostInteractionException(
        PostResult(PostResultKind.loginRequired, '请先登录'),
      ),
      selected: (value) => selected = value,
    );
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    expect(selected, PostMenuAction.login);
  });

  testWidgets('empty quota is distinct from permission denial', (tester) async {
    await openMenu(tester, check: () async => form(remaining: 0));
    expect(find.text('暂无可用评分额度'), findsOneWidget);
    expect(find.text('此楼层无评分权限'), findsNothing);
  });

  testWidgets('server login and self errors are not denied and have no retry', (
    tester,
  ) async {
    for (final kind in [
      PostResultKind.loginRequired,
      PostResultKind.selfRating,
    ]) {
      await openMenu(
        tester,
        check: () async =>
            throw PostInteractionException(PostResult(kind, 'fixture')),
      );
      expect(
        find.text(
          kind == PostResultKind.loginRequired ? '登录后可评分' : '不能给自己的帖子评分',
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('重试评分检查'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('reduced motion keeps checking indicator static', (tester) async {
    final gate = Completer<PostRateForm>();
    await openMenu(tester, check: () => gate.future, reducedMotion: true);
    await tester.pump(const Duration(milliseconds: 150));
    final spinner = find.byType(ChhersSpinner);
    expect(
      find.descendant(of: spinner, matching: find.byType(RotationTransition)),
      findsNothing,
    );
    final fade = find.descendant(
      of: spinner,
      matching: find.byType(FadeTransition),
    );
    expect(tester.widget<FadeTransition>(fade).opacity.value, .75);
    gate.complete(form());
    await tester.pumpAndSettle();
    expect(find.byType(ChhersSpinner), findsNothing);
    expect(find.text('邪恶指数，今日可用 4'), findsOneWidget);
  });

  testWidgets('blocked menu uses recovery label and accent color', (
    tester,
  ) async {
    PostMenuAction? selected;
    await openMenu(
      tester,
      blocked: true,
      check: () async => form(),
      selected: (value) => selected = value,
    );
    final label = find.text('解除黑名单');
    final tokens = AppTokens.of(tester.element(label));
    expect(tester.widget<Text>(label).style?.color, tokens.accent);
    expect(find.text('解除拉黑'), findsNothing);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(selected, PostMenuAction.blockUser);
  });

  testWidgets('identity revision change closes menu and discards late GET', (
    tester,
  ) async {
    final changes = ChangeNotifier();
    final gate = Completer<PostRateForm>();
    var revision = 0;
    await openMenu(
      tester,
      check: () => gate.future,
      changes: changes,
      identity: () => 'same-user',
      revision: () => revision,
    );
    changes.notifyListeners();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('测试作者 · 2 楼'), findsOneWidget);
    revision++;
    changes.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('测试作者 · 2 楼'), findsNothing);
    gate.complete(form());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    changes.dispose();
  });
}
