import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../attachments/attachment_controller.dart';
import 'editor_document.dart';
import 'editor_image_submission.dart';
import 'thread_draft_store.dart';

Iterable<int> deferredEditorPhotos(EditorDocument document) sync* {
  for (final block in document.blocks.whereType<ImageBlock>()) {
    for (final photo in block.photos) {
      if (block.layout != ImageLayout.sequential || photo.crop != null) {
        yield photo.id;
      }
    }
  }
}

class EditorDraft with WidgetsBindingObserver {
  final Object key;
  final String? uid;
  final ThreadDraftStore store;
  final AttachmentController images;
  late final imageSubmission = EditorImageSubmission(
    images,
    onUploaded: changed,
  );
  String title = '';
  EditorDocument document;
  int? typeid;
  List<DraftPhotoSource> _photos = const [];
  Future<void>? _loading;
  bool _loaded = false;
  Timer? _saveTimer;
  bool _persistent = false;
  bool _dirty = false;
  bool _closed = false;

  bool get persistent => _persistent;

  EditorDraft(
    this.key,
    this.store,
    this.images, {
    required this.uid,
    this.document = const EditorDocument([]),
  });

  Future<void> load() => _loaded
      ? Future.value()
      : (_loading ??= _restore().then((_) {
          _loaded = true;
          _loading = null;
        }));

  Future<void> _restore() async {
    if (uid == null) return;
    _persistent = await store.available;
    if (!_persistent) return;
    final snapshot = switch (key) {
      final int fid => await store.read(fid, uid: uid),
      final String target => await store.readReply(target, uid: uid),
      _ => null,
    };
    if (snapshot case final saved?) {
      title = saved.title;
      document = saved.document;
      typeid = saved.typeid;
      imageSubmission.restoreDraft(saved.renditionAids);
      images.restoreDraft(
        saved.photos,
        deferredIds: deferredEditorPhotos(document).toSet(),
      );
    }
    _photos = _photoSources();
    images.addListener(_photosChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  List<DraftPhotoSource> _photoSources() => [
    for (final item in images.items)
      (id: item.id, uri: item.uri, aid: item.aid),
  ];

  void _photosChanged() {
    final next = _photoSources();
    if (listEquals(next, _photos)) return;
    _photos = next;
    changed();
  }

  void changed() {
    if (!_persistent || _closed) return;
    _dirty = true;
    _saveTimer?.cancel();
    switch (WidgetsBinding.instance.lifecycleState) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(flush());
      default:
        _saveTimer = Timer(
          const Duration(seconds: 1),
          () => unawaited(flush()),
        );
    }
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty || _closed) return;
    _dirty = false;
    final referenced = {
      for (final block in document.blocks.whereType<ImageBlock>())
        for (final photo in block.photos) photo.id,
    };
    final snapshot = ThreadDraftSnapshot(
      title: title,
      document: document,
      photos: [
        for (final photo in _photos)
          if (referenced.contains(photo.id)) photo,
      ],
      typeid: typeid,
      renditionAids: imageSubmission.draftAids(document),
    );
    final sources = [for (final photo in _photos) photo.uri];
    final saved = switch (key) {
      final int fid => await store.save(
        fid,
        snapshot,
        uid: uid,
        retainSources: sources,
      ),
      final String target => await store.saveReply(
        target,
        snapshot,
        uid: uid,
        retainSources: sources,
      ),
      _ => false,
    };
    if (!saved && !_closed) _dirty = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从失去焦点就开始写，退到桌面后马上被杀也不丢刚输入的字
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(flush());
    }
  }

  Future<void> clear({bool disposeImages = true}) async {
    _detach();
    if (disposeImages) images.dispose();
    if (!_persistent) return;
    switch (key) {
      case final int fid:
        await store.clear(fid, uid: uid);
      case final String target:
        await store.clearReply(target, uid: uid);
    }
  }

  Future<void> release({required bool disposeImages}) async {
    await flush();
    _detach();
    if (disposeImages) images.dispose();
  }

  void _detach() {
    if (_closed) return;
    _closed = true;
    _saveTimer?.cancel();
    if (_persistent) {
      WidgetsBinding.instance.removeObserver(this);
      images.removeListener(_photosChanged);
    }
  }
}
