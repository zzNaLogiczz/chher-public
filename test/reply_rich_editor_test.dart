import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/attachments/camera_gif_encoder.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:chh_app/core/app_paths.dart';
import 'package:chh_app/data/message_repository.dart';
import 'package:chh_app/data/post_repository.dart';
import 'package:chh_app/data/smiley_store.dart';
import 'package:chh_app/design/composer_tokens.dart';
import 'package:chh_app/design/editor_tokens.dart';
import 'package:chh_app/design/motion.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/typography.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_camera_page.dart' show EditorGifEncoder;
import 'package:chh_app/editor/editor_camera_source.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/editor_image_block.dart';
import 'package:chh_app/editor/formatting_panel.dart';
import 'package:chh_app/editor/formatting_surface.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/editor/paragraph_type_tool.dart';
import 'package:chh_app/editor/thread_draft_store.dart';
import 'package:chh_app/models/models.dart'
    show
        PmConversation,
        PmHistoryPage,
        PostForm,
        PostResult,
        PostResultKind,
        UploadContext;
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/pages/pm_thread_page.dart';
import 'package:chh_app/parser/image_dimensions.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:chh_app/ui/app_button.dart';
import 'package:chh_app/ui/press.dart';
import 'package:chh_app/voice/speech_engine.dart';
import 'package:chh_app/widgets/composer/composer_editor.dart';
import 'package:chh_app/widgets/composer/composer_panel.dart';
import 'package:chh_app/widgets/composer/composer_tool_strip.dart';
import 'package:chh_app/widgets/composer/emoji_panel.dart';
import 'package:chh_app/widgets/composer/voice_bar.dart';
import 'package:chh_app/widgets/composer_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';
import 'support/inline_forum_parser.dart';

const _capture = bool.fromEnvironment('CHH_RICH_EDITOR_PHASE6');
const _captureDir = String.fromEnvironment(
  'CHH_RICH_EDITOR_PHASE6_CAPTURE_DIR',
  defaultValue: 'build/qa/phase6',
);
const _fix6CaptureDir = String.fromEnvironment('CHH_PERF_FIX6_CAPTURE_DIR');
const _boundary = ValueKey('phase6-capture');
const _font = 'ChhersPhase6Capture';
const _captureWidth = 411.0;
const _fixtureDir = 'design-prototypes/thread-redesign-2026-11-15/img';
const _note = '这套桌面音响我也在用，试着换了两种摆位。';
const _quote = '[quote]小林的原始楼层内容[/quote]';
const _gifBytes = 'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
final _photos = [
  for (var i = 1; i <= 3; i++) File('$_fixtureDir/p$i.jpg').absolute,
];

/// 样例图只留本地（design-prototypes 不入库），缺了就跳过依赖它的测试
final _photosReady = _photos.every((file) => file.existsSync());
final _field = find.descendant(
  of: find.byType(BlockEditor),
  matching: find.byType(TextField),
);
final _panel = find.byType(ComposerPanel);
final _aa = find.byType(ParagraphTypeTool);
final _formatting = find.byType(FormattingPanel);
final _voice = find.byType(VoiceBar);

Finder _key(String name) => find.byKey(ValueKey(name));
final _handle = _key('composer-drag-handle');
final _returnToKeyboard = find.byIcon(Icons.keyboard_outlined);
Finder _photo(int id) => _key('editor-image-photo-$id');
Finder _inOverview(Finder item) =>
    find.descendant(of: _key('image-drag-overview'), matching: item);

class _PhotoPlatform implements ImagePlatform {
  List<File> selection = [];
  var picks = 0;
  final _files = <int, File>{};

  @override
  Future<List<String>> pick(int max) async {
    picks++;
    return selection.take(max).map((file) => file.uri.toString()).toList();
  }

  @override
  Future<SourceImage> open(String uri) async {
    final file = File.fromUri(Uri.parse(uri));
    final bytes = file.readAsBytesSync();
    final size = readImageDimensions(bytes)!;
    final handle = _files.length;
    _files[handle] = file;
    return SourceImage(
      handle: handle,
      width: size.width,
      height: size.height,
      format: uri.endsWith('.gif') ? SourceFormat.gif : SourceFormat.jpeg,
      size: bytes.length,
    );
  }

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) => original(handle);

  @override
  Future<EncodedImage> original(int handle) async {
    final file = _files[handle]!;
    return EncodedImage(file.path, file.lengthSync());
  }

  @override
  Future<void> close(int handle) async {}

  @override
  Future<void> discard(String path) async {
    final file = File(path);
    if (file.parent.path.endsWith('/chhers-camera') && file.existsSync()) {
      file.deleteSync();
    }
  }
}

class _ReplyTransport extends ChhFetcher {
  _ReplyTransport({
    this.quoted = false,
    this.quick = false,
    this.checkUnused = false,
    this.acceptReplacement = true,
  });

  final bool quoted;
  final bool quick;
  final bool checkUnused;
  final bool acceptReplacement;
  final replacement = Completer<ChhResponse>();
  final gets = <Uri>[];
  final posts = <Map<String, String>>[];
  final uploads = <UploadFile>[];

  @override
  String get name => 'offline reply fixture';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    gets.add(url);
    final hash = checkUnused && gets.length > 1
        ? 'replacement-token'
        : 'upload-token';
    final unused = checkUnused
        ? "ATTACHNUM['attachused'] = 0;"
              "${gets.length > 2 && acceptReplacement ? "IMGUNUSEDAID[802] = '802';" : ''}"
        : '';
    final quoteFields = quoted
        ? '<input type="hidden" name="noticetrimstr" value="$_quote">'
              '<input type="hidden" name="reppid" value="19">'
              '<input type="hidden" name="noticeauthor" value="server-notice">'
        : '';
    return ChhResponse(200, '''
<div id="um"><strong class="vwmy"><a href="space-uid-42.html">我</a></strong></div>
<form id="${quick ? 'fastpostform' : 'postform'}" action="forum.php?mod=post&amp;tid=8332&amp;replysubmit=yes">
<input type="hidden" name="formhash" value="reply-token">
<input type="hidden" name="hash" value="$hash">
<input type="hidden" id="e_mode" name="wysiwyg" value="1">
$quoteFields
<textarea name="message"></textarea>
</form>
<script>var upload = {file_size_limit: "1024"}; $unused</script>
''');
  }

  @override
  Future<ChhResponse> postMultipart(
    Uri url,
    Map<String, String> fields,
    UploadFile file,
  ) async {
    expect(url.queryParameters['simple'], '2');
    final recovery = checkUnused && uploads.isNotEmpty;
    expect(fields, {
      'uid': '42',
      'hash': recovery ? 'replacement-token' : 'upload-token',
    });
    uploads.add(file);
    if (recovery) return replacement.future;
    return ChhResponse(200, 'DISCUZUPLOAD|0|${800 + uploads.length}|1|0');
  }

  @override
  Future<ChhResponse> postForm(Uri url, Map<String, String> form) async {
    posts.add(Map.of(form));
    return const ChhResponse(302, '');
  }
}

class _Smilies extends SmileyStore {
  _Smilies() : super(ChhClient(fetchers: []));
  int loads = 0;
  final catalog = SmileyCatalog.parse('''
smilies_type['_1'] = ['默认', 'default'];
smilies_array[1][0] = [['1', ':)', 'smile.gif']];
''', siteBase: Uri.parse('http://127.0.0.1:9'));

  @override
  Future<SmileyCatalog?> readCache() async => null;

  @override
  Future<SmileyCatalog> load() async {
    loads++;
    return catalog;
  }
}

