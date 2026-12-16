import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/design/icons.dart';
import 'package:chh_app/design/reading.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/parser/thread_parser.dart';
import 'package:chh_app/ui/quote.dart';
import 'package:chh_app/widgets/post_card.dart';
import 'package:chh_app/widgets/rich_content_text.dart';
import 'package:chh_app/widgets/thread_landing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:chh_app/parser/content_walker.dart';

const _capture = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE1');
const _boundary = ValueKey('rich-editor-reading-capture');
const _font = 'ChhersReadingCapture';

Future<void> _loadFont(
  String family,
  String environmentVariable,
  List<String> paths,
) async {
  final file = [
    if (Platform.environment[environmentVariable] case final String path) path,
    ...paths,
  ].map(File.new).where((file) => file.existsSync()).firstOrNull;
  if (file == null) {
    throw StateError('Set $environmentVariable to a local font.');
  }
  await (FontLoader(
    family,
  )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
}

Future<void> _loadCaptureFonts() => Future.wait([
  _loadFont(_font, 'CHH_CAPTURE_CJK_FONT', [
    '/System/Library/Fonts/Hiragino Sans GB.ttc',
    '/System/Library/Fonts/STHeiti Medium.ttc',
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
  ]),
  _loadFont('serif', 'CHH_CAPTURE_SERIF_FONT', [
    '/System/Library/Fonts/Supplemental/Songti.ttc',
    '/usr/share/fonts/opentype/noto/NotoSerifCJK-Regular.ttc',
  ]),
  _loadFont('monospace', 'CHH_CAPTURE_MONOSPACE_FONT', [
    '/System/Library/Fonts/Menlo.ttc',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  ]),
  _loadFont('Georgia', 'CHH_CAPTURE_GEORGIA_FONT', [
    '/System/Library/Fonts/Supplemental/Georgia.ttf',
    '/usr/share/fonts/truetype/liberation2/LiberationSerif-Regular.ttf',
  ]),
]);

Widget _reader(ThreadDetail thread, Brightness brightness) {
  final post = thread.posts.single;
  final theme = buildAppTheme(brightness);
  final tokens = tokensFor(brightness, AppearanceStyle.cinnabar);
  return MaterialApp(
    theme: _capture
        ? theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: _font))
        : theme,
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: RepaintBoundary(
          key: _boundary,
          child: ColoredBox(
            color: tokens.bg,
            child: Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(thread.title, style: threadTitleStyle(tokens)),
                  ),
                  PostCard.header(post: post, isOpening: true),
                  for (final (index, block) in post.content.indexed)
                    PostCard.block(
                      post: post,
                      isOpening: true,
                      contentBlock: block,
                      contentIndex: index,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _paragraph(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      (widget.data ?? widget.textSpan?.toPlainText()) == text,
);

TextStyle _spanStyle(WidgetTester tester, String text) {
  TextStyle? match(TextSpan span, TextStyle inherited) {
    final style = inherited.merge(span.style);
    if (span.text?.trim() == text) return style;
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child is TextSpan) {
        final found = match(child, style);
        if (found != null) return found;
      }
    }
    return null;
  }

  for (final widget in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    final span = widget.textSpan;
    if (span != null) {
      final found = match(span, widget.style ?? const TextStyle());
      if (found != null) return found;
    }
  }
  throw StateError('No selectable span for $text');
}

Future<void> _savePng(WidgetTester tester, Brightness brightness) async {
  final avatar = find.byKey(const ValueKey('avatar-logo'));
  await tester.runAsync(
    () => precacheImage(
      tester.widget<Image>(avatar).image,
      tester.element(avatar),
    ),
  );
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      expect(image.width, 1170);
      expect(image.height, (boundary.size.height * 3).ceil());
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final dir = Directory('build/qa/rich-editor/phase1');
      await dir.create(recursive: true);
      await File('${dir.path}/reading-${brightness.name}.png').writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

ThreadDetail _threadBody(int tid, String body) => parseThread('''
  <table id="pid1"><tr><td>
    <div class="authi"><strong><a href="space-uid-1.html">示例作者</a></strong></div>
    <a id="postnum1">1#</a>
    <table><tr><td id="postmessage_1">$body</td></tr></table>
  </td></tr></table>
  ''', tid: tid);

Widget _readingBlocks(ThreadDetail thread) => MaterialApp(
  theme: buildAppTheme(Brightness.light),
  home: Scaffold(
    body: ListView(
      children: [
        for (final post in thread.posts)
          for (final (index, block) in post.content.indexed)
            if (block is TextBlock || block is QuoteBlock)
              PostCard.block(
                post: post,
                isOpening: post.floor == 1,
                contentBlock: block,
                contentIndex: index,
              ),
      ],
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_capture) await _loadCaptureFonts();
  });

  for (final brightness in Brightness.values) {
    testWidgets('X5 post displays rich reading styles in ${brightness.name}', (
      tester,
    ) async {
      final thread = parseThread(
        File('test/fixtures/rich_editor_x5_pc.html').readAsStringSync(),
        tid: 900001,
      );
      expect(thread.posts.single.avatarUrl, isNull);
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1170, 3900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_reader(thread, brightness));
      await tester.pumpAndSettle();

      TextStyle style(String text) => _spanStyle(tester, text);
      const largeHeading = '大标题：装机记录';
      const smallHeading = '小标题：硬件清单';
      expect(style(largeHeading).fontSize, closeTo(17 * 1.3, .01));
      expect(style(smallHeading).fontSize, closeTo(17 * 1.12, .01));
      expect(style('小字').fontSize, closeTo(17 * .85, .01));
      expect(style('大字').fontSize, closeTo(17 * 1.12, .01));
      expect(style('图片说明文字').fontSize, closeTo(17 * .85, .01));
      expect(style('非常扎实').fontWeight, FontWeight.bold);
      expect(style('斜体').fontStyle, FontStyle.italic);
      expect(style('下划线').decoration, TextDecoration.underline);
      expect(style('删除线').decoration, TextDecoration.lineThrough);
      expect(style('宋体字').fontFamily, 'ChhersSerif');
      expect(style('等宽 9800X3D').fontFamily, 'monospace');

      final dark = brightness == Brightness.dark;
      for (final (word, lightRgb, darkRgb) in const [
        ('RTX 5090', 0xffce2c31, 0xffff9592),
        ('橙', 0xffcc4e00, 0xffffa057),
        ('绿', 0xff218358, 0xff3dd68c),
        ('蓝', 0xff0d74ce, 0xff70b8ff),
        ('紫', 0xff8145b5, 0xffd19dff),
        ('灰', 0xff60646c, 0xffb0b4ba),
      ]) {
        expect(
          style(word).color,
          isSameColorAs(Color(dark ? darkRgb : lightRgb)),
        );
      }
      final highlight = dark
          ? const Color.fromRGBO(255, 214, 10, .26)
          : const Color(0xffffe770);
      expect(style('68 度').backgroundColor, isSameColorAs(highlight));
      expect(style('高亮加粗').backgroundColor, isSameColorAs(highlight));
      expect(style('高亮加粗').fontWeight, FontWeight.bold);

      const centered = '居中的一段';
      final centeredText = _paragraph(centered);
      expect(
        tester.widget<SelectableText>(centeredText).textAlign,
        TextAlign.center,
      );
      final editor = tester
          .state<EditableTextState>(
            find.descendant(
              of: centeredText,
              matching: find.byType(EditableText),
            ),
          )
          .renderEditable;
      final box = editor
          .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: centered.length),
          )
          .single;
      expect(editor.localToGlobal(box.toRect().center).dx, closeTo(195, 2));
      expect(
        find.descendant(
          of: find.byType(RichContentText),
          matching: find.text('•'),
        ),
        findsNWidgets(2),
      );
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(
        tester.getTopLeft(_paragraph('无序二')).dy -
            tester.getBottomLeft(_paragraph('无序一')).dy,
        lessThan(ReadingMetrics.paragraphGap),
      );
      expect(tester.widget<QuoteView>(find.byType(QuoteView)).text, '引用的一段');
      final divider = find.byType(ContentDivider);
      expect(divider, findsOneWidget);
      expect(
        tester.getTopLeft(_paragraph('图片说明文字')).dy,
        greaterThan(tester.getTopLeft(divider).dy),
      );
      expect(tester.takeException(), isNull);

      if (_capture) await _savePng(tester, brightness);
    });
  }

  for (final tag in ['font size="5"', 'span style="font-size:22px"']) {
    testWidgets('2923306 型大字短楼使用正文基准并保留高亮 ($tag)', (tester) async {
      final thread = _threadBody(2923306, '''
        <$tag><b>合成粗体正文
        <span style="background-color:#00FF00">绿色高亮</span></b></${tag.split(' ').first}>
        <img src="https://example.invalid/picture.jpg">
        ''');
      final post = thread.posts.single;
      expect(post.content.whereType<TextBlock>().single.heading, isNull);
      expect(post.content.whereType<ImageBlock>(), hasLength(1));
      await tester.pumpWidget(_readingBlocks(thread));
      for (final text in ['合成粗体正文', '绿色高亮']) {
        final style = _spanStyle(tester, text);
        expect(style.fontSize, 17);
        expect(style.fontWeight, FontWeight.bold);
      }
      expect(
        _spanStyle(tester, '绿色高亮').backgroundColor,
        const Color(0xff00ff00),
      );
    });
  }

  testWidgets('2192109 存档整楼 size=4 回到各楼阅读字号', (tester) async {
    final thread = parseThread(
      File('test/fixtures/thread_font_size_2192109.html').readAsStringSync(),
      tid: 2192109,
    );
    await tester.pumpWidget(_readingBlocks(thread));
    expect(thread.posts.map((post) => post.pid), [44409514, 44409518]);
    for (final post in thread.posts) {
      final blocks = post.content.whereType<TextBlock>();
      expect(blocks, hasLength(post.floor == 1 ? 6 : 1));
      for (final block in blocks) {
        expect(block.heading, isNull);
        final style = _spanStyle(tester, block.text);
        expect(style.fontSize, post.floor == 1 ? 17 : 16);
        expect(style.fontWeight, FontWeight.bold);
      }
    }
  });

  testWidgets('正文局部 size=6 和 12px 限制一档，引用独立归一', (tester) async {
    final thread = _threadBody(1, '''
      这是一段正常字号的正文，只有少量文字需要强调，其他文字仍按阅读设置的正文大小显示。
      <font size="6">大字</font><span style="font-size:12px">小字</span>
      <blockquote><font size="2"><b>引文字号回到引用基准</b></font></blockquote>
      ''');
    await tester.pumpWidget(_readingBlocks(thread));
    expect(_spanStyle(tester, '大字').fontSize, closeTo(17 * 1.12, .001));
    expect(_spanStyle(tester, '小字').fontSize, closeTo(17 * .85, .001));
    final quote = tester.widget<QuoteView>(find.byType(QuoteView));
    expect(quote.bodyStyle!.fontSize, 15);
    final excerpt = quote.styledText!.children!.single as TextSpan;
    expect(excerpt.style!.fontSize, 15);
    expect(excerpt.style!.fontWeight, FontWeight.bold);
  });

  testWidgets('reading uses bundled Kai and falls back to the default face', (
    tester,
  ) async {
    final body = html
        .parseFragment('<div>默认 <font face="楷體,STKaiti">楷书𠮷</font></div>')
        .children
        .single;
    final block = parseContentBlocks(body).single as TextBlock;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: RichContentText(
            block: block,
            style: const TextStyle(fontFamily: 'ReadingDefault'),
          ),
        ),
      ),
    );
    expect(_spanStyle(tester, '默认').fontFamily, 'ReadingDefault');
    final kai = _spanStyle(tester, '楷书𠮷');
    expect(kai.fontFamily, 'ChhersKai');
    expect(kai.fontFamilyFallback, ['ReadingDefault']);
  });

  testWidgets(
    'dark reading preserves hue when an author color needs contrast',
    (tester) async {
      const lowContrast = Color(0xff38283f);
      const readable = Color(0xffe2d0e6);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const Scaffold(
            body: RichContentText(
              block: TextBlock(
                '低对比色和高对比色',
                nodes: [
                  InlineText('低对比色', style: InlineStyle(color: 0xff38283f)),
                  InlineText('和'),
                  InlineText('高对比色', style: InlineStyle(color: 0xffe2d0e6)),
                ],
              ),
            ),
          ),
        ),
      );

      final fixed = _spanStyle(tester, '低对比色').color!;
      final background = AppTokens.cinnabarDark.bg;
      final contrast =
          (fixed.computeLuminance() + .05) /
          (background.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(3));
      expect(
        HSLColor.fromColor(fixed).hue,
        closeTo(HSLColor.fromColor(lowContrast).hue, 2),
      );
      expect(_spanStyle(tester, '高对比色').color, isSameColorAs(readable));
    },
  );

  testWidgets(
    'a styled link keeps one arrow, and a quote keeps its formatting',
    (tester) async {
      final body = html
          .parseFragment(
            '<div><a href="https://example.invalid/">网页<b>加粗</b></a>'
            '<blockquote>引用 <i>斜体</i></blockquote></div>',
          )
          .children
          .single;
      final post = Post(
        pid: 1,
        floor: 1,
        author: '示例作者',
        timeRaw: '',
        content: parseContentBlocks(body),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: PostCard(post: post, isOpening: true)),
        ),
      );
      expect(find.byIcon(AppIcons.externalLink), findsOneWidget);
      final quote = tester.widget<QuoteView>(find.byType(QuoteView));
      expect(quote.styledText?.toPlainText(), '引用 斜体');
      quote.styledText!.visitChildren((span) {
        if (span is TextSpan && span.text == '斜体') {
          expect(span.style?.fontStyle, FontStyle.italic);
          return false;
        }
        return true;
      });
    },
  );
}
