import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:chh_app/core/app_paths.dart';
import 'package:chh_app/data/post_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/editor/block_editor.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:chh_app/editor/thread_draft_store.dart';
import 'package:chh_app/models/models.dart' hide ImageBlock;
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/new_thread_page.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_voice_fixture.dart';

final _title = find.widgetWithText(TextField, '标题');
final _body = find.descendant(
  of: find.byType(BlockEditor),
  matching: find.byType(TextField),
);

class _ImageFixture implements ImagePlatform {
  _ImageFixture(this.sources);

  final List<String> sources;
  final opened = <String>[];

  @override
  Future<List<String>> pick(int max) async => sources.take(max).toList();

  @override
  Future<SourceImage> open(String uri) async {
    opened.add(uri);
    return SourceImage(
      handle: opened.length,
      width: 120,
      height: 80,
      format: SourceFormat.png,
      size: 800,
    );
  }

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) async => EncodedImage('/fake/attachment-$handle.jpg', 500);

  @override
  Future<EncodedImage> original(int handle) =>
      throw StateError('The fixtures are static PNGs');

  @override
  Future<void> close(int handle) async {}

  @override
  Future<void> discard(String path) async {}
}

class _ThreadTransport extends ChhFetcher {
  int formReads = 0;
  final posts = <Map<String, String>>[];

  @override
  String get name => 'offline thread fixture';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    formReads++;
    return ChhResponse(200, '''
<div id="um"><strong class="vwmy"><a href="space-uid-42.html">作者</a></strong></div>
<form id="postform" action="forum.php?mod=post&amp;fid=7&amp;topicsubmit=yes">
<input type="hidden" name="formhash" value="form-token">
<input type="hidden" name="hash" value="replacement-token">
<textarea name="message"></textarea>
</form>
<script>
var imgUpload = new SWFUpload({file_size_limit: "1024"});
ATTACHNUM['attachused'] = 0;
${formReads == 2 ? "IMGUNUSEDAID[201] = '201';" : ''}
</script>
''');
  }

  @override
  Future<ChhResponse> postForm(Uri url, Map<String, String> form) async {
    posts.add(Map.of(form));
    return const ChhResponse(302, '');
  }
}

AttachmentController _attachments(_ImageFixture platform, List<String> aids) =>
    AttachmentController(
      currentUid: () => '42',
      loadContext: () async =>
          const UploadContext(uid: '42', hash: 'fake', maxBytes: 1024 * 1024),
      pipeline: ImagePipeline(platform),
      upload: (_, _) async {
        final aid = '${101 + aids.length}';
        aids.add(aid);
        return UploadSucceeded(aid);
      },
    );

Future<Uint8List> _png(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(120, 80);
  picture.dispose();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String description, {
  Duration frameStep = const Duration(milliseconds: 16),
}) async {
  // Let the real filesystem/engine reply between explicit widget frames.
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 5)) {
    await tester.pump();
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(frameStep);
  }
  fail('Timed out waiting for $description');
}

Future<GlobalKey<NavigatorState>> _host(WidgetTester tester) async {
  installVoiceFixture();
  await _lifecycle(tester, AppLifecycleState.resumed);
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      navigatorKey: navigator,
      home: const Scaffold(body: Text('测试版块')),
    ),
  );
  return navigator;
}

Future<void> _lifecycle(WidgetTester tester, AppLifecycleState state) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/lifecycle',
      const StringCodec().encodeMessage(state.toString()),
      (_) {},
    );

Future<BlockEditorController> _open(
  WidgetTester tester,
  GlobalKey<NavigatorState> navigator,
  ThreadDraftStore store,
  int fid, {
  required AttachmentController attachments,
  Future<PostResult> Function(String, String, int?)? submit,
  String? Function()? currentUid,
  PostRepository? repository,
}) async {
  final page = NewThreadPage(
    fid: fid,
    forumName: '测试版块',
    draftStore: store,
    currentUid: currentUid ?? () => '42',
    loadForm: () async => const PostForm(
      action: 'unused',
      formhash: 'fake',
      types: [ThreadType(typeid: 7, name: '测试分类', active: true)],
    ),
    createAttachments: () => attachments,
    repository: repository,
    onSubmit:
        submit ??
        (repository == null
            ? (_, _, _) => throw StateError('No submission expected')
            : null),
    formattingTutorial: FormattingTutorial(directory: () async => null),
  );
  unawaited(
    navigator.currentState!.push(MaterialPageRoute<bool>(builder: (_) => page)),
  );
  await _waitFor(
    tester,
    () => find.byType(BlockEditor).evaluate().isNotEmpty,
    'the restored editor',
  );
  await tester.pumpAndSettle();
  return tester.widget<BlockEditor>(find.byType(BlockEditor)).controller;
}

