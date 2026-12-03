import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:chh_app/core/app_paths.dart';
import 'package:chh_app/editor/editor_document.dart';
import 'package:chh_app/editor/thread_draft_store.dart';
import 'package:flutter_test/flutter_test.dart';

const _uid = '101';

const _empty = ThreadDraftSnapshot(
  title: ' ',
  document: EditorDocument([ParagraphBlock(text: '  ')]),
  photos: [],
);

void main() {
  late Directory workspace;
  late AppPaths paths;
  late ThreadDraftStore store;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('thread-draft-store-');
    paths = AppPaths.forTesting(files: Directory('${workspace.path}/files'));
    store = ThreadDraftStore(paths: paths);
    addTearDown(() => workspace.delete(recursive: true));
  });

  test(
    'a new store reads exact editing data and private photo copies',
    () async {
      final source = await File(
        '${workspace.path}/photo.png',
      ).writeAsBytes([1, 2]);
      const style = EditorInlineStyle(
        bold: true,
        italic: true,
        underline: true,
        strikeThrough: true,
        highlighted: true,
        color: 0xFF123456,
        size: EditorFontSize.large,
        font: EditorFont.kai,
      );
      const crop = Rect.fromLTRB(.1, .2, .9, .8);
      const document = EditorDocument([
        ParagraphBlock(
          text: '[b]字[/b]',
          type: ParagraphType.orderedList,
          alignment: ParagraphAlignment.center,
          styles: [InlineStyleRange(3, 4, style)],
        ),
        DividerBlock(),
        ImageBlock(
          photos: [EditorPhoto(4, crop: crop)],
          layout: ImageLayout.stacked,
          attachmentIds: ['23'],
          compositeAttachmentId: '45',
          caption: '照片说明',
        ),
        ParagraphBlock(),
      ]);
      final snapshot = ThreadDraftSnapshot(
        title: '我的草稿',
        document: document,
        photos: [(id: 4, uri: source.uri.toString(), aid: '23')],
        typeid: 7,
        renditionAids: const {(ImageLayout.stacked, '4:0.1,0.2,0.9,0.8'): '45'},
      );
      expect(await store.save(10, snapshot, uid: _uid), isTrue);
      await source.delete();
      expect(await store.save(10, snapshot, uid: _uid), isTrue);

      final restarted = ThreadDraftStore(paths: paths);
      expect(await restarted.read(11, uid: _uid), isNull);
      final restored = (await restarted.read(10, uid: _uid))!;
      expect(restored.title, snapshot.title);
      expect(restored.typeid, snapshot.typeid);
      expect(restored.renditionAids, snapshot.renditionAids);
      expect(restored.photos.single.aid, '23');
      final photo = File.fromUri(Uri.parse(restored.photos.single.uri));
      expect(
        photo.parent.path,
        endsWith('/thread-drafts-v1/uid-101/10/photos'),
      );
      expect(photo.path, endsWith('.png'));
      expect(await photo.readAsBytes(), [1, 2]);
      final metadata = await File(
        '${photo.parent.parent.path}/draft.json',
      ).readAsString();
      expect(metadata, isNot(contains(workspace.path)));
      final blocks = restored.document.blocks;
      final paragraph = blocks.first as ParagraphBlock;
      expect(paragraph.text, '[b]字[/b]');
      expect(paragraph.type, ParagraphType.orderedList);
      expect(paragraph.alignment, ParagraphAlignment.center);
      expect(paragraph.styles.single.style, style);
      expect(paragraph.styles.single.start, 3);
      expect(paragraph.styles.single.end, 4);
      expect(blocks[1], isA<DividerBlock>());
      final image = blocks[2] as ImageBlock;
      expect(image.layout, ImageLayout.stacked);
      expect(image.photos.single.id, 4);
      expect(image.photos.single.crop, crop);
      expect(image.attachmentIds, ['23']);
      expect(image.compositeAttachmentId, '45');
      expect(image.caption, '照片说明');
      expect((blocks.last as ParagraphBlock).text, '');

      expect(
        await restarted.save(
          10,
          _empty,
          uid: _uid,
          retainSources: [photo.uri.toString()],
        ),
        isTrue,
      );
      expect(await restarted.read(10, uid: _uid), isNull);
      expect(await photo.exists(), isTrue);
      expect(await restarted.clear(10, uid: _uid), isTrue);
      expect(await photo.exists(), isFalse);
    },
  );

  test('a failed copy leaves the previous draft committed', () async {
    final source = await File('${workspace.path}/one.jpg').writeAsBytes([7]);
    final missing = File('${workspace.path}/missing.jpg');
    expect(
      await store.save(
        21,
        const ThreadDraftSnapshot(
          title: '上次保存',
          document: EditorDocument([ParagraphBlock(text: '正文')]),
          photos: [],
        ),
        uid: _uid,
      ),
      isTrue,
    );
    expect(
      await store.save(
        21,
        ThreadDraftSnapshot(
          title: '这次未提交',
          document: const EditorDocument([
            ImageBlock(photos: [EditorPhoto(1), EditorPhoto(2)]),
          ]),
          photos: [
            (id: 1, uri: source.uri.toString(), aid: null),
            (id: 2, uri: missing.uri.toString(), aid: null),
          ],
        ),
        uid: _uid,
      ),
      isFalse,
    );

    final restarted = ThreadDraftStore(paths: paths);
    expect((await restarted.read(21, uid: _uid))?.title, '上次保存');
    final originals = Directory(
      '${workspace.path}/files/thread-drafts-v1/uid-101/21/photos',
    );
    expect(await originals.list().toList(), isEmpty);
  });

  test('legacy nine-grid drafts restore as a filled grid', () async {
    final source = await File('${workspace.path}/photo.png').writeAsBytes([1]);
    const crop = Rect.fromLTRB(.1, 0, .9, 1);
    expect(
      await store.save(
        22,
        ThreadDraftSnapshot(
          title: '旧版组图',
          document: const EditorDocument([
            ImageBlock(
              photos: [
                EditorPhoto(1, crop: crop),
                EditorPhoto(2),
                EditorPhoto(3),
                EditorPhoto(4),
                EditorPhoto(5),
              ],
              layout: ImageLayout.grid,
              caption: '保留说明',
            ),
          ]),
          photos: [
            for (var id = 1; id <= 5; id++)
              (id: id, uri: source.uri.toString(), aid: '${10 + id}'),
          ],
          renditionAids: const {
            (ImageLayout.grid, 'legacy-grid-key'): '77',
            (ImageLayout.sequential, '1:0.1,0.0,0.9,1.0'): '78',
          },
        ),
        uid: _uid,
      ),
      isTrue,
    );
    final files = (await paths.files())!;
    final manifest = File(
      '${files.path}/thread-drafts-v1/uid-101/22/draft.json',
    );
    final json = await manifest.readAsString();
    await manifest.writeAsString(json.replaceAll('"grid"', '"gridNine"'));
    final reopened = ThreadDraftStore(paths: paths);
    final snapshot = (await reopened.read(22, uid: _uid))!;
    final block = snapshot.document.blocks.single as ImageBlock;
    expect(block.layout, ImageLayout.grid);
    expect(block.photos.map((photo) => photo.id), [1, 2, 3, 4, 5]);
    expect(block.photos.first.crop, crop);
    expect(block.caption, '保留说明');
    expect(snapshot.photos.map((photo) => photo.aid), [
      '11',
      '12',
      '13',
      '14',
      '15',
    ]);
    expect(snapshot.renditionAids.values, ['78']);
    expect(await reopened.save(22, snapshot, uid: _uid), isTrue);
    expect(await manifest.readAsString(), isNot(contains('"gridNine"')));
  });

  test(
    'clear runs after a queued save while other boards keep their drafts',
    () async {
      const draft = ThreadDraftSnapshot(
        title: '草稿',
        document: EditorDocument([ParagraphBlock()]),
        photos: [],
      );
      expect(
        await Future.wait([
          store.save(30, draft, uid: _uid),
          store.clear(30, uid: _uid),
          store.save(31, draft, uid: _uid),
        ]),
        [true, true, true],
      );
      final restarted = ThreadDraftStore(paths: paths);
      expect(await restarted.read(30, uid: _uid), isNull);
      expect((await restarted.read(31, uid: _uid))?.title, '草稿');
    },
  );

  test(
    'an invalid photo reference cannot escape or replace its manifest',
    () async {
      final board = await Directory(
        '${workspace.path}/files/thread-drafts-v1/uid-101/40',
      ).create(recursive: true);
      final metadata = File('${board.path}/draft.json');
      final invalid = jsonEncode({
        'version': 1,
        'title': '草稿',
        'typeid': null,
        'blocks': [],
        'photos': [
          {'id': 1, 'file': '../draft.json', 'aid': null},
        ],
        'renditions': [],
      });
      await metadata.writeAsString(invalid);
      expect(await store.read(40, uid: _uid), isNull);
      expect(await store.save(40, _empty, uid: _uid), isFalse);
      expect(await metadata.readAsString(), invalid);
    },
  );

  for (final reply in [false, true]) {
    test(
      '${reply ? 'reply' : 'thread'} drafts are claimed once and isolated',
      () async {
        const fid = 50;
        const target = 'thread:60:70';
        const otherUid = '202';
        final legacy = Directory(
          '${workspace.path}/files/thread-drafts-v1/${reply ? 'reply-60-70' : fid}',
        );
        final photos = await Directory(
          '${legacy.path}/photos',
        ).create(recursive: true);
        await File('${photos.path}/original.jpg').writeAsBytes([2, 4]);
        await File('${legacy.path}/draft.json').writeAsString(
          jsonEncode({
            'version': 1,
            'title': '旧草稿',
            'typeid': null,
            'blocks': [],
            'photos': [
              {'id': 1, 'file': 'original.jpg', 'aid': '123'},
            ],
            'renditions': [],
          }),
        );

        Future<ThreadDraftSnapshot?> read(ThreadDraftStore from, String? uid) =>
            reply ? from.readReply(target, uid: uid) : from.read(fid, uid: uid);
        Future<bool> save(ThreadDraftSnapshot draft, String? uid) => reply
            ? store.saveReply(target, draft, uid: uid)
            : store.save(fid, draft, uid: uid);

        const other = ThreadDraftSnapshot(
          title: '当前账号草稿',
          document: EditorDocument([]),
          photos: [],
        );
        expect(await read(store, null), isNull);
        expect(await save(other, null), isFalse);
        expect(await legacy.exists(), isTrue);

        final claimed = await Future.wait([
          read(store, _uid),
          read(store, otherUid),
        ]);
        expect(claimed.last, isNull);
        expect(claimed.first?.title, '旧草稿');
        expect(await legacy.exists(), isFalse);
        final photo = claimed.first!.photos.single;
        expect(photo.aid, '123');
        final original = File.fromUri(Uri.parse(photo.uri));
        expect(original.path, contains('/uid-101/'));
        expect(await original.readAsBytes(), [2, 4]);
        expect(await save(other, otherUid), isTrue);

        final reopened = ThreadDraftStore(paths: paths);
        expect((await read(reopened, _uid))?.title, '旧草稿');
        expect((await read(reopened, otherUid))?.title, '当前账号草稿');
        expect(await read(reopened, null), isNull);
      },
    );
  }
}