class _PrivateMessages extends MessageRepository {
  _PrivateMessages() : super(ChhClient(fetchers: []));

  @override
  Future<PmHistoryPage> conversation(
    String viewUrl, {
    bool refresh = false,
  }) async => const PmHistoryPage([]);
}

class _Camera implements EditorCameraSource {
  _Camera(this.root);
  final Directory root;
  int opened = 0;
  late void Function(GifFrame) _frame;

  @override
  Future<void> open() async => opened++;

  @override
  Widget preview() => const ColoredBox(color: Colors.black);

  @override
  Future<String> takePhoto() async =>
      _photos.first.copySync('${root.path}/camera.jpg').path;

  @override
  Future<void> startFrames(void Function(GifFrame) onFrame) async {
    _frame = onFrame;
  }

  void deliver() {
    final frame = GifFrame(
      width: 1,
      height: 1,
      format: GifFrameFormat.bgra8888,
      planes: [
        GifPlane(
          bytes: Uint8List.fromList([0, 0, 0, 255]),
          rowStride: 4,
          pixelStride: 4,
        ),
      ],
    );
    _frame(frame);
    _frame(frame);
  }

  @override
  int get rotationQuarterTurns => 0;
  @override
  bool get mirror => false;
  @override
  bool get canFlip => false;
  @override
  Future<void> stopFrames() async {}
  @override
  Future<void> flip() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> openSettings() async {}
}

class _ReplyFixture {
  static const formLimitBytes = 3 * 1024 * 1024;

  _ReplyFixture({
    this.initial = '',
    this.quote = false,
    this.imageLimit = 9,
    this.draftKey,
    this.store,
    this.camera,
    this.encodeGif,
    this.submit,
    this.repository,
  });

  final String initial;
  final bool quote;
  final int imageLimit;
  String? draftKey;
  ThreadDraftStore? store;
  final _Camera? camera;
  final EditorGifEncoder? encodeGif;
  final Future<PostResult> Function(String, List<String>)? submit;
  final PostRepository? repository;
  final photos = _PhotoPlatform();
  final smilies = _Smilies();
  final uploads = <PreparedImage>[];
  var contextLoads = 0;
  late final FormattingTutorial tutorial = FormattingTutorial(
    directory: () async => null,
  )..markSelectionLearned();

  AttachmentController createAttachments() => AttachmentController(
    currentUid: () => '42',
    limit: imageLimit,
    loadContext: () async {
      contextLoads++;
      return repository == null
          ? const UploadContext(
              uid: '42',
              hash: 'offline',
              maxBytes: formLimitBytes,
            )
          : repository!.replyUploadContext(tid: 8332, fid: 7);
    },
    pipeline: ImagePipeline(photos),
    upload: repository != null
        ? uploaderFor(repository!, currentUid: () => '42')
        : (_, image) async {
            uploads.add(image);
            return UploadSucceeded('${800 + uploads.length}');
          },
  );

  void show(BuildContext context) {
    ComposerSheet.show(
      context,
      initialText: initial,
      quoteOf: quote ? '小林' : null,
      quoteText: quote ? '小林的原始楼层内容' : null,
      threadTitle: '桌面音响的两种摆位',
      draftKey: draftKey,
      currentUid: () => '42',
      draftStore: store,
      createAttachments: createAttachments,
      createCamera: camera == null ? null : () => camera!,
      encodeCameraGif: encodeGif,
      formattingTutorial: tutorial,
      smilies: smilies,
      onRichSubmit: submit ?? (_, _) => throw StateError('发送仅限 fake 测试'),
    );
  }

  Future<void> mount(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    bool capture = false,
    bool captureKeyboard = false,
    bool reduced = true,
    double width = _captureWidth,
  }) async {
    addTearDown(tutorial.dispose);
    _viewport(tester, ratio: capture ? 3 : 1, width: width);
    const touch = MethodChannel('chh/editor_touch');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(touch, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(touch, null));
    final theme = buildAppTheme(brightness);
    final captureTypeface = TextStyle(fontFamily: capture ? _font : null);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: capture
              ? theme.copyWith(
                  textTheme: theme.textTheme.apply(fontFamily: _font),
                )
              : theme,
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final keyboardHeight = media.viewInsets.bottom;
            final content = MediaQuery(
              data: media.copyWith(disableAnimations: reduced),
              child: captureKeyboard
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        child!,
                        if (keyboardHeight > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: keyboardHeight,
                            child: keyboardHeight < 48
                                ? ColoredBox(
                                    color: theme
                                        .colorScheme
                                        .surfaceContainerHighest,
                                  )
                                : const _CaptureKeyboard(),
                          ),
                      ],
                    )
                  : child!,
            );
            return capture
                ? DefaultTextStyle.merge(
                    style: const TextStyle(fontFamily: _font),
                    child: content,
                  )
                : content;
          },
          home: Scaffold(
            appBar: AppBar(title: Text('帖子', style: captureTypeface)),
            body: Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '硬件与外设',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '桌面音响的两种摆位',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 16),
                    const Text('先把音箱各自往外挪一点，再比较日常听音的位置。'),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: () => show(context),
                      child: Text('打开回帖', style: captureTypeface),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (capture) {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      final context = tester.element(find.text('打开回帖'));
      await tester.runAsync(
        () => Future.wait([
          for (final file in _photos)
            precacheImage(
              ResizeImage(
                FileImage(file),
                width: 1440,
                height: 1440,
                policy: ResizeImagePolicy.fit,
              ),
              context,
            ),
        ]),
      );
    }
    await open(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await _tap(tester, find.text('打开回帖'));
    await _waitFor(tester, () => _field.evaluate().isNotEmpty, '回帖正文');
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, List<File> files) async {
    photos.selection = files;
    await _tap(tester, _key('attachment-add'));
    await _tap(tester, _key('attachment-gallery'));
  }
}

