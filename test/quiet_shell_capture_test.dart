/// flutter test --no-pub --dart-define=CHH_TEXTURE_CAPTURE=true test/quiet_shell_capture_test.dart
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/pages/article_page.dart';
import 'package:chh_app/widgets/editorial_article_route.dart';
import 'package:chh_app/core/reading_prefs.dart';
import 'package:chh_app/data/forum_repository.dart';
import 'package:chh_app/data/image_disk_cache.dart';
import 'package:chh_app/design/reading.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';

import 'package:chh_app/pages/thread_detail_page.dart';
import 'package:chh_app/ui/reading_settings_sheet.dart';
import 'package:chh_app/widgets/cached_net_image.dart';
import 'package:chh_app/widgets/thread_comment_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _enabled = bool.fromEnvironment('CHH_TEXTURE_CAPTURE');
const _fontCapture = bool.fromEnvironment('CHH_FONT_SHEET_CAPTURE');
const _design = 'design-prototypes/texture-2026-12-16';
const _out = 'build/qa/texture-1216/shots';
const _base = 'https://fixture.invalid/';
const _boundary = ValueKey('quiet-capture');
const _page = PageInfo(current: 1, hasNext: false);

class _Images extends ImageDiskCache {
  _Images() : super(null);
  final bytes = <String, Uint8List>{};

  @override
  Future<Uint8List> read(String url) async =>
      bytes[url] ?? (throw StateError('未知样例图 $url'));
}

