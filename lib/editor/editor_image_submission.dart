import 'dart:io';

import '../attachments/attachment_controller.dart';
import '../attachments/image_pipeline.dart';
import '../models/models.dart' show PostResult, PostResultKind;
import 'editor_bbcode.dart';
import 'editor_document.dart';
import 'editor_image_layout.dart';

class EditorImageSubmission {
  EditorImageSubmission(this.attachments, {this.onUploaded});

  final AttachmentController attachments;
  final void Function()? onUploaded;
  final _uploaded = <(ImageLayout, String), String>{};

  void restoreDraft(Map<(ImageLayout, String), String> saved) {
    _uploaded.addAll(saved);
  }

  Map<(ImageLayout, String), String> draftAids(EditorDocument document) {
    final keys = <(ImageLayout, String)>{};
    for (final block in document.blocks.whereType<ImageBlock>()) {
      if (block.photos.isEmpty) continue;
      if (block.layout == ImageLayout.sequential) {
        for (final photo in block.photos) {
          if (photo.crop != null) keys.add(_key(block.layout, [photo]));
        }
      } else {
        keys.add(_key(block.layout, block.photos));
      }
    }
    return {for (final key in keys) key: ?_uploaded[key]};
  }

  Future<PostResult> submit(
    EditorDocument draft, {
    required bool Function() active,
    required Future<PostResult> Function(String message, List<String> aids)
    send,
  }) async {
    const failed = PostResult(PostResultKind.failed, '图片上传失败，请重试');
    final ({EditorDocument document, List<String> aids}) prepared;
    try {
      prepared = await resolve(draft);
    } catch (error) {
      return PostResult(
        PostResultKind.failed,
        error is ImagePrepException ? error.message : '图片处理失败，请重试',
      );
    }
    if (!active()) return failed;
    final result = await send(
      const EditorBbcode().encode(prepared.document).trim(),
      prepared.aids,
    );
    final missing = result.missingAttachmentAids;
    if (missing.isEmpty || !active()) return result;

    final ({EditorDocument document, List<String> aids}) rebuilt;
    try {
      _uploaded.removeWhere((_, aid) => missing.contains(aid));
      onUploaded?.call();
      if (!await attachments.reuploadMissing(missing, result.upload) ||
          !active()) {
        return failed;
      }
      rebuilt = await resolve(draft);
    } catch (_) {
      return failed;
    }
    // A legacy attachment reference may have no local original to reupload.
    if (!active() || rebuilt.aids.any(missing.contains)) return failed;
    final retried = await send(
      const EditorBbcode().encode(rebuilt.document).trim(),
      rebuilt.aids,
    );
    return retried.missingAttachmentAids.isEmpty ? retried : failed;
  }

  Future<({EditorDocument document, List<String> aids})> resolve(
    EditorDocument draft,
  ) async {
    final items = {for (final item in attachments.items) item.id: item};
    final blocks = <EditorBlock>[];
    final aids = <String>{};
    final represented = <int>{};
    for (final block in draft.blocks) {
      if (block is! ImageBlock) {
        blocks.add(block);
        continue;
      }
      final local = block.photos;
      if (local.isEmpty) {
        blocks.add(block);
        final composite = block.compositeAttachmentId;
        aids.addAll(
          block.layout != ImageLayout.sequential && composite != null
              ? [composite]
              : block.attachmentIds,
        );
        continue;
      }
      represented.addAll(local.map((photo) => photo.id));
      final ids = block.layout == ImageLayout.sequential
          ? [
              for (final photo in local)
                if (photo.crop == null)
                  items[photo.id]?.aid ?? _unavailable()
                else
                  await _rendition(block.layout, [photo], items),
            ]
          : [await _rendition(block.layout, local, items)];
      blocks.add(ImageBlock(attachmentIds: ids, caption: block.caption));
      aids.addAll(ids);
    }
    final unplaced = [
      for (final item in items.values)
        if (!represented.contains(item.id) &&
            !item.deferred &&
            item.aid != null)
          item.aid!,
    ];
    if (unplaced.isNotEmpty) {
      blocks.add(ImageBlock(attachmentIds: unplaced));
      aids.addAll(unplaced);
    }
    return (document: EditorDocument(blocks), aids: aids.toList());
  }

  Never _unavailable() => throw const ImagePrepException('图片未上传，请重试');

  (ImageLayout, String) _key(ImageLayout layout, List<EditorPhoto> photos) => (
    layout,
    photos
        .map((photo) {
          final r = photo.crop;
          return '${photo.id}:${r?.left},${r?.top},${r?.right},${r?.bottom}';
        })
        .join(';'),
  );

  Future<String> _rendition(
    ImageLayout layout,
    List<EditorPhoto> photos,
    Map<int, ComposeImage> items,
  ) async {
    final key = _key(layout, photos);
    final uploaded = _uploaded[key];
    if (uploaded != null) return uploaded;

    final sources = <EditorCollageSource>[];
    final combined = layout != ImageLayout.sequential;
    var forceJpeg = combined;
    for (final photo in photos) {
      final uri = Uri.tryParse(items[photo.id]?.uri ?? '');
      if (uri == null || uri.scheme != 'file') {
        throw const ImagePrepException('无法读取这张图片，请替换后重试');
      }
      final bytes = await File.fromUri(uri).readAsBytes();
      if (!combined) {
        forceJpeg =
            bytes.length < 4 ||
            bytes[0] != 0x89 ||
            bytes[1] != 0x50 ||
            bytes[2] != 0x4e ||
            bytes[3] != 0x47;
      }
      sources.add((bytes: bytes, crop: photo.crop));
    }
    final raster = combined
        ? await renderEditorCollage(layout, sources)
        : await renderEditorImageCrop(
            sources.single.bytes,
            photos.single.crop!,
          );
    final temp = await Directory.systemTemp.createTemp('chhers-rendition-');
    try {
      final file = await File('${temp.path}/image.png').writeAsBytes(raster);
      final aid = await attachments.uploadRendition(
        file.uri.toString(),
        forceJpeg: forceJpeg,
      );
      _uploaded[key] = aid;
      onUploaded?.call();
      return aid;
    } finally {
      try {
        await temp.delete(recursive: true);
      } on FileSystemException {
        // A temporary file cleanup failure doesn't invalidate its upload.
      }
    }
  }
}