/// Paints the simulated inset for evidence only. Input uses TestTextInput.
class _CaptureKeyboard extends StatelessWidget {
  const _CaptureKeyboard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 8, 5, 14),
        child: Column(
          children: [
            Text(
              '模拟键盘',
              style: TextStyle(
                fontFamily: _font,
                fontSize: 12,
                decoration: TextDecoration.none,
                color: colors.onSurfaceVariant,
              ),
            ),
            for (final row in [
              'Q W E R T Y U I O P',
              'A S D F G H J K L',
              'Shift Z X C V B N M Del',
              '123 , 空格 . 完成',
            ])
              Expanded(
                child: Row(
                  children: [
                    for (final key in row.split(' '))
                      Expanded(
                        flex: key == '空格' ? 4 : 1,
                        child: Container(
                          alignment: Alignment.center,
                          margin: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            key,
                            style: TextStyle(
                              fontFamily: _font,
                              fontSize: 15,
                              decoration: TextDecoration.none,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

void _viewport(
  WidgetTester tester, {
  double ratio = 1,
  double width = _captureWidth,
}) {
  tester.view.devicePixelRatio = ratio;
  tester.view.physicalSize = Size(width, 904) * ratio;
  final padding = FakeViewPadding(top: 24 * ratio, bottom: 24 * ratio);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(tester.view.reset);
}

void _keyboardInset(WidgetTester tester, double inset) {
  final ratio = tester.view.devicePixelRatio;
  tester.view.viewInsets = FakeViewPadding(bottom: inset * ratio);
  tester.view.padding = FakeViewPadding(
    top: 24 * ratio,
    bottom: inset == 0 ? 24 * ratio : 0,
  );
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Finder target) async {
  await _waitFor(tester, () => target.evaluate().isNotEmpty, '显示 $target');
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() ready,
  String description,
) async {
  for (var i = 0; i < 160; i++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue, reason: '等待 $description');
}

BlockEditorController _editor(WidgetTester tester) =>
    tester.widget<BlockEditor>(find.byType(BlockEditor)).controller;

List<ImageBlock> _images(WidgetTester tester) =>
    _editor(tester).document.blocks.whereType<ImageBlock>().toList();

String _text(WidgetTester tester) => _editor(tester).activeParagraph.block.text;

Future<void> _applyKai(WidgetTester tester) async {
  await _tap(tester, _aa);
  await _tap(tester, find.text('选整段'));
  final button = _key('format-font');
  final hold = await tester.startGesture(tester.getCenter(button));
  await tester.pump(const Duration(milliseconds: 420));
  await hold.up();
  await tester.pumpAndSettle();
  await _tap(tester, _key('format-choice-kai'));
  // Dismiss the drawer without touching any other content.
  await tester.tapAt(const Offset(4, 400));
  await tester.pumpAndSettle();
  expect(_key('format-choice-kai'), findsNothing);
}

Future<TestGesture> _lift(WidgetTester tester, Finder source) async {
  await _show(tester, source);
  final pointer = await tester.startGesture(tester.getCenter(source));
  await tester.pump(EditorObjectTokens.liftAfter);
  await tester.pumpAndSettle();
  expect(_key('image-drag-overview'), findsOneWidget);
  return pointer;
}

Future<void> _openLayout(
  WidgetTester tester,
  int firstId,
  String layout,
) async {
  final tag = _key('editor-image-layout-tag-$firstId');
  await _show(tester, tag);
  await _tap(tester, tag);
  final option = _key('image-layout-$layout');
  expect(option, findsOneWidget);
  await _tap(tester, option);
  expect(option, findsOneWidget);
  await tester.tapAt(const Offset(4, 400));
  await tester.pumpAndSettle();
  expect(option, findsNothing);
}

Future<void> _caption(WidgetTester tester, int photo, String text) async {
  final caption = _key('image-caption-placeholder-$photo');
  await _show(tester, caption);
  await _tap(tester, caption);
  await tester.enterText(_key('image-caption-field'), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Aa to keyboard keeps the reply header still as the IME rises', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture().mount(tester, reduced: false);
    await tester.enterText(_field, _note);
    _keyboardInset(tester, 310);
    await tester.pumpAndSettle();
    final dockedTop = tester.getTopLeft(_handle).dy;
    await tester.tap(_aa);
    await tester.pump();
    _keyboardInset(tester, 0);
    await tester.pumpAndSettle();
    expect(_formatting, findsOneWidget);
    final expandedTop = tester.getTopLeft(_handle).dy;
    expect(dockedTop - expandedTop, greaterThan(300));

    await tester.tap(_returnToKeyboard);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    final heights = <(int, double, double)>[];
    for (var frame = 0; frame <= 34; frame++) {
      // Include the platform's startup gap before the first nonzero inset.
      final inset = ((frame - 10) * 31.0).clamp(0.0, 310.0);
      _keyboardInset(tester, inset);
      await tester.pump(const Duration(milliseconds: 16));
      heights.add((frame * 16, inset, tester.getTopLeft(_handle).dy));
    }
    await tester.pumpAndSettle();
    debugPrint('Aa to IME [elapsed ms, inset dp, handle top dp]: $heights');
    expect(
      heights.map((sample) => sample.$3),
      everyElement(closeTo(expandedTop, 1)),
    );
    expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
    expect(tester.getRect(_panel).bottom, closeTo(904 - 310, 1));
    expect(_formatting, findsNothing);
    expect(_text(tester), _note);
  });

  testWidgets('Aa retains the reply surface and tools during IME steps', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture(initial: _note).mount(tester, reduced: false);
    _keyboardInset(tester, 310);
    await tester.pumpAndSettle();
    final strip = find.byType(ComposerToolStrip);
    final surface = find.byType(FormattingSurface);
    await tester.tap(_aa);
    await tester.pump();
    final formattingStrip = tester.widget(strip);
    final formattingBody = tester.widget(surface);
    for (final inset in [289.0, 256.0, 162.0, 55.0, 0.0]) {
      _keyboardInset(tester, inset);
      await tester.pump(const Duration(microseconds: 8333));
      expect(tester.widget(strip), same(formattingStrip));
      expect(tester.widget(surface), same(formattingBody));
    }

    await tester.pumpAndSettle();
    final panel = tester.widget(_formatting);
    await tester.tap(_returnToKeyboard);
    await tester.pump();
    final writingStrip = tester.widget(strip);
    final writingBody = tester.widget(find.byType(BlockEditor));
    for (final inset in [11.0, 34.0, 61.0, 112.0, 159.0]) {
      _keyboardInset(tester, inset);
      await tester.pump(const Duration(microseconds: 8333));
      expect(tester.widget(strip), same(writingStrip));
      expect(tester.widget(find.byType(BlockEditor)), same(writingBody));
      expect(tester.widget(_formatting), same(panel));
    }
  });

  testWidgets('Aa interrupts a rising reply IME without stacking the dock', (
    tester,
  ) async {
    installVoiceFixture();
    final capture = _fix6CaptureDir.isNotEmpty;
    await _ReplyFixture(
      initial: _note,
    ).mount(tester, reduced: false, capture: capture, captureKeyboard: capture);
    final strip = find.byType(ComposerToolStrip);
    final tool = _key('format-font');
    final screenBottom =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final frames =
        <
          ({
            String phase,
            double inset,
            double dock,
            double toolbarBottom,
            bool toolHit,
          })
        >[];

    Future<void> frame(String phase, double inset) async {
      _keyboardInset(tester, inset);
      await tester.pump(const Duration(microseconds: 8333));
      final toolbarBottom = tester.getBottomLeft(strip).dy;
      frames.add((
        phase: phase,
        inset: inset,
        dock: tester.getBottomLeft(_panel).dy - toolbarBottom,
        toolbarBottom: toolbarBottom,
        toolHit: tool.hitTestable().evaluate().isNotEmpty,
      ));
      if (capture && const [1, 2, 4, 8, 13].contains(frames.length - 1)) {
        await _save(
          tester,
          'frame-${(frames.length - 1).toString().padLeft(2, '0')}',
          Brightness.light,
          directory: _fix6CaptureDir,
        );
      }
    }

    _keyboardInset(tester, 310);
    await tester.pumpAndSettle();
    await _tap(tester, _aa);
    _keyboardInset(tester, 0);
    await tester.pumpAndSettle();
    final dockHeight =
        tester.getSize(_formatting).height +
        MediaQuery.paddingOf(tester.element(_panel)).bottom;
    await tester.tap(_returnToKeyboard);
    await frame('restore', 64);
    await frame('restore', 160);
    expect(_aa.hitTestable(), findsOneWidget);
    await tester.tap(_aa);
    await frame('interrupt', 160);
    for (final inset in [
      220.0,
      310.0,
      286.0,
      260.0,
      220.0,
      160.0,
      96.0,
      48.0,
      24.0,
      8.0,
      0.0,
    ]) {
      await frame('hide', inset);
    }
    if (capture) {
      final writer = StringBuffer(
        'frame,phase,ime_dp,dock_dp,toolbar_bottom_dp,tool_hit\n',
      );
      for (final (index, sample) in frames.indexed) {
        writer.writeln(
          '$index,${sample.phase},${sample.inset},${sample.dock},${sample.toolbarBottom},${sample.toolHit}',
        );
      }
      File(
        '$_fix6CaptureDir/geometry.csv',
      ).writeAsStringSync(writer.toString());
    }
    for (final (index, sample) in frames.indexed) {
      final reserved = sample.inset > dockHeight ? sample.inset : dockHeight;
      expect(
        sample.dock + sample.inset,
        closeTo(reserved, 1),
        reason: 'frame $index $sample',
      );
      expect(
        sample.toolbarBottom,
        closeTo(screenBottom - reserved, 1),
        reason: 'frame $index $sample',
      );
      if (sample.inset >= dockHeight) {
        expect(sample.toolHit, isFalse, reason: 'frame $index');
      }
    }
    expect(frames[9].toolHit, isFalse);
    expect(frames[10].toolHit, isTrue);
    expect(frames.last.toolHit, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
    final surface = tester.widget<FormattingSurface>(
      find.byType(FormattingSurface),
    );
    expect(
      surface.session.display.value.blocks.single,
      isA<ParagraphBlock>().having((block) => block.text, 'text', _note),
    );
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'reply Aa reverses repeatedly during IME restore, reduced=$reduced',
      (tester) async {
        installVoiceFixture();
        await _ReplyFixture(initial: _note).mount(tester, reduced: reduced);
        _keyboardInset(tester, 310);
        await tester.pumpAndSettle();
        await _tap(tester, _aa);
        _keyboardInset(tester, 0);
        await tester.pumpAndSettle();
        final strip = find.byType(ComposerToolStrip);
        final screenBottom = tester.getBottomLeft(_panel).dy;
        final dockHeight = screenBottom - tester.getBottomLeft(strip).dy;

        Future<void> step(double inset) async {
          _keyboardInset(tester, inset);
          await tester.pump(const Duration(microseconds: 8333));
          final occupied = inset > dockHeight ? inset : dockHeight;
          expect(
            tester.getBottomLeft(strip).dy,
            closeTo(screenBottom - occupied, 1),
            reason: 'IME inset $inset',
          );
        }

        List<String> inputCalls() => tester.testTextInput.log
            .map((call) => call.method)
            .where(
              (method) => const {
                'TextInput.setClient',
                'TextInput.setEditingState',
                'TextInput.show',
              }.contains(method),
            )
            .toList();

        for (final insets in [
          [0.0],
          [35.0, 105.0],
          [110.0, 245.0, 275.0],
        ]) {
          tester.testTextInput.log.clear();
          await tester.tap(_returnToKeyboard);
          for (final inset in insets) {
            await step(inset);
          }
          final calls = inputCalls();
          expect(calls.take(3), [
            'TextInput.setClient',
            'TextInput.setEditingState',
            'TextInput.show',
          ]);
          expect(
            calls.where((method) => method == 'TextInput.show'),
            hasLength(1),
          );
          expect(tester.testTextInput.isVisible, isTrue);
          if (insets.last > dockHeight) expect(_formatting, findsNothing);
          expect(_aa.hitTestable(), findsOneWidget);

          await tester.tap(_aa);
          await step(insets.last);
          expect(_returnToKeyboard.hitTestable(), findsOneWidget);
          expect(
            inputCalls().where((method) => method == 'TextInput.show'),
            hasLength(1),
          );
          expect(tester.testTextInput.isVisible, isFalse);
          if (insets.last > dockHeight) {
            expect(_key('format-font').hitTestable(), findsNothing);
          }
        }
        for (final inset in [250.0, 190.0, 0.0, 80.0, 0.0]) {
          await step(inset);
        }
        expect(_key('format-font').hitTestable(), findsOneWidget);
        await tester.tap(_returnToKeyboard);
        await step(0);
        expect(_formatting, findsOneWidget);
        await tester.pump(ComposerTokens.emojiKeyboardHandoff);
        await tester.pump();
        expect(_formatting, findsNothing);
        expect(_text(tester), _note);
      },
    );
  }

  testWidgets('Aa ignores the last zero inset from the outgoing keyboard', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture(initial: _note).mount(tester);
    _keyboardInset(tester, 310);
    await tester.pumpAndSettle();
    await _tap(tester, _aa);
    final expandedTop = tester.getTopLeft(_handle).dy;
    _keyboardInset(tester, 120);
    await tester.pumpAndSettle();
    await _tap(tester, _returnToKeyboard);
    for (final inset in [60.0, 0.0, 100.0, 310.0]) {
      _keyboardInset(tester, inset);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
    }
    await tester.pumpAndSettle();
    expect(_formatting, findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('Aa keeps its height when writing resumes in another paragraph', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture(initial: '第一段\n第二段').mount(tester);
    await _tap(tester, _aa);
    final expandedTop = tester.getTopLeft(_handle).dy;
    await tester.tapAt(tester.getCenter(_key('format-paragraph-1')));
    await tester.pumpAndSettle();
    await _tap(tester, _returnToKeyboard);
    expect(_editor(tester).activeBlockIndex, 1);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
  });

  testWidgets('reply tools follow the required order with equal voice gaps', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture().mount(tester);
    final tools = [
      _aa,
      find.byType(ComposerEmojiTool),
      _voice,
      _key('attachment-add'),
      _key('composer-send'),
    ];
    expect(_key('attachment-camera'), findsNothing);
    for (final tool in tools) {
      expect(tool.hitTestable(), findsOneWidget);
    }
    final rects = tools.map(tester.getRect).toList();
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i - 1].right, lessThanOrEqualTo(rects[i].left));
    }
    final leftGap = rects[2].left - rects[1].right;
    final rightGap = rects[3].left - rects[2].right;
    expect(leftGap, greaterThanOrEqualTo(ComposerTokens.capsuleMinSideGap));
    expect(rightGap, closeTo(leftGap, 0.01));
    expect(rects[0].width, 44);
    expect(rects[1].width, 44);
    expect(rects[3].width, 44);
    expect(rects[4].width, greaterThan(44));
  });

  testWidgets('reply image choices preserve the keyboard and dismiss outside', (
    tester,
  ) async {
    final fixture = _ReplyFixture();
    await fixture.mount(tester, reduced: false);
    final add = _key('attachment-add');
    final camera = _key('attachment-camera');
    final gallery = _key('attachment-gallery');
    await tester.enterText(_field, _note);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(camera, findsNothing);
    expect(gallery, findsNothing);

    final press = await tester.startGesture(tester.getCenter(add));
    await tester.pump(const Duration(milliseconds: 500));
    expect(camera, findsNothing);
    await press.up();
    await tester.pumpAndSettle();
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('从相册选择'), findsOneWidget);
    expect(
      tester.getRect(camera).right,
      lessThanOrEqualTo(tester.getRect(gallery).left),
    );
    expect(tester.getCenter(camera).dy, tester.getCenter(gallery).dy);
    expect(tester.getRect(gallery).bottom, lessThan(tester.getRect(add).top));
    expect(tester.testTextInput.isVisible, isTrue);
    expect(fixture.photos.picks, 0);

    await tester.tapAt(tester.getCenter(_aa));
    await tester.pumpAndSettle();
    expect(_formatting, findsNothing);
    expect(camera, findsNothing);
    expect(gallery, findsNothing);
    expect(fixture.photos.picks, 0);
    expect(_text(tester), _note);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await _tap(tester, add);
    expect(gallery, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(gallery, findsNothing);
    expect(_text(tester), _note);

    await fixture.pick(tester, [_photos.first]);
    expect(fixture.photos.picks, 1);
    expect(_images(tester).single.photos, hasLength(1));
    expect(camera, findsNothing);
    expect(gallery, findsNothing);
  });

  testWidgets('reply image tool announces its limit and cannot reopen', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final fixture = _ReplyFixture(imageLimit: 1);
    await fixture.mount(tester);
    await fixture.pick(tester, [_photos.first]);
    final limit = find.bySemanticsLabel('最多 1 张图片');
    expect(limit, findsOneWidget);
    expect(
      tester
          .getSemantics(limit)
          .getSemanticsData()
          .hasAction(ui.SemanticsAction.tap),
      isFalse,
    );
    await _tap(tester, _key('attachment-add'));
    expect(_key('attachment-gallery'), findsNothing);
    expect(_key('attachment-camera'), findsNothing);
    expect(fixture.photos.picks, 1);
    semantics.dispose();
  });

  testWidgets('reply image tool cannot open while sending', (tester) async {
    final result = Completer<PostResult>();
    final fixture = _ReplyFixture(
      initial: _note,
      submit: (_, _) => result.future,
    );
    await fixture.mount(tester);
    await tester.tap(_key('composer-send'));
    await tester.pump();
    expect(
      tester.widget<AppButton>(_key('composer-send')).state,
      AppButtonState.busy,
    );
    await tester.tap(_key('attachment-add'));
    await tester.pump();
    expect(_key('attachment-gallery'), findsNothing);
    expect(_key('attachment-camera'), findsNothing);
    expect(fixture.photos.picks, 0);
    result.complete(const PostResult(PostResultKind.failed, '离线测试'));
    await tester.pumpAndSettle();
  });

  testWidgets('Back from empty Aa follows one spring to the writing dock', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture().mount(tester, reduced: false);
    final dockedTop = tester.getTopLeft(_handle).dy;
    await _tap(tester, _aa);
    final expandedTop = tester.getTopLeft(_handle).dy;
    expect(dockedTop - expandedTop, greaterThan(300));
    expect(_formatting, findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.view.viewInsets.bottom, 0);

    await tester.binding.handlePopRoute();
    await tester.pump(); // Apply the writing layout.
    await tester.pump(); // Start the spring ticker at the same timestamp.
    expect(_formatting, findsNothing);

    final spring = SpringSimulation(
      AppMotion.sheet.description,
      expandedTop,
      dockedTop,
      0,
      snapToEnd: true,
    );
    final tops = [tester.getTopLeft(_handle).dy];
    for (var frame = 1; frame <= 90; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      tops.add(tester.getTopLeft(_handle).dy);
    }
    debugPrint('Aa Back handle top dp (16 ms per frame): $tops');
    for (var frame = 0; frame < tops.length; frame++) {
      // The panel clips the spring's overshoot at the dock. Matching this
      // trajectory bounds every step and catches any pause before the dock.
      final expectedTop = spring.x(frame * .016).clamp(expandedTop, dockedTop);
      expect(tops[frame], closeTo(expectedTop, 0.5), reason: 'Frame $frame');
    }
    expect(tops.last, closeTo(dockedTop, 0.5));
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.view.viewInsets.bottom, 0);
    expect(_text(tester), isEmpty);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'Back from Aa docks without opening the keyboard, reduced=$reduced',
      (tester) async {
        installVoiceFixture();
        await _ReplyFixture(initial: _note).mount(tester, reduced: reduced);
        final dockedTop = tester.getTopLeft(_handle).dy;
        expect(dockedTop, greaterThan(300));
        await _tap(tester, _aa);
        final expandedTop = tester.getTopLeft(_handle).dy;
        expect(expandedTop, lessThan(65));
        expect(_formatting, findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(_formatting, findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        if (reduced) {
          expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
        } else {
          expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
          await tester.pump(); // Start the post-layout spring ticker.
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.getTopLeft(_handle).dy,
            inExclusiveRange(expandedTop, dockedTop),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
        expect(_text(tester), _note);

        await _tap(tester, _handle);
        await _tap(tester, _aa);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
      },
    );

    testWidgets(
      'Aa stays expanded until Back hides the keyboard, reduced=$reduced',
      (tester) async {
        installVoiceFixture();
        await _ReplyFixture(initial: _note).mount(tester, reduced: reduced);
        final dockedTop = tester.getTopLeft(_handle).dy;
        // No positive inset before Aa, even though the input initially has focus.
        await _tap(tester, _aa);
        final expandedTop = tester.getTopLeft(_handle).dy;
        await _tap(tester, _returnToKeyboard);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(_formatting, findsNothing);
        expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
        _keyboardInset(tester, 310);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));

        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(_panel, findsOneWidget);
        for (final inset in [240.0, 150.0, 30.0, 1.0]) {
          _keyboardInset(tester, inset);
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
        }
        _keyboardInset(tester, 0);
        await tester.pump();
        if (reduced) {
          expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
        } else {
          expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
          var lastTop = expandedTop;
          for (var frame = 0; frame < 45; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            final top = tester.getTopLeft(_handle).dy;
            if (frame == 6) {
              expect(top, inExclusiveRange(expandedTop, dockedTop));
            }
            expect(top, inInclusiveRange(lastTop - 1, dockedTop + 1));
            lastTop = top;
          }
        }
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
        expect(_text(tester), _note);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(_panel, findsNothing);
      },
    );
  }

  testWidgets('Aa expansion can be docked by dragging with the IME open', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture(initial: _note).mount(tester, reduced: false);
    _keyboardInset(tester, 310);
    await tester.pumpAndSettle();
    final dockedTop = tester.getTopLeft(_handle).dy;
    await _tap(tester, _aa);
    _keyboardInset(tester, 0);
    await tester.pumpAndSettle();
    final expandedTop = tester.getTopLeft(_handle).dy;
    await _tap(tester, _returnToKeyboard);
    _keyboardInset(tester, 310);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));

    final drag = await tester.startGesture(tester.getCenter(_handle));
    await drag.moveBy(const Offset(0, 24));
    await drag.moveBy(const Offset(0, 120));
    await tester.pump();
    expect(
      tester.getTopLeft(_handle).dy,
      inExclusiveRange(expandedTop, dockedTop),
    );
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
    expect(tester.testTextInput.isVisible, isTrue);

    // A new handoff still expands after the previous one was docked by hand.
    await _tap(tester, _aa);
    _keyboardInset(tester, 0);
    await tester.pumpAndSettle();
    await _tap(tester, _returnToKeyboard);
    expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
  });

  testWidgets('Aa docks on focus loss before the keyboard supplies an inset', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture(initial: _note).mount(tester);
    final dockedTop = tester.getTopLeft(_handle).dy;
    await _tap(tester, _aa);
    final expandedTop = tester.getTopLeft(_handle).dy;
    await _tap(tester, _returnToKeyboard);
    expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
    expect(_text(tester), _note);
  });

  testWidgets(
    'reply photos open the Phase 14 layout drawer and swap in overview',
    (tester) async {
      installVoiceFixture();
      final fixture = _ReplyFixture(initial: _note);
      await fixture.mount(tester);
      await fixture.pick(tester, _photos);
      expect(_images(tester).single.layout, ImageLayout.sequential);
      await _openLayout(tester, 0, 'originalRatio');
      expect(_images(tester).single.layout, ImageLayout.originalRatio);
      final first = _photo(0);
      await _show(tester, first);
      await _tap(tester, first);
      expect(_key('editor-object-panel'), findsOneWidget);
      final source = _photo(2);
      await _show(tester, source);
      await _tap(tester, source);
      expect(
        find.byType(EditorImageView).evaluate().single.widget,
        isA<EditorImageView>().having(
          (view) => view.selectedPhoto,
          'member',
          2,
        ),
      );
      final beforeLift = tester.getRect(_panel);
      final drag = await _lift(tester, source);
      expect(tester.getRect(_panel).top, lessThan(65));
      final target = tester.getCenter(_inOverview(first));
      await drag.moveTo(target + const Offset(0, EditorDragTokens.cardLift));
      await tester.pumpAndSettle();
      expect(find.text('松手：交换位置'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(_images(tester).single.photos.map((photo) => photo.id), [2, 1, 0]);
      expect(_key('image-drag-overview'), findsNothing);
      expect(tester.getRect(_panel).height, closeTo(beforeLift.height, 1));
    },
  );

  testWidgets('reply opens a fake camera and inserts its photo and GIF', (
    tester,
  ) async {
    installVoiceFixture();
    final directory = Directory.systemTemp.createTempSync('chh-reply-camera-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final camera = _Camera(directory);
    final budgets = <int?>[];
    final fixture = _ReplyFixture(
      initial: _note,
      camera: camera,
      encodeGif:
          (
            frames, {
            required targetBytes,
            required rotationQuarterTurns,
            mirror = false,
          }) async {
            expect(frames, hasLength(2));
            budgets.add(targetBytes);
            return CameraGif(
              bytes: base64Decode(_gifBytes),
              duration: const Duration(milliseconds: 200),
              truncated: false,
            );
          },
    );
    await fixture.mount(tester);
    await tester.enterText(_field, _note);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(camera.opened, 0);
    await _tap(tester, _key('attachment-add'));
    expect(camera.opened, 0);
    expect(tester.testTextInput.isVisible, isTrue);
    await _tap(tester, _key('attachment-camera'));
    expect(camera.opened, 1);
    expect(fixture.photos.picks, 0);
    expect(_key('attachment-gallery'), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    final shutter = _key('editor-camera-shutter');
    await _tap(tester, shutter);
    await _waitFor(tester, () => find.text('插入').evaluate().isNotEmpty, '相机托盘');
    final hold = await tester.startGesture(tester.getCenter(shutter));
    await tester.pump(const Duration(milliseconds: 280));
    camera.deliver();
    await tester.pump(const Duration(milliseconds: 500));
    await hold.up();
    await _waitFor(
      tester,
      () => find.text('GIF').evaluate().isNotEmpty,
      '动图入托盘',
    );
    expect(fixture.uploads, isEmpty);
    await _tap(tester, find.text('插入'));
    expect(_images(tester).map((image) => image.photos.length), [1, 1]);
    expect(fixture.uploads.map((upload) => upload.contentType), [
      'image/jpeg',
      'image/gif',
    ]);
    expect(budgets, [_ReplyFixture.formLimitBytes]);
    expect(fixture.contextLoads, 1, reason: '上传复用相机打开时加载的表单');
    await _tap(tester, find.text('取消'));
  }, skip: !_photosReady);

  for (final quoted in [false, true]) {
    testWidgets('reply sends inline BBCode and attachments, quoted=$quoted', (
      tester,
    ) async {
      installVoiceFixture();
      final transport = _ReplyTransport(quoted: quoted);
      final repository = PostRepository(ChhClient(fetchers: [transport]));
      final fixture = _ReplyFixture(
        initial: _note,
        quote: quoted,
        repository: repository,
        submit: (message, images) => repository.reply(
          tid: 8332,
          fid: 7,
          page: 4,
          quotePid: quoted ? 19 : null,
          message: message,
          images: images,
          imagesInMessage: true,
        ),
      );
      await fixture.mount(tester);
      if (quoted) {
        expect(find.text('回复 小林'), findsOneWidget);
        expect(find.text('小林的原始楼层内容'), findsOneWidget);
      }
      await _applyKai(tester);
      await _tap(tester, find.byIcon(Icons.keyboard_outlined));
      await fixture.pick(tester, [_photos.first]);
      await _waitFor(tester, () => transport.uploads.length == 1, '附件上传');
      await _caption(tester, 0, '正面照片');
      expect(transport.posts, isEmpty);
      await _tap(tester, _key('composer-send'));
      await _waitFor(tester, () => transport.posts.isNotEmpty, '回帖提交');
      final fields = transport.posts.single;
      expect(
        fields['message'],
        '[font=楷体,KaiTi,STKaiti,Kaiti SC]$_note[/font]'
        '\n[attachimg]801[/attachimg]\n'
        '[align=center][size=2][color=#8B8D98]正面照片[/color][/size][/align]',
      );
      expect(fields['attachnew[801][description]'], '');
      expect(fields['wysiwyg'], '0');
      expect(fields['formhash'], 'reply-token');
      final request = transport.gets.last.queryParameters;
      expect(request['page'], '4');
      expect(request['repquote'], quoted ? '19' : null);
      expect(fields['noticetrimstr'], quoted ? _quote : null);
      expect(fields['noticeauthor'], quoted ? 'server-notice' : null);
      expect(fields['reppid'], quoted ? '19' : null);
      expect(transport.uploads.single.contentType, 'image/jpeg');
      expect(transport.uploads.single.bytes, _photos.first.readAsBytesSync());
    }, skip: !_photosReady);
  }

  for (final outcome in ['published', 'upload failed', 'still missing']) {
    testWidgets('reply recovers an expired aid once: $outcome', (tester) async {
      installVoiceFixture();
      final transport = _ReplyTransport(
        checkUnused: true,
        acceptReplacement: outcome != 'still missing',
      );
      final repo = PostRepository(ChhClient(fetchers: [transport]));
      final fixture = _ReplyFixture(
        initial: _note,
        repository: repo,
        submit: (message, images) => repo.reply(
          tid: 8332,
          fid: 7,
          message: message,
          images: images,
          imagesInMessage: true,
        ),
      );
      await fixture.mount(tester);
      await fixture.pick(tester, [_photos.first]);
      await _waitFor(
        tester,
        () => transport.uploads.length == 1,
        'initial upload',
      );
      await _tap(tester, _key('composer-send'));
      await _waitFor(
        tester,
        () => transport.uploads.length == 2,
        'replacement upload',
      );
      expect(find.text('发送中'), findsOneWidget);
      expect(transport.gets, hasLength(2));
      expect(transport.posts, isEmpty);
      expect(transport.uploads.last.bytes, transport.uploads.first.bytes);
      transport.replacement.complete(
        outcome == 'upload failed'
            ? const ChhResponse(200, 'DISCUZUPLOAD|2|0|0')
            : const ChhResponse(200, 'DISCUZUPLOAD|0|802|1|0'),
      );
      if (outcome == 'published') {
        await _waitFor(
          tester,
          () => transport.posts.length == 1,
          'confirmed POST',
        );
        final fields = transport.posts.single;
        expect(fields['message'], '$_note\n[attachimg]802[/attachimg]');
        expect(fields['attachnew[802][description]'], '');
        expect(fields, isNot(contains('attachnew[801][description]')));
      } else {
        await _waitFor(
          tester,
          () => find.text('图片上传失败，请重试').evaluate().isNotEmpty,
          'retryable failure',
        );
        expect(transport.posts, isEmpty);
        expect(_images(tester).single.photos, hasLength(1));
        expect(_text(tester), _note);
      }
      expect(transport.gets, hasLength(outcome == 'upload failed' ? 2 : 3));
      expect(transport.uploads, hasLength(2));
    }, skip: !_photosReady);
  }

  testWidgets('formatted text without images uses the quick reply form', (
    tester,
  ) async {
    installVoiceFixture();
    final transport = _ReplyTransport(quick: true);
    final repository = PostRepository(
      ChhClient(fetchers: [transport], dispatchParser: parseForumInline),
    );
    await _ReplyFixture(
      initial: _note,
      submit: (message, images) => repository.reply(
        tid: 8332,
        fid: 7,
        page: 2,
        message: message,
        images: images,
        imagesInMessage: true,
      ),
    ).mount(tester);
    await _applyKai(tester);
    await _tap(tester, find.byIcon(Icons.keyboard_outlined));
    await _tap(tester, _key('composer-send'));
    expect(transport.gets.single.path, '/thread-8332-2-1.html');
    expect(transport.posts.single['wysiwyg'], '0');
    expect(
      transport.posts.single['message'],
      '[font=楷体,KaiTi,STKaiti,Kaiti SC]$_note[/font]',
    );
    expect(transport.uploads, isEmpty);
  });

  testWidgets('reply divider can be deleted and restored with undo', (
    tester,
  ) async {
    installVoiceFixture();
    await _ReplyFixture(initial: _note).mount(tester);
    await _tap(tester, _aa);
    await _tap(tester, _key('format-divider'));
    expect(_key('editor-object-panel'), findsOneWidget);
    await tester.tap(_key('image-tool-delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_editor(tester).document.blocks.whereType<DividerBlock>(), isEmpty);
    await _tap(tester, find.text('撤销'));
    expect(
      _editor(tester).document.blocks.whereType<DividerBlock>(),
      hasLength(1),
    );
  });

  testWidgets(
    'reply draft restores formatting, attachments and target from disk',
    (tester) async {
      installVoiceFixture();
      final root = Directory.systemTemp.createTempSync('chh-reply-draft-');
      addTearDown(() => root.deleteSync(recursive: true));
      final photo = _photos.first.copySync('${root.path}/original.jpg');
      final paths = AppPaths.forTesting(files: root);
      final fixture = _ReplyFixture(
        initial: _note,
        quote: true,
        draftKey: 'thread:8332:19',
        store: ThreadDraftStore(paths: paths),
      );
      await fixture.mount(tester);
      await _applyKai(tester);
      await _tap(tester, find.byIcon(Icons.keyboard_outlined));
      await fixture.pick(tester, [photo]);
      expect(_images(tester).single.photos, hasLength(1));

      await _tap(tester, find.text('取消'));
      await _waitFor(tester, () {
        final manifest = root
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('/draft.json'))
            .firstOrNull;
        final saved = manifest?.readAsStringSync();
        return saved != null &&
            saved.contains(_note) &&
            switch (jsonDecode(saved)) {
              {'photos': [Object()]} => true,
              _ => false,
            };
      }, '含附件的草稿写入磁盘');

      photo.deleteSync();
      fixture.store = ThreadDraftStore(paths: paths);
      fixture.draftKey = 'thread:8332:20';
      await fixture.open(tester);
      expect(_images(tester), isEmpty);
      await _tap(tester, find.text('取消'));
      fixture.draftKey = 'thread:8332:19';
      await fixture.open(tester);
      final editor = _editor(tester);
      final first = editor.document.blocks.first as ParagraphBlock;
      expect(first.text, _note);
      expect(first.styles.single.style.font, EditorFont.kai);
      expect(_images(tester).single.photos, hasLength(1));
      expect(fixture.uploads, hasLength(1));
      final image = tester.widget<EditorImageView>(
        find.byType(EditorImageView),
      );
      final source = File.fromUri(Uri.parse(image.items.values.single.uri));
      expect(source.existsSync(), isTrue);
      expect(source.path, isNot(photo.path));
      expect(find.text('回复 小林'), findsOneWidget);
    },
    skip: !_photosReady,
  );

  testWidgets('reply and PM retain emoji and voice, with plain PM input', (
    tester,
  ) async {
    final speech = installVoiceFixture();
    final fixture = _ReplyFixture();
    await fixture.mount(tester);
    await tester.enterText(_field, '前后');
    await tester.pump();
    _editor(tester).placeCaret(0, const TextPosition(offset: 1));
    await tester.pump();
    final press = await tester.startGesture(tester.getCenter(_voice));
    await tester.pump();
    expect(speech.isActive, isTrue);
    expect(_key('attachment-add').hitTestable(), findsNothing);
    expect(_key('attachment-gallery'), findsNothing);
    speech.emitText(const SpeechText(finalized: '听写', interim: ''));
    await tester.pump(const Duration(milliseconds: 300));
    await press.up();
    await tester.pumpAndSettle();
    expect(_text(tester), '前听写后');
    await _tap(tester, find.text('撤销'));
    expect(_text(tester), '前后');

    final smile = find.byWidgetPredicate(
      (widget) => widget is PressHighlight && widget.semanticLabel == ':)',
    );
    await _tap(tester, find.byType(ComposerEmojiTool));
    expect(find.byType(EmojiPanel), findsOneWidget);
    expect(fixture.smilies.loads, 1);
    await _tap(tester, smile);
    expect(_text(tester), '前:)后');
    await _tap(tester, find.byType(ComposerEmojiTool));
    expect(find.byType(EmojiPanel), findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
    await _tap(tester, find.text('取消'));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: PmThreadPage(
          smilies: fixture.smilies,
          repository: _PrivateMessages(),
          conversation: const PmConversation(
            id: 'offline',
            peer: '小林',
            preview: '',
            timeRaw: '',
            viewUrl: 'http://127.0.0.1:9/home.php?mod=space&do=pm',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ComposerEditor), findsOneWidget);
    expect(_aa, findsNothing);
    expect(find.byType(BlockEditor), findsNothing);
    expect(find.byType(ComposerImageTool), findsNothing);
    expect(_voice, findsOneWidget);
    expect(find.byType(ComposerEmojiTool), findsOneWidget);
    final pm = _key('pm-input');
    await tester.enterText(pm, '私信草稿');
    expect(tester.widget<TextField>(pm).controller!.text, '私信草稿');
    await tester.enterText(pm, '');
    expect(tester.widget<TextField>(pm).controller!.text, isEmpty);
  });

  testWidgets('reply keeps photos for the live session without disk storage', (
    tester,
  ) async {
    installVoiceFixture();
    final fixture = _ReplyFixture(
      initial: _note,
      draftKey: 'thread:8335:20',
      store: ThreadDraftStore(paths: AppPaths.forTesting()),
    );
    await fixture.mount(tester);
    await fixture.pick(tester, [_photos.first]);
    expect(fixture.uploads, hasLength(1));
    await _tap(tester, find.text('取消'));
    await fixture.open(tester);
    expect(_text(tester), _note);
    expect(_images(tester).single.photos, hasLength(1));
    expect(fixture.uploads, hasLength(1));
  }, skip: !_photosReady);

  if (_capture || _fix6CaptureDir.isNotEmpty) setUpAll(_loadFonts);
  for (final theme in Brightness.values) {
    testWidgets(
      'Phase 6 fix3 reply handoff in ${theme.name}',
      (tester) => _withCaptureShadows(() async {
        installVoiceFixture();
        await _ReplyFixture(quote: true).mount(
          tester,
          brightness: theme,
          capture: true,
          captureKeyboard: true,
          reduced: false,
        );
        await tester.enterText(_field, _note);
        await tester.pumpAndSettle();
        final dockedTop = tester.getTopLeft(_handle).dy;
        await _save(tester, '01-docked', theme);

        _keyboardInset(tester, 310);
        await tester.pumpAndSettle();
        await _tap(tester, _aa);
        _keyboardInset(tester, 0);
        await tester.pumpAndSettle();
        final expandedTop = tester.getTopLeft(_handle).dy;
        expect(expandedTop, lessThan(dockedTop));
        expect(_formatting, findsOneWidget);
        await _save(tester, '02-formatting', theme);

        await _tap(tester, _returnToKeyboard);
        _keyboardInset(tester, 310);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.byType(_CaptureKeyboard), findsOneWidget);
        expect(tester.getTopLeft(_handle).dy, closeTo(expandedTop, 1));
        expect(tester.getRect(_panel).bottom, closeTo(594, 1));
        await _save(tester, '03-writing-ime', theme);

        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
        _keyboardInset(tester, 0);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_handle).dy, closeTo(dockedTop, 1));
        expect(_text(tester), _note);
        await _save(tester, '04-after-back', theme);
        debugPrint(
          '${theme.name} handle top (dp): ${dockedTop.toStringAsFixed(1)} → '
          '${expandedTop.toStringAsFixed(1)} → '
          '${expandedTop.toStringAsFixed(1)} → ${dockedTop.toStringAsFixed(1)}',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }),
      skip: !_capture,
    );
  }
  for (final theme in Brightness.values) {
    testWidgets('3x reply screenshots in ${theme.name}', (tester) async {
      installVoiceFixture();
      final fixture = _ReplyFixture(quote: true);
      final testShadows = debugDisableShadows;
      debugDisableShadows = false;
      try {
        await fixture.mount(tester, brightness: theme, capture: true);
        await _save(tester, 'default', theme);
        await tester.enterText(_field, _note);
        await tester.pumpAndSettle();
        await _applyKai(tester);
        await _tap(tester, _key('format-highlight'));
        await _save(tester, 'formatting', theme);
        await _tap(tester, find.byIcon(Icons.keyboard_outlined));
        await tester.pump(ComposerTokens.emojiKeyboardHandoff);
        await tester.pumpAndSettle();
        expect(_formatting, findsNothing);
        await _save(tester, 'styled', theme);

        await fixture.pick(tester, [_photos[0]]);
        await fixture.pick(tester, _photos.skip(1).toList());
        await _openLayout(tester, 1, 'sideBySide');
        await _caption(tester, 0, '近距离试听的摆位');
        final group = _photo(1);
        await _waitFor(
          tester,
          () =>
              _photo(0).hitTestable().evaluate().isNotEmpty &&
              group.hitTestable().evaluate().isNotEmpty,
          '单图和组图',
        );
        await tester.pumpAndSettle();
        await _save(tester, 'photos', theme);

        await _tap(tester, group);
        expect(_key('editor-object-panel'), findsOneWidget);
        await _save(tester, 'selected', theme);
        final drag = await _lift(tester, group);
        expect(_key('image-drag-thumbnail'), findsOneWidget);
        await _save(tester, 'drag-overview', theme);
        await drag.cancel();
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        debugDisableShadows = testShadows;
      }
    }, skip: !_capture);
  }

  for (final width in [411, 360]) {
    for (final theme in Brightness.values) {
      testWidgets(
        'Phase 6 fix2 reply ${width}dp ${theme.name}',
        (tester) => _withCaptureShadows(() async {
          installVoiceFixture();
          final fixture = _ReplyFixture();
          await fixture.mount(
            tester,
            brightness: theme,
            capture: true,
            width: width.toDouble(),
          );
          await _save(tester, 'reply-$width-default', theme);
          _logToolbar(tester, 'reply-$width-default-${theme.name}');

          await _tap(tester, _key('attachment-add'));
          expect(_key('attachment-camera'), findsOneWidget);
          expect(_key('attachment-gallery'), findsOneWidget);
          await _save(tester, 'reply-$width-menu', theme);

          fixture.photos.selection = [_photos.first];
          await _tap(tester, _key('attachment-gallery'));
          await _show(tester, _photo(0));
          await _save(tester, 'reply-$width-photo', theme);
          _logToolbar(tester, 'reply-$width-photo-${theme.name}');
          await tester.pumpWidget(const SizedBox.shrink());
        }),
        skip: !_capture,
      );
    }
  }

  testWidgets(
    'Phase 6 fix2 new thread 411dp light',
    (tester) => _withCaptureShadows(() async {
      installVoiceFixture();
      _viewport(tester, ratio: 3);
      final fixture = _ReplyFixture();
      addTearDown(fixture.tutorial.dispose);
      final theme = buildAppTheme(Brightness.light);
      await tester.pumpWidget(
        RepaintBoundary(
          key: _boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: _font),
            ),
            home: NewThreadPage(
              fid: 7,
              forumName: '硬件与外设',
              loadForm: () async =>
                  const PostForm(action: 'unused', formhash: 'fake'),
              createAttachments: fixture.createAttachments,
              draftStore: ThreadDraftStore(),
              formattingTutorial: fixture.tutorial,
              onSubmit: (_, _, _) => throw StateError('截图不发表帖子'),
            ),
          ),
        ),
      );
      final strip = find.byType(ComposerToolStrip);
      await _waitFor(tester, () => strip.evaluate().isNotEmpty, '发帖工具条');
      await tester.pumpAndSettle();
      _logToolbar(tester, 'new-thread-411-light');
      await _tap(tester, _key('attachment-add'));
      expect(_key('attachment-camera'), findsOneWidget);
      expect(_key('attachment-gallery'), findsOneWidget);
      await _save(tester, 'new-thread-411', Brightness.light);
      await tester.pumpWidget(const SizedBox.shrink());
    }),
    skip: !_capture,
  );
}