Future<void> _load(_Images images) async {
  if (images.bytes.isNotEmpty) return;
  final weights = [
    for (final weight in [400, 500, 600, 700])
      ByteData.sublistView(
        await File('$_design/fonts/OPPOSansSC-$weight.ttf').readAsBytes(),
      ),
  ];
  for (final family in ['QuietOPPO', 'Roboto', 'Ahem']) {
    final loader = FontLoader(family);
    for (final data in weights) {
      loader.addFont(Future.value(data));
    }
    await loader.load();
  }
  for (final asset in const {
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    'packages/cupertino_icons/CupertinoIcons':
        'packages/cupertino_icons/assets/CupertinoIcons.ttf',
    'packages/solar_icons/SolarIcons':
        'packages/solar_icons/fonts/SolarIcons.ttf',
  }.entries) {
    await (FontLoader(asset.key)..addFont(rootBundle.load(asset.value))).load();
  }
  if (_fontCapture) {
    // 阅读字体按 pubspec 登记的真实文件载入。
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final family = entry['family'] as String;
      if (!family.startsWith('Chhers') &&
          family != 'SmileySans' &&
          family != 'LXGWNeoXiHei') {
        continue;
      }
      final loader = FontLoader(family);
      for (final font
          in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
  }
  await for (final file in Directory('$_design/img').list()) {
    if (file is File) {
      images.bytes['$_base${file.uri.pathSegments.last}'] = await file
          .readAsBytes();
    }
  }
  await Directory(_out).create(recursive: true);
}

// 仅使用设计稿的虚构身份和本地图片。
const _users = {
  '北窗': ('901001', 41, 'beichuang'),
  '阿岚': ('901002', 39, 'alan'),
  '木木': ('901003', 38, 'mumu'),
  '老周': ('901004', 40, 'laozhou'),
  '青柠': ('901005', 43, 'qingning'),
  '南山': ('901006', 48, 'nanshan'),
  '小林': ('901007', 3, 'xiaolin'),
};
String _avatar(String name) => '${_base}av-${_users[name]!.$3}.jpg';

PostComment _note(String name, String time, String text, [String? to]) =>
    PostComment(
      id: time,
      author: name,
      uid: _users[name]!.$1,
      avatarUrl: _avatar(name),
      timeRaw: '2026-12-$time',
      text: text,
      replyToAuthor: to,
      replyToUid: _users[to]?.$1,
    );

RatingEntry _rate(String name, String score, [String? reason]) => RatingEntry(
  user: name,
  avatarUrl: _avatar(name),
  score: score,
  reason: reason,
);

const _title = '周末把书房的工作台重新理了一遍';
const _tid = 930001;
final _posts = <Post>[
  _post(
    1,
    '北窗',
    '6 21:14',
    [
      const TextBlock('搬家以后书房一直很乱，这个周末终于下决心重新理了一遍。目标就三个：线要藏好，手边的东西要少，晚上的光要舒服。'),
      const TextBlock('一、先把线藏起来', heading: ContentHeading.small),
      const TextBlock(
        '桌下装了一条金属理线槽，电源和排插全收进去，桌面上只留一根 USB-C 给笔记本。',
        nodes: [
          InlineText('桌下装了一条'),
          InlineText('金属理线槽', style: InlineStyle(fontWeight: 700)),
          InlineText('，电源和排插全收进去，桌面上只留'),
          InlineText('一根 USB-C', style: InlineStyle(color: 0xFF0D74CE)),
          InlineText(' 给笔记本。'),
        ],
      ),
      const ImageBlock('${_base}photo-desk.jpg', width: 1000, height: 750),
      const TextBlock('二、灯光', heading: ContentHeading.small),
      const TextBlock(
        '屏幕挂灯只照桌面、不反光；台灯换成 3000K 的暖光，晚上写东西眼睛舒服很多。',
        nodes: [
          InlineText('屏幕挂灯只照桌面、不反光；台灯换成 '),
          InlineText(
            '3000K 的暖光',
            style: InlineStyle(backgroundColor: 0xFFFFE770),
          ),
          InlineText('，晚上写东西眼睛舒服很多。'),
        ],
      ),
    ],
    rating: PostRating(
      summary: const ['参与人数 6', '邪恶指数 +42'],
      entries: [
        _rate('阿岚', '+ 8', '桌面好干净'),
        _rate('木木', '+ 8', '学到了'),
        _rate('老周', '+ 6'),
      ],
    ),
    comments: [
      _note('老周', '6 21:40', '理线槽求个链接'),
      _note('北窗', '6 21:52', '搜「桌下理线网篮」就有，选宽一点的，排插能平放', '老周'),
      _note('老周', '6 22:03', '收到，下单了', '北窗'),
    ],
  ),
  _post(2, '阿岚', '6 21:26', const [TextBlock('桌面好清爽！显示器支架是什么型号？')]),
  _post(3, '北窗', '6 21:33', const [
    TextBlock('普通的单臂支架，承重够就行。关键是把屏幕抬到和视线齐平，脖子会轻松很多。'),
  ], reply: 2),
  _post(4, '木木', '6 22:08', const [
    TextBlock('3000K 确实舒服。我之前用 5000K 的冷光，晚上看久了眼睛发酸。'),
  ]),
  _post(5, '老周', '6 22:15', const [
    TextBlock('同感，冷光只适合白天。晚上我会把亮度再调低一半。'),
  ], reply: 4),
  _post(6, '阿岚', '6 22:31', const [
    TextBlock('+1，再配一个自动调光的屏幕挂灯就完美了。'),
  ], reply: 5),
  _post(
    7,
    '青柠',
    '7 09:02',
    const [TextBlock('第三张图的键盘是哪一把？白色的很好看。')],
    comments: [
      _note('北窗', '7 09:20', '很普通的薄膜键盘，图个安静'),
      _note('青柠', '7 09:26', '安静最重要，晚上打字不吵人', '北窗'),
    ],
  ),
  _post(8, '南山', '7 10:41', const [TextBlock('收藏了，下周照着把我的桌子也理一遍。')]),
  _post(9, '小林', '7 12:05', const [TextBlock('理线槽这个思路好，桌面上一根线都看不到。')]),
];

Post _post(
  int floor,
  String name,
  String time,
  List<ContentBlock> content, {
  int? reply,
  PostRating? rating,
  List<PostComment> comments = const [],
}) => Post(
  pid: floor,
  floor: floor == 1 ? 1 : floor + 1,
  author: name,
  authorUid: _users[name]!.$1,
  authorGroupId: _users[name]!.$2,
  avatarUrl: _avatar(name),
  timeRaw: '2026-12-$time',
  content: [
    if (reply != null)
      QuoteBlock(
        const [TextBlock('引用')],
        reference: PostReference(
          tid: _tid,
          pid: reply,
          url:
              '${_base}forum.php?mod=redirect&goto=findpost&ptid=$_tid&pid=$reply',
        ),
      ),
    ...content,
  ],
  rating: rating,
  comments: comments,
);

class _Forums extends ForumRepository {
  _Forums() : super(ChhClient(fetchers: []));
  @override
  Future<ThreadListPage> guide({
    String view = 'new',
    String? type,
    int page = 1,
    bool refresh = false,
  }) async => const ThreadListPage(threads: [], page: _page);
}

const _features = {
  'gpu': PortalArticle(
    aid: 940001,
    title: 'Gigabyte Aorus GeForce RTX 5060 ARI 8G',
    categoryName: '显卡',
    coverUrl: '${_base}cover-gpu.png',
    summary: '在当下年轻人的消费市场中，二次元文化可以说是占据了很大一部分.特别是如今海景房机箱的遍地开花,PC主机早已不再被藏在桌下',
  ),
  'desk': PortalArticle(
    aid: 940002,
    title: '书房桌搭：十个让桌面安静下来的小细节',
    categoryName: '外设',
    coverUrl: '${_base}cover-desk.jpg',
    summary: '从理线、灯光到收纳,十个不花大钱的小改动.让工作台看起来更干净,用起来也更顺手',
  ),
};

Future<void> _settle(WidgetTester tester) async {
  // 图片解码走真实时钟，淡入和列表展开走测试时钟。
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 12)),
    );
    await tester.pump(const Duration(milliseconds: 80));
  }
  await tester.pump(const Duration(milliseconds: 400));
  expect(tester.takeException(), isNull);
}

