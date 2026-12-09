import 'dart:async';

import 'package:chh_app/core/link_target.dart';
import 'package:chh_app/data/link_preview_repository.dart';
import 'package:chh_app/design/link_card_tokens.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/parser/archiver_parser.dart';
import 'package:chh_app/ui/press.dart';
import 'package:chh_app/widgets/site_link_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _archiver = '''
<div id="nav"><a href="./">社区</a> › <a href="?fid-312.html">自由水世界2024</a> ›
合成链接标题合成链接标题合成链接标题</div>
<div id="content"><p class="author"><strong>合成作者</strong> 发表于 2026-10-19 14:41</p>
<h3>合成链接标题</h3></div>''';

final _findPost = '''
<div id="pt" class="bm cl"><div class="z"><a href="./" title="首页">首页</a><em>»</em>
<a href="forum-312-1.html">自由水世界2024</a><em>›</em>
<a href="thread-42-1-1.html">合成楼层标题</a></div></div>
<span id="thread_subject">合成楼层标题</span>
<div id="post_97"><div class="authi"><a href="space-uid-9000.html"><img src="https://example.invalid/op.png" class="user_avatar"></a><a href="space-uid-9000.html" class="xw1">合成楼主</a></div>
<a id="postnum97"> <em>1</em><sup>#</sup></a>
<em id="authorposton97">发表于 2026-12-07 10:00</em></div>
<div id="post_99"><div class="authi"><a href="space-uid-9001.html"><img src="https://example.invalid/reply.png" class="user_avatar"></a><a href="space-uid-9001.html" class="xw1">回复作者</a></div>
<a id="postnum99"> <em>2</em><sup>#</sup></a>
<em id="authorposton99">发表于 2026-12-07 10:20</em></div>''';

Widget _app(
  Widget child, {
  Brightness brightness = Brightness.light,
  double width = 390,
  double textScale = 1,
  AppearanceStyle style = AppearanceStyle.cinnabar,
}) => MaterialApp(
  theme: buildAppTheme(brightness, style),
  home: MediaQuery(
    data: MediaQueryData(
      size: Size(width, 844),
      textScaler: TextScaler.linear(textScale),
    ),
    child: Scaffold(
      body: Center(
        child: SizedBox(width: width - 40, child: child),
      ),
    ),
  ),
);

void main() {
  late Map<String, Completer<String>> pending;
  late LinkPreviewRepository repo;
  late List<(LinkTarget, String)> opened;

  setUp(() {
    pending = {};
    opened = [];
    repo = LinkPreviewRepository(
      fetchHtml: (uri) => (pending[uri.toString()] = Completer()).future,
      openArticle: (_) async => ArticleContent(
        ArticleDetail(
          aid: 1,
          title: '合成文章标题',
          categoryName: '合成栏目',
          metaRaw: '2026-9-30 10:00',
          content: const [],
          page: const PageInfo(current: 1, hasNext: false),
        ),
      ),
      now: () => DateTime(2026, 12, 8),
    );
  });

  SiteLinkCard card(String href, {String label = ''}) => SiteLinkCard(
    block: SiteLinkBlock(classifyLink(href)!, label: label),
    repository: repo,
    onOpen: (target, title) => opened.add((target, title)),
  );

  testWidgets('帖子头显示版块、标题、作者和只到天的出处', (tester) async {
    await tester.pumpWidget(_app(card('thread-1-1-1.html')));
    expect(find.text('站内帖子'), findsNothing);
    expect(find.byKey(const ValueKey('site-card-forum-placeholder')), findsOne);
    expect(find.byKey(const ValueKey('site-card-title-placeholder')), findsOne);
    expect(
      find.byKey(const ValueKey('site-card-metadata-placeholder')),
      findsOne,
    );

    for (final completer in pending.values) {
      completer.complete(_archiver);
    }
    await tester.pumpAndSettle();
    expect(find.text('自由水世界2024'), findsOne);
    expect(find.textContaining('合成链接标题'), findsOne);
    expect(find.text('合成作者'), findsOne);
    expect(find.text('10月19日'), findsOne);
    final dot = tester.widget<Text>(find.text('·'));
    expect(dot.style!.fontSize, LinkCardTokens.metadata.fontSize);
    expect(dot.style!.height, LinkCardTokens.metadata.height);
    expect(
      dot.style!.color,
      tokensFor(Brightness.light, AppearanceStyle.cinnabar).text3,
    );
    expect(
      tester.getSize(find.byType(SiteLinkCard)).height,
      LinkCardTokens.rowPadding.vertical +
          LinkCardTokens.category.fontSize! * LinkCardTokens.category.height! +
          LinkCardTokens.categoryBottomGap +
          LinkCardTokens.title.fontSize! * LinkCardTokens.title.height! +
          LinkCardTokens.metadataTopGap +
          LinkCardTokens.metadata.fontSize! * LinkCardTokens.metadata.height!,
    );
    final cardRect = tester.getRect(
      find.byKey(const ValueKey('site-link-card-frame')),
    );
    expect(tester.getSize(find.byType(PressScale)).width, cardRect.width);
    expect(tester.getTopLeft(find.byType(PressScale)).dx, cardRect.left);
  });

  testWidgets('楼层链接只请求 findpost 并显示楼层出处', (tester) async {
    final dispatched = <String>[];
    final isolateRepo = LinkPreviewRepository(
      fetchHtml: (uri) {
        expect(uri.path, '/forum.php');
        expect(uri.queryParameters, {
          'mod': 'redirect',
          'goto': 'findpost',
          'ptid': '42',
          'pid': '99',
        });
        return (pending[uri.toString()] = Completer()).future;
      },
      openArticle: (_) => throw UnimplementedError(),
      parserDispatch: <M, R>(callback, message) async {
        dispatched.add(callback.toString());
        return callback(message);
      },
      now: () => DateTime(2026, 12, 8),
    );
    await tester.pumpWidget(
      _app(
        SiteLinkCard(
          block: SiteLinkBlock(
            classifyLink(
              'forum.php?mod=redirect&goto=findpost&ptid=42&pid=99',
            )!,
          ),
          repository: isolateRepo,
        ),
      ),
    );
    pending.values.single.complete(_findPost);
    await tester.pumpAndSettle();
    expect(pending, hasLength(1));
    expect(dispatched, hasLength(1));
    expect(dispatched.single, contains('parseFindPostThread'));
    expect(find.text('自由水世界2024'), findsOne);
    expect(find.text('合成楼层标题'), findsOne);
    expect(find.text('2楼'), findsOne);
    expect(find.text('回复作者'), findsOne);
    expect(find.text('昨天'), findsOne);
    expect(find.text('发帖作者'), findsNothing);
  });

  testWidgets('文章头显示门户、栏目和时间', (tester) async {
    await tester.pumpWidget(_app(card('article-50001-1.html')));
    await tester.pumpAndSettle();
    expect(find.text('门户 · 合成栏目'), findsOne);
    expect(find.text('合成文章标题'), findsOne);
    expect(find.text('9月30日'), findsOne);
  });

  testWidgets('读到标题但没有版块时使用站内帖子', (tester) async {
    await tester.pumpWidget(_app(card('thread-1-1-1.html')));
    pending.values.single.complete(
      _archiver.replaceFirst('<div id="nav">', '<div id="page">'),
    );
    await tester.pumpAndSettle();
    expect(find.text('站内帖子'), findsOne);
  });

  testWidgets('读取失败时网址和文字链接使用不同标题', (tester) async {
    await tester.pumpWidget(_app(card('thread-9-1-1.html', label: '旧帖')));
    pending.values.single.completeError(StateError('无权限'));
    await tester.pumpAndSettle();
    expect(find.text('旧帖'), findsOne);
    expect(find.text('站内帖子'), findsOne);
    expect(find.text('点开查看'), findsOne);

    pending.clear();
    await tester.pumpWidget(
      _app(card('thread-10-1-1.html', label: 'thread-10-1-1.html')),
    );
    pending.values.single.completeError(StateError('无权限'));
    await tester.pumpAndSettle();
    expect(find.text('暂时读不到标题'), findsOne);
    expect(find.text('thread-10-1-1.html'), findsNothing);
  });

  testWidgets('相邻链接合成一组并画分隔线', (tester) async {
    await tester.pumpWidget(
      _app(
        SiteLinkGroupCard(
          blocks: [
            SiteLinkBlock(classifyLink('thread-1-1-1.html')!),
            SiteLinkBlock(classifyLink('thread-2-1-1.html')!),
          ],
          repository: repo,
          onOpen: (target, title) => opened.add((target, title)),
        ),
      ),
    );
    for (final completer in pending.values) {
      completer.complete(_archiver);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('合成链接标题'), findsNWidgets(2));
    expect(find.byType(SiteLinkCard), findsNothing);
    expect(find.byKey(const ValueKey('site-link-separator-1')), findsOne);
    await tester.tap(find.textContaining('合成链接标题').last);
    await tester.pumpAndSettle();
    expect((opened.single.$1 as ThreadLink).tid, 2);
  });

  for (final compact in [false, true]) {
    testWidgets('紧凑版使用对应圆角、字号和边距', (tester) async {
      await tester.pumpWidget(
        _app(
          SiteLinkCard(
            block: SiteLinkBlock(classifyLink('thread-1-1-1.html')!),
            compact: compact,
            repository: repo,
          ),
        ),
      );
      for (final completer in pending.values) {
        completer.complete(_archiver);
      }
      await tester.pumpAndSettle();
      final title = tester.widget<Text>(find.textContaining('合成链接标题'));
      expect(
        title.style!.fontSize,
        compact
            ? LinkCardTokens.compactTitle.fontSize
            : LinkCardTokens.title.fontSize,
      );
      final cardRect = tester.getRect(
        find.byKey(const ValueKey('site-link-card-frame')),
      );
      final pressRect = tester.getRect(find.byType(PressScale));
      expect(pressRect.height, cardRect.height);
      expect(pressRect.width, cardRect.width);
      expect(
        tester.getTopLeft(find.text('自由水世界2024')).dx -
            tester.getTopLeft(find.byType(SiteLinkCard)).dx,
        compact ? LinkCardTokens.compactInset : LinkCardTokens.inset,
      );
      final forumRect = tester.getRect(find.text('自由水世界2024'));
      final titleRect = tester.getRect(find.textContaining('合成链接标题'));
      final metaRect = tester.getRect(find.text('合成作者'));
      expect(titleRect.top - forumRect.bottom, 3);
      expect(
        metaRect.top - titleRect.bottom,
        compact
            ? LinkCardTokens.compactMetadataTopGap
            : LinkCardTokens.metadataTopGap,
      );
      final frameTop = tester
          .getTopLeft(find.byKey(const ValueKey('site-link-card-frame')))
          .dy;
      final frameBottom = tester
          .getBottomLeft(find.byKey(const ValueKey('site-link-card-frame')))
          .dy;
      final rowPadding = compact
          ? LinkCardTokens.compactPadding
          : LinkCardTokens.rowPadding;
      expect(forumRect.top - frameTop, rowPadding.top);
      expect(
        frameBottom - tester.getBottomLeft(find.text('10月19日')).dy,
        closeTo(rowPadding.bottom, .01),
      );
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('浅色和深色边框、分组线和按压底色取对颜色', (tester) async {
      final t = tokensFor(brightness, AppearanceStyle.cinnabar);
      await tester.pumpWidget(
        _app(
          SiteLinkGroupCard(
            blocks: [
              SiteLinkBlock(classifyLink('thread-1-1-1.html')!),
              SiteLinkBlock(classifyLink('thread-2-1-1.html')!),
            ],
            repository: repo,
          ),
          brightness: brightness,
        ),
      );
      for (final completer in pending.values) {
        completer.complete(_archiver);
      }
      await tester.pumpAndSettle();
      final box = tester.widget<Container>(
        find.byKey(const ValueKey('site-link-card-frame')),
      );
      final cardRect = tester.getRect(
        find.byKey(const ValueKey('site-link-card-frame')),
      );
      final decoration = box.decoration as BoxDecoration;
      final frameDecoration = box.foregroundDecoration! as BoxDecoration;
      expect(decoration.color, t.bg);
      expect(frameDecoration.border!.bottom.color, LinkCardTokens.frame(t));
      final separator = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('site-link-separator-1')),
      );
      final separatorDecoration = separator.decoration as BoxDecoration;
      expect(separatorDecoration.color, LinkCardTokens.separator(t));
      final separatorRect = tester.getRect(
        find.byKey(const ValueKey('site-link-separator-1')),
      );
      expect(separatorRect.left - cardRect.left, LinkCardTokens.inset);
      expect(cardRect.right - separatorRect.right, LinkCardTokens.inset);
      expect(
        tester.widget<PressScale>(find.byType(PressScale).first).pressedColor,
        LinkCardTokens.pressed(t),
      );
    });
  }

  testWidgets('单卡按压缩放', (tester) async {
    await tester.pumpWidget(_app(card('thread-1-1-1.html')));
    pending.values.single.complete(_archiver);
    await tester.pumpAndSettle();
    expect(tester.widget<PressScale>(find.byType(PressScale)).scale, .985);
  });

  testWidgets('骨架固定，缓存首帧不重复请求', (tester) async {
    await tester.pumpWidget(_app(card('thread-1-1-1.html')));
    expect(find.byKey(const ValueKey('site-card-forum-placeholder')), findsOne);
    pending.values.single.complete(_archiver);
    await tester.pumpAndSettle();
    final target = classifyLink('thread-1-1-1.html')!;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(card('thread-1-1-1.html')));
    expect(find.textContaining('合成链接标题'), findsOne);
    expect(repo.cached(target), isNotNull);
    expect(pending, hasLength(1));
    await tester.pumpAndSettle();
  });

  testWidgets('320dp 宽和 2 倍字号不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(card('thread-1-1-1.html'), width: 320, textScale: 2),
    );
    pending.values.single.complete(_archiver);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('读屏读标题、版块、作者和时间', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(card('thread-1-1-1.html')));
    pending.values.single.complete(_archiver);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('帖子，合成链接标题，自由水世界2024，合成作者')), findsOne);
    handle.dispose();
  });

  test('Archiver 解析最后一个版块和 findpost 楼层', () {
    final meta = parseArchiverThread(_archiver)!;
    expect(meta.forum, '自由水世界2024');
    expect(meta.author, '合成作者');
    expect(meta.time, DateTime(2026, 10, 19, 14, 41));

    final floor = parseFindPostThread(_findPost, pid: 99)!;
    expect(floor.forum, '自由水世界2024');
    expect(floor.title, '合成楼层标题');
    expect(floor.author, '合成楼主');
    expect(floor.time, DateTime(2026, 12, 7, 10));
    expect(floor.floor, 2);
    expect(floor.floorAuthor, '回复作者');
    expect(floor.floorTime, DateTime(2026, 12, 7, 10, 20));
    expect(parseFindPostThread(_findPost, pid: 404)!.floor, isNull);
  });
}