Future<void> _withCaptureShadows(Future<void> Function() draw) async {
  final testShadows = debugDisableShadows;
  debugDisableShadows = false;
  try {
    await draw();
  } finally {
    debugDisableShadows = testShadows;
  }
}

void _logToolbar(WidgetTester tester, String scene) {
  final voice = tester.getRect(_voice);
  final leftGap =
      voice.left - tester.getRect(find.byType(ComposerEmojiTool)).right;
  final rightGap = tester.getRect(_key('attachment-add')).left - voice.right;
  final send = _key('composer-send');
  final sendWidth = send.evaluate().isEmpty ? 0.0 : tester.getSize(send).width;
  debugPrint(
    '$scene (dp): capsule=${voice.width}, gaps=$leftGap/$rightGap, send=$sendWidth',
  );
}

Future<void> _loadFonts() async {
  Future<void> fromFile(String family, String path) => (FontLoader(
    family,
  )..addFont(File(path).readAsBytes().then(ByteData.sublistView))).load();
  await Future.wait([
    fromFile(
      _font,
      Platform.environment['CHH_CAPTURE_CJK_FONT'] ??
          '/System/Library/Fonts/Hiragino Sans GB.ttc',
    ),
    fromFile(AppType.kaiFontFamily, 'assets/fonts/ChhersKai-Regular.ttf'),
    (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
    (FontLoader('packages/solar_icons/SolarIcons')..addFont(
          rootBundle.load('packages/solar_icons/fonts/SolarIcons.ttf'),
        ))
        .load(),
  ]);
}

Future<void> _save(
  WidgetTester tester,
  String scene,
  Brightness theme, {
  String directory = _captureDir,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      expect(
        (image.width, image.height),
        (
          tester.view.physicalSize.width.toInt(),
          tester.view.physicalSize.height.toInt(),
        ),
      );
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final folder = Directory(directory)..createSync(recursive: true);
      await File(
        '${folder.path}/$scene-${theme.name}.png',
      ).writeAsBytes(Uint8List.sublistView(data));
    } finally {
      image.dispose();
    }
  });
}