Map<String, dynamic> _manifest(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

void main() {
  testWidgets('topic rebuilds an expired cropped rendition before POST', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync(
      'topic-rendition-recovery-',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    final photo = (await tester.runAsync(
      () async =>
          File('${root.path}/photo.png').writeAsBytes(await _png(Colors.blue)),
    ))!;
    final platform = _ImageFixture([photo.uri.toString()]);
    final transport = _ThreadTransport();
    final repo = PostRepository(ChhClient(fetchers: [transport]));
    final hashes = <String>[];
    final attachments = AttachmentController(
      currentUid: () => '42',
      loadContext: () async => const UploadContext(
        uid: '42',
        hash: 'first-token',
        maxBytes: 1024 * 1024,
      ),
      pipeline: ImagePipeline(platform),
      upload: (context, _) async {
        hashes.add(context.hash);
        expect(transport.posts, isEmpty);
        return UploadSucceeded(['101', '102', '201'][hashes.length - 1]);
      },
    );
    final nav = await _host(tester);
    final editor = await _open(
      tester,
      nav,
      ThreadDraftStore(paths: AppPaths.forTesting()),
      22106,
      attachments: attachments,
      repository: repo,
    );
    await tester.enterText(_title, '带图主题');
    await tester.enterText(_body, '裁剪图片');
    await tester.tap(find.byKey(const ValueKey('attachment-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attachment-gallery')));
    await tester.pumpAndSettle();
    expect(attachments.aids, ['101']);
    final block = editor.document.blocks.whereType<ImageBlock>().single;
    editor.replaceImage(
      block,
      block.copyWith(
        photos: [
          EditorPhoto(
            block.photos.single.id,
            crop: const Rect.fromLTRB(.1, .1, .9, .9),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('发表'));
    await _waitFor(
      tester,
      () => transport.posts.isNotEmpty,
      'the repaired topic POST',
    );
    final fields = transport.posts.single;
    expect(hashes, ['first-token', 'first-token', 'replacement-token']);
    expect(transport.formReads, 2);
    expect(fields['message'], '裁剪图片\n[attachimg]201[/attachimg]');
    expect(fields['attachnew[201][description]'], '');
    expect(fields, isNot(contains('attachnew[102][description]')));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'switching accounts on one board keeps drafts and upload owners separate',
    (tester) async {
      final navigator = await _host(tester);
      final store = ThreadDraftStore(paths: AppPaths.forTesting());
      String? uid = '42';
      String? currentUid() => uid;
      final contextReads = <String?>[];
      final sentHashes = <String>[];
      AttachmentController images() => AttachmentController(
        currentUid: currentUid,
        loadContext: () async {
          contextReads.add(uid);
          return UploadContext(
            uid: uid!,
            hash: 'hash-$uid',
            maxBytes: 1024 * 1024,
          );
        },
        pipeline: ImagePipeline(_ImageFixture(['fixture-photo'])),
        upload: (context, _) async {
          sentHashes.add(context.hash);
          return UploadSucceeded('100${sentHashes.length}');
        },
      );
      Future<BlockEditorController> open() => _open(
        tester,
        navigator,
        store,
        22100,
        attachments: images(),
        currentUid: currentUid,
      );
      Future<void> close() async {
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
      }

      Future<void> pick() async {
        await tester.tap(find.byKey(const ValueKey('attachment-add')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('attachment-gallery')));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.enterText(_title, 'A 的标题');
      await tester.enterText(_body, 'A 的正文');
      await pick();
      await close();
      uid = '43';
      final second = await open();
      expect(tester.widget<TextField>(_title).controller!.text, isEmpty);
      expect(second.document.blocks.whereType<ImageBlock>(), isEmpty);
      await tester.enterText(_title, 'B 的标题');
      await pick();
      expect(contextReads, ['42', '43']);
      expect(sentHashes, ['hash-42', 'hash-43']);
      await close();
      uid = null;
      await open();
      expect(tester.widget<TextField>(_title).controller!.text, isEmpty);
      await tester.enterText(_title, '访客标题');
      await close();
      await open();
      expect(tester.widget<TextField>(_title).controller!.text, isEmpty);
      await close();
      uid = '42';
      final restored = await open();
      expect(tester.widget<TextField>(_title).controller!.text, 'A 的标题');
      expect(restored.activeParagraph.block.text, 'A 的正文');
      expect(
        restored.document.blocks.whereType<ImageBlock>().single.photos,
        hasLength(1),
      );
      await close();
    },
  );

  testWidgets(
    'draft debounce, background flush and empty deletion are scoped by board',
    (tester) async {
      final root = Directory.systemTemp.createTempSync(
        'new-thread-draft-clock-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final store = ThreadDraftStore(paths: AppPaths.forTesting(files: root));
      final navigator = await _host(tester);
      const fid = 22101;
      final file = File('${root.path}/thread-drafts-v1/uid-42/$fid/draft.json');
      await _open(
        tester,
        navigator,
        store,
        fid,
        attachments: _attachments(_ImageFixture([]), []),
      );
      await tester.enterText(_title, '旧标题');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.enterText(_title, '暂停后保存');
      await tester.pump(const Duration(milliseconds: 999));
      expect(file.existsSync(), isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      await _waitFor(tester, file.existsSync, 'the debounced save');
      expect(_manifest(file)['title'], '暂停后保存');

      await tester.enterText(_title, '后台立即保存');
      await _lifecycle(tester, AppLifecycleState.paused);
      // No one-second pump between the last edit and the background save.
      await _waitFor(
        tester,
        () => _manifest(file)['title'] == '后台立即保存',
        'the background save',
        frameStep: Duration.zero,
      );
      await _lifecycle(tester, AppLifecycleState.resumed);

      await tester.enterText(_title, '失焦立即保存');
      await _lifecycle(tester, AppLifecycleState.inactive);
      // Leaving the foreground starts with inactive; a kill right after HOME must not lose the edit.
      await _waitFor(
        tester,
        () => _manifest(file)['title'] == '失焦立即保存',
        'the inactive save',
        frameStep: Duration.zero,
      );
      await _lifecycle(tester, AppLifecycleState.resumed);

      final other = File(
        '${root.path}/thread-drafts-v1/uid-42/${fid + 1}/draft.json',
      );
      unawaited(
        store.save(
          fid + 1,
          const ThreadDraftSnapshot(
            title: '其他版块',
            document: EditorDocument([]),
            photos: [],
          ),
          uid: '42',
        ),
      );
      await _waitFor(tester, other.existsSync, 'the separate board draft');
      await tester.enterText(_title, '');
      await tester.pump(const Duration(seconds: 1));
      await _waitFor(
        tester,
        () => !file.existsSync(),
        'the empty draft deletion',
      );
      expect(_manifest(other)['title'], '其他版块');
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'a fresh process restores photo files, styles and aids and clears them after success',
    (tester) async {
      final root = Directory.systemTemp.createTempSync(
        'new-thread-draft-restart-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final original = Directory('${root.path}/picker-cache')..createSync();
      final files = await tester.runAsync(
        () async => [
          await File(
            '${original.path}/first.png',
          ).writeAsBytes(await _png(Colors.blue)),
          await File(
            '${original.path}/second.png',
          ).writeAsBytes(await _png(Colors.red)),
        ],
      );
      final bytes = [for (final file in files!) file.readAsBytesSync()];
      final navigator = await _host(tester);
      final paths = AppPaths.forTesting(files: root);
      const fid = 22102;
      final board = Directory('${root.path}/thread-drafts-v1/uid-42/$fid');
      final manifest = File('${board.path}/draft.json');
      final firstUploads = <String>[];
      final first = _attachments(
        _ImageFixture([for (final file in files) file.uri.toString()]),
        firstUploads,
      );
      final submissions = <(String, String, int?)>[];
      final firstEditor = await _open(
        tester,
        navigator,
        ThreadDraftStore(paths: paths),
        fid,
        attachments: first,
        submit: (title, message, type) async {
          submissions.add((title, message, type));
          return const PostResult(PostResultKind.failed, '离线提交失败');
        },
      );

      await tester.enterText(_title, '恢复测试');
      await tester.enterText(_body, '[b]测试[/b]');
      final paragraph = firstEditor.activeParagraph.block;
      const style = EditorInlineStyle(italic: true, highlighted: true);
      firstEditor.commitFormatting(
        0,
        paragraph.copyWith(
          type: ParagraphType.smallHeading,
          alignment: ParagraphAlignment.center,
          styles: [const InlineStyleRange(3, 5, style)],
        ),
        insertDivider: false,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('attachment-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('attachment-gallery')));
      await tester.pumpAndSettle();
      expect(first.aids, ['101', '102']);
      final group = firstEditor.document.blocks.whereType<ImageBlock>().single;
      const crop = Rect.fromLTRB(.1, .2, .8, .9);
      firstEditor.replaceImage(
        group,
        group.copyWith(
          layout: ImageLayout.sideBySide,
          caption: '两张照片的说明',
          photos: [
            EditorPhoto(group.photos.first.id, crop: crop),
            group.photos.last,
          ],
        ),
      );
      first.deferSources(group.photos.map((photo) => photo.id).toSet());
      await tester.pumpAndSettle();
      await tester.tap(find.text('发表'));
      await _waitFor(
        tester,
        () => submissions.length == 1,
        'the first fake submission',
      );
      expect(firstUploads, ['101', '102', '103']);
      await _lifecycle(tester, AppLifecycleState.paused);
      await _waitFor(
        tester,
        () =>
            manifest.existsSync() &&
            (_manifest(manifest)['renditions'] as List).isNotEmpty,
        'the draft and uploaded rendition',
      );
      await _lifecycle(tester, AppLifecycleState.resumed);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      original.deleteSync(recursive: true);

      // A new store and controller bypass every cache held by the first editor.
      final newPlatform = _ImageFixture([]);
      final newUploads = <String>[];
      final restoredAttachments = _attachments(newPlatform, newUploads);
      final restored = await _open(
        tester,
        navigator,
        ThreadDraftStore(paths: paths),
        fid,
        attachments: restoredAttachments,
        submit: (title, message, type) async {
          submissions.add((title, message, type));
          return const PostResult(PostResultKind.success, '已发表');
        },
      );
      expect(find.text('恢复测试'), findsOneWidget);
      final restoredParagraph =
          restored.document.blocks.first as ParagraphBlock;
      expect(restoredParagraph.text, '[b]测试[/b]');
      expect(restoredParagraph.type, ParagraphType.smallHeading);
      expect(restoredParagraph.alignment, ParagraphAlignment.center);
      expect(restoredParagraph.styles.single.style, style);
      final restoredGroup = restored.document.blocks
          .whereType<ImageBlock>()
          .single;
      expect(restoredGroup.caption, '两张照片的说明');
      expect(restoredGroup.layout, ImageLayout.sideBySide);
      expect(restoredGroup.photos.first.crop, crop);
      expect(restoredAttachments.items.map((item) => item.aid), ['101', '102']);
      expect(restoredAttachments.items.every((item) => item.deferred), isTrue);
      for (final (index, item) in restoredAttachments.items.indexed) {
        final file = File.fromUri(Uri.parse(item.uri));
        expect(file.parent.path, '${board.path}/photos');
        expect(file.readAsBytesSync(), bytes[index]);
      }
      expect(newPlatform.opened, isEmpty);

      await tester.tap(find.text('发表'));
      await _waitFor(
        tester,
        () =>
            !manifest.existsSync() &&
            find.byType(NewThreadPage).evaluate().isEmpty,
        'the successful post and draft removal',
      );
      expect(submissions[1], submissions.first);
      expect(submissions.last.$2, contains('[attachimg]103[/attachimg]'));
      expect(submissions.last.$3, 7);
      expect(newUploads, isEmpty);
      expect(Directory('${board.path}/photos').listSync(), isEmpty);
    },
  );
}