Future<void> _save(WidgetTester tester, String name) async {
  final render = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  expect(downloadCount, 0);
  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1.5);
    try {
      expect(
        Size(image.width.toDouble(), image.height.toDouble()),
        const Size(540, 1188),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_out/$name.png').writeAsBytes(Uint8List.sublistView(bytes!));
    } finally {
      image.dispose();
    }
  });
  debugPrint('saved $name');
}

Future<void> _threadStates(
  WidgetTester tester,
  String prefix,
  ReadingPrefsController reading,
) async {
  final position = tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position;
  Future<void> align(Finder target, double y) async {
    for (var i = 0; i < 8 && target.evaluate().isEmpty; i++) {
      position.jumpTo(position.pixels + 240);
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(target, findsOneWidget);
    final offset = position.pixels + tester.getTopLeft(target).dy - y;
    // 从下方回滚，恢复真实阅读工具栏。
    position.jumpTo((offset + 120).clamp(0, position.maxScrollExtent));
    await tester.pump(const Duration(milliseconds: 400));
    position.jumpTo(offset);
    await _settle(tester);
  }

  Future<void> open(Finder target) async {
    if (target.hitTestable().evaluate().isEmpty) await align(target, 300);
    await tester.tap(target);
    await _settle(tester);
  }

  Future<void> frame(int n) async {
    for (final name in ['thread', 'comments']) {
      await _save(tester, '$prefix-$name-$n');
    }
  }

  await frame(1);
  if (_fontCapture) {
    await tester.tap(find.byTooltip('阅读设置'));
    await _settle(tester);
    await _save(tester, '$prefix-reading-sheet');
    for (final font in [ReadingFont.notoSerif, ReadingFont.wenkai]) {
      tester
          .widget<ReadingFontStrip>(find.byType(ReadingFontStrip))
          .onChanged(font);
      await _settle(tester);
      await _save(tester, '$prefix-font-sheet-${font.name}');
    }
    await tester.tapAt(const Offset(180, 120));
    await _settle(tester);
    for (final font in ReadingFont.values) {
      await tester.runAsync(() => reading.set(ReadingPrefs(font: font)));
      await _settle(tester);
      await _save(tester, '$prefix-font-${font.name}');
    }
    await tester.runAsync(() => reading.set(const ReadingPrefs()));
    await _settle(tester);
  }
  final rating = find.byKey(const PageStorageKey('rating-card'));
  await align(rating, 306);
  final expand = find.text('展开全部 3 条点评');
  if (expand.evaluate().isNotEmpty) await open(expand);
  await align(rating, 306);
  await frame(2);
  final heading = find.byType(ThreadCommentHeading);
  await align(heading, 172);
  final replies = find.byKey(const ValueKey('thread-expand-replies-2'));
  if (replies.evaluate().isNotEmpty) await open(replies);
  await align(heading, 172);
  await frame(3);
  if (prefix == 'misty-light') {
    final third = position.pixels;
    position.jumpTo(position.maxScrollExtent);
    await _settle(tester);
    await frame(4);
    position.jumpTo(third);
    await _settle(tester);
  }
  await open(find.byKey(const ValueKey('post-more-2')));
  await _save(tester, '$prefix-menu');
  await tester.tapAt(const Offset(28, 130));
  await _settle(tester);
}

void main() {
  final images = _Images();
  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      final prefix = '${style.name}-${brightness.name}';
      testWidgets('texture reading $prefix', (tester) async {
        tester.view.devicePixelRatio = 1.5;
        tester.view.physicalSize = const Size(540, 1188);
        const padding = FakeViewPadding(top: 60, bottom: 33);
        tester.view.padding = padding;
        tester.view.viewPadding = padding;
        tester.platformDispatcher.textScaleFactorTestValue = .9;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final previous = imageDiskCache;
        final shadows = debugDisableShadows;
        imageDiskCache = images;
        debugDisableShadows = false;
        try {
          await tester.runAsync(() => _load(images));
          final base = buildAppTheme(brightness, style);
          final theme = base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'QuietOPPO'),
            primaryTextTheme: base.primaryTextTheme.apply(
              fontFamily: 'QuietOPPO',
            ),
          );
          final reading = ReadingPrefsController(directory: () async => null);
          addTearDown(reading.dispose);
          Future<void> mount(Widget home) async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: _boundary,
                child: ReadingScope(
                  controller: reading,
                  child: MaterialApp(
                    debugShowCheckedModeBanner: false,
                    theme: theme,
                    home: home,
                  ),
                ),
              ),
            );
            await _settle(tester);
          }

          final forums = _Forums();
          await mount(
            ThreadDetailPage(
              tid: _tid,
              fid: 150,
              title: _title,
              initialThreaded: true,
              repository: forums,
              loadPage: (page, uid, refresh) async => ThreadDetail(
                tid: _tid,
                fid: 150,
                title: _title,
                forumName: '桌面与外设',
                posts: _posts,
                viewCount: 12873,
                replyCount: 8,
                favoriteCount: 164,
                page: _page,
              ),
              submitReply:
                  ({
                    required tid,
                    required fid,
                    required message,
                    quotePid,
                    page = 1,
                  }) => throw StateError('离线截图不发送'),
            ),
          );
          await _threadStates(tester, prefix, reading);
          final preview = _features['gpu']!;
          final navigator = tester.state<NavigatorState>(
            find.byType(Navigator).first,
          );
          navigator.pushReplacement(
            EditorialArticleRoute(
              builder: (_) => ArticlePage(
                aid: preview.aid,
                title: preview.title,
                preview: preview,
                loadPage: (_, _) async => ArticleContent(
                  ArticleDetail(
                    aid: preview.aid,
                    title: preview.title,
                    categoryName: '显卡',
                    metaRaw: '12月7日 08:08| 发布者: 北窗| 查看: 5323| 评论: 9|',
                    content: const [
                      TextBlock('序言', heading: ContentHeading.small),
                      TextBlock(
                        '在当下年轻人的消费市场中，二次元文化可以说是占据了很大一部分。特别是如今海景房机箱的遍地开花，PC 主机早已不再被藏在桌下，而是成为了玩家表达审美与个性的文化载体。',
                      ),
                      TextBlock(
                        '正因如此，各大硬件厂商也纷纷推出联名或主题款产品。这次拿到的是一张白色主题的 RTX 5060，三风扇设计，背板上印着角色图案。',
                      ),
                      TextBlock('外观', heading: ContentHeading.small),
                      TextBlock('卡身长度约 28 厘米，双槽厚度，放进中塔机箱完全没有压力。'),
                    ],
                    page: _page,
                  ),
                ),
              ),
            ),
          );
          await _settle(tester);
          await _save(tester, '$prefix-article-1');
          final position = tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position;
          position.jumpTo(position.maxScrollExtent);
          await _settle(tester);
          await _save(tester, '$prefix-article-2');
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          imageDiskCache = previous;
          debugDisableShadows = shadows;
        }
      }, skip: !_enabled);
    }
  }
}
