/// 编辑器里的图片:选图 → 压缩 → 上传,逐张串行
///
/// 上传成功只代表站点收下了附件;要等正文提交时带上附件编号才归入帖子,
/// 所以这里只管"有哪些已上传的编号",正文拼接与提交字段在 PostRepository。
library;

import 'package:flutter/foundation.dart';

import 'dart:io';
import 'dart:math' as math;

import '../data/post_repository.dart';
import '../data/user_group_levels.dart';
import '../models/models.dart';
import '../parser/upload_parser.dart';
import 'image_pipeline.dart';

enum AttachmentState { waiting, preparing, uploading, done, failed }

class ComposeImage {
  final int id;
  final String uri;
  AttachmentState state = AttachmentState.waiting;

  /// 处理后的本地文件,同时用作缩略图
  String? path;
  String? aid;
  String? error;
  bool deferred = false;

  final String? _uid;

  ComposeImage(this.id, this.uri, {this._uid});

  bool get pending =>
      state == AttachmentState.waiting ||
      state == AttachmentState.preparing ||
      state == AttachmentState.uploading;
}

typedef ImageUploader =
    Future<UploadOutcome> Function(UploadContext context, PreparedImage image);

const _loginRequired = '当前无法上传图片，请确认已登录';
const _limitUnavailable = '没取到图片大小上限，请重试';
const _sizeQuotaUsed = '今天的图片上传总量已用完';
const _countQuotaUsed = '今天的图片上传数量已用完';

/// 用发帖仓库上传处理好的图片
ImageUploader uploaderFor(
  PostRepository repo, {
  required String? Function() currentUid,
}) => (context, image) async {
  final bytes = await File(image.path).readAsBytes();
  if (context.uid != currentUid()) return const UploadFailed(_loginRequired);
  return repo.uploadImage(
    context,
    bytes: bytes,
    filename: image.filename,
    contentType: image.contentType,
  );
};

class AttachmentController extends ChangeNotifier {
  /// 取上传参数(来自发帖/回帖表单页);拿不到说明当前不能上传
  final Future<UploadContext?> Function() loadContext;
  final String? Function() currentUid;
  final ImageUploader upload;
  final Future<UserGroupPermissions?> Function(String uid)?
  loadGroupPermissions;
  final ImagePipeline pipeline;
  final int? Function(UploadContext)? longEdgeLimit;

  /// 单次发布最多带的图片数
  final int limit;

  AttachmentController({
    required this.loadContext,
    required this.currentUid,
    required this.upload,
    this.loadGroupPermissions,
    this.pipeline = const ImagePipeline(),
    this.longEdgeLimit,
    this.limit = 9,
  });

  final _items = <ComposeImage>[];
  var _nextId = 0;
  UploadContext? _context;
  final _loadingContexts = <String, Future<UploadContext>>{};
  int _uploadedCount = 0;
  int _uploadedBytes = 0;
  bool _running = false;
  bool _disposed = false;
  Future<void>? _work;

  List<ComposeImage> get items => List.unmodifiable(_items);
  UploadContext? get uploadContext =>
      _matchesCurrentUid(_context) ? _context : null;
  bool get busy => _items.any((i) => !i.deferred && i.pending);
  bool get hasFailed =>
      _items.any((i) => !i.deferred && i.state == AttachmentState.failed);
  int get remaining => limit - _items.length;

  /// 已上传的附件编号,按选择顺序
  List<String> get aids => [
    for (final i in _items)
      if (i._uid == currentUid() &&
          !i.deferred &&
          i.state == AttachmentState.done)
        i.aid!,
  ];

  /// Reattach a saved editor document to its original local sources.
  void restoreDraft(
    Iterable<({int id, String uri, String? aid})> photos, {
    required Set<int> deferredIds,
  }) {
    assert(_items.isEmpty);
    for (final photo in photos) {
      final item = ComposeImage(photo.id, photo.uri, uid: currentUid())
        ..aid = photo.aid
        ..deferred = deferredIds.contains(photo.id);
      if (photo.aid != null) item.state = AttachmentState.done;
      _items.add(item);
      if (photo.id >= _nextId) _nextId = photo.id + 1;
    }
    _changed();
    _pump();
  }

  Future<void> pick() async {
    if (remaining <= 0) return;
    add(await pickSources(remaining));
  }

  Future<List<String>> pickSources(int limit) async {
    final context = await _requireUploadContext();
    final max = _selectionLimit(context, limit);
    final sources = await pipeline.platform.pick(max);
    final usable = _matchesCurrentUid(context) ? max : 0;
    for (final uri in sources.skip(usable)) {
      discardSource(uri);
    }
    if (!_matchesCurrentUid(context)) {
      throw const ImagePrepException(_loginRequired);
    }
    return sources.take(usable).toList();
  }

  Future<({UploadContext context, int limit, int? gifBytes})>
  cameraUploadOptions({UploadContext? preferredContext}) async {
    if (uploadContext == null) _cacheUploadContext(preferredContext);
    final context = await _requireUploadContext();
    final limit = _selectionLimit(context, remaining);
    final gifBytes = context.allows('gif')
        ? _outputBudget(context, await _baseBudget(context), 'gif')
        : null;
    return (context: context, limit: limit, gifBytes: gifBytes);
  }

  int _selectionLimit(UploadContext context, int limit) {
    _checkQuota(context);
    final count = context.maxAttachNum;
    return count == null ? limit : math.min(limit, count - _uploadedCount);
  }

  void add(List<String> uris) {
    for (final uri in uris) {
      if (_disposed || remaining <= 0) {
        discardSource(uri);
      } else {
        _items.add(ComposeImage(_nextId++, uri, uid: currentUid()));
      }
    }
    _changed();
    _pump();
  }

  ComposeImage? replace(int id, String uri, {bool deferred = false}) {
    final index = _items.indexWhere((item) => item.id == id);
    if (_disposed || index < 0) {
      discardSource(uri);
      return null;
    }
    _discard(_items[index]);
    final item = ComposeImage(_nextId++, uri, uid: currentUid())
      ..deferred = deferred;
    _items[index] = item;
    _changed();
    _pump();
    return item;
  }

  /// Keep the source for editing while excluding it from the background queue
  /// and the post form. A completed upload can be reused if the edit is undone.
  void deferSources(Set<int> ids) {
    var changed = false;
    for (final item in _items) {
      final deferred = ids.contains(item.id);
      if (item.deferred == deferred) continue;
      item.deferred = deferred;
      changed = true;
    }
    if (changed) {
      _changed();
      _pump();
    }
  }

  Future<String> uploadRendition(String uri, {required bool forceJpeg}) async {
    final uid = currentUid();
    await _work;
    if (uid != currentUid()) throw const ImagePrepException(_loginRequired);
    final context = await _requireUploadContext();
    var image = await _prepare(uri, context, forceJpeg: forceJpeg);
    try {
      final outcome = await _uploadWithSizeRetry(
        context,
        image,
        uri: uri,
        forceJpeg: forceJpeg,
        active: () => !_disposed,
        replacePrepared: (retry) => image = retry,
      );
      return switch (outcome) {
        UploadSucceeded(:final aid) => aid,
        UploadFailed(:final message) => throw ImagePrepException(message),
      };
    } finally {
      _discardPreparedFile(uri, image.path).ignore();
    }
  }

  bool _matchesCurrentUid(UploadContext? context) =>
      !_disposed &&
      context != null &&
      context.uid.isNotEmpty &&
      context.uid == currentUid();

  void _cacheUploadContext(UploadContext? context) {
    if (!_matchesCurrentUid(context) || identical(context, _context)) return;
    _context = context;
    _uploadedCount = 0;
    _uploadedBytes = 0;
  }

  Future<UploadContext> _requireUploadContext() {
    final cached = uploadContext;
    if (cached != null) return Future.value(cached);
    final uid = currentUid();
    if (_disposed || uid == null || uid.isEmpty) {
      return Future.error(const ImagePrepException(_loginRequired));
    }
    return _loadingContexts.putIfAbsent(
      uid,
      () => _loadUploadContext(uid).whenComplete(() {
        _loadingContexts.remove(uid);
      }),
    );
  }

  Future<UploadContext> _loadUploadContext(String uid) async {
    final context = await loadContext();
    if (!_disposed && currentUid() == uid) {
      if (context?.uid == uid) {
        _cacheUploadContext(context);
        return context!;
      }
      if (context == null) {
        final group = await loadGroupPermissions?.call(uid);
        if (currentUid() == uid && group?.canUploadImages == false) {
          throw const ImagePrepException('当前等级不能上传图片');
        }
      }
    }
    throw const ImagePrepException(_loginRequired);
  }

  void _checkQuota(UploadContext context) {
    if (!_matchesCurrentUid(context) || !identical(_context, context)) {
      throw const ImagePrepException(_loginRequired);
    }
    final count = context.maxAttachNum;
    if (count != null && count <= _uploadedCount) {
      throw const ImagePrepException(_countQuotaUsed);
    }
    final bytes = context.maxSizePerDay;
    if (bytes != null && bytes <= _uploadedBytes) {
      throw const ImagePrepException(_sizeQuotaUsed);
    }
  }

  Future<int?> _baseBudget(UploadContext context) async {
    _checkQuota(context);
    if (context.maxBytes case final bytes?) return bytes;
    final group = await loadGroupPermissions?.call(context.uid);
    _checkQuota(context);
    if (group == null || !group.hasAttachmentSizeInfo) {
      throw const ImagePrepException(_limitUnavailable);
    }
    return group.maxAttachmentBytes;
  }

  int? _outputBudget(UploadContext context, int? base, String extension) {
    _checkQuota(context);
    final daily = context.maxSizePerDay;
    final limits = [
      ?base,
      ?context.extensionMaxBytes[extension],
      if (daily != null) daily - _uploadedBytes,
    ];
    return limits.isEmpty ? null : limits.reduce(math.min);
  }

  /// The refreshed form proves these unused attachment IDs have gone away.
  Future<bool> reuploadMissing(Set<String> aids, UploadContext? context) async {
    await _work;
    if (!_matchesCurrentUid(context)) return false;
    _cacheUploadContext(context);
    final missing = _items
        .where((item) => item._uid == context?.uid && aids.contains(item.aid))
        .toList();
    for (final item in missing) {
      _discardPrepared(item);
      item
        ..aid = null
        ..error = null
        ..state = AttachmentState.waiting;
    }
    if (missing.isNotEmpty) {
      _changed();
      _pump();
      await _work;
    }
    return _matchesCurrentUid(context) &&
        missing.every(
          (item) => item.deferred || item.state == AttachmentState.done,
        );
  }

  Future<PreparedImage> _prepare(
    String uri,
    UploadContext context, {
    bool forceJpeg = false,
  }) async {
    final base = await _baseBudget(context);
    return pipeline.prepare(
      uri,
      maxBytesForExtension: (extension) =>
          _outputBudget(context, base, extension),
      maxLongEdge: longEdgeLimit?.call(context),
      allowsExtension: context.allows,
      forceJpeg: forceJpeg,
    );
  }

  Future<UploadOutcome> _uploadWithSizeRetry(
    UploadContext context,
    PreparedImage first, {
    required String uri,
    bool forceJpeg = false,
    required bool Function() active,
    required void Function(PreparedImage) replacePrepared,
  }) async {
    if (!active()) return const UploadFailed(_loginRequired);
    _checkQuota(context);
    final outcome = await _uploadAndCount(context, first);
    if (!_matchesCurrentUid(context)) return const UploadFailed(_loginRequired);
    if (outcome is! UploadFailed ||
        outcome.sizeLimitBytes == null ||
        !active() ||
        !identical(uploadContext, context)) {
      return outcome;
    }

    final budget = outcome.sizeLimitBytes!;
    final PreparedImage retry;
    try {
      retry = first.contentType == 'image/gif'
          ? await pipeline.reencodeGif(
              first,
              maxBytes: _outputBudget(context, budget, 'gif')!,
            )
          : await pipeline.prepare(
              uri,
              maxBytesForExtension: (extension) =>
                  _outputBudget(context, budget, extension),
              maxLongEdge: longEdgeLimit?.call(context),
              allowsExtension: context.allows,
              forceJpeg: forceJpeg,
            );
    } catch (_) {
      return _matchesCurrentUid(context)
          ? outcome
          : const UploadFailed(_loginRequired);
    }
    if (!active() || !identical(uploadContext, context)) {
      if (retry.path != first.path) {
        _discardPreparedFile(uri, retry.path).ignore();
      }
      return _matchesCurrentUid(context)
          ? outcome
          : const UploadFailed(_loginRequired);
    }
    replacePrepared(retry);
    if (retry.path != first.path) {
      _discardPreparedFile(uri, first.path).ignore();
    }
    _checkQuota(context);
    return _uploadAndCount(context, retry);
  }

  Future<UploadOutcome> _uploadAndCount(
    UploadContext context,
    PreparedImage image,
  ) async {
    final daily = context.maxSizePerDay;
    if (daily != null && image.size > daily - _uploadedBytes) {
      return const UploadFailed(_sizeQuotaUsed);
    }
    final outcome = await upload(context, image);
    if (outcome is UploadSucceeded && identical(_context, context)) {
      _uploadedCount++;
      _uploadedBytes += image.size;
    }
    return _matchesCurrentUid(context)
        ? outcome
        : const UploadFailed(_loginRequired);
  }

  void retry(int id) {
    final item = _find(id);
    if (item == null || item.state != AttachmentState.failed) return;
    item
      ..state = AttachmentState.waiting
      ..error = null;
    _changed();
    _pump();
  }

  void remove(int id) {
    final item = _find(id);
    if (item == null) return;
    _items.remove(item);
    _discard(item);
    _changed();
  }

  ComposeImage? _find(int id) => _items.where((i) => i.id == id).firstOrNull;

  void _pump() {
    if (_running || _disposed) return;
    _running = true;
    _work = _drain();
  }

  Future<void> _drain() async {
    try {
      while (!_disposed) {
        final next = _items
            .where((i) => !i.deferred && i.state == AttachmentState.waiting)
            .firstOrNull;
        if (next == null) break;
        await _process(next);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _process(ComposeImage item) async {
    try {
      if (item._uid != currentUid()) {
        throw const ImagePrepException(_loginRequired);
      }
      final context = await _requireUploadContext();
      if (!_items.contains(item) || item.deferred) return;
      final cached = _prepared[item.id];
      final daily = context.maxSizePerDay;
      if (cached != null &&
          (cached.$1 != context ||
              (daily != null && cached.$2.size > daily - _uploadedBytes))) {
        _discardPrepared(item);
      }
      // 重试时已经压缩过的文件直接复用
      PreparedImage? prepared;
      if (item.path == null) {
        item.state = AttachmentState.preparing;
        _changed();
        prepared = await _prepare(item.uri, context);
        if (!_items.contains(item)) {
          await _discardPreparedFile(item.uri, prepared.path);
          return;
        }
        item.path = prepared.path;
        _prepared[item.id] = (context, prepared);
      } else {
        prepared = _prepared[item.id]?.$2;
      }
      if (item.deferred) {
        item.state = AttachmentState.waiting;
        _changed();
        return;
      }
      item.state = AttachmentState.uploading;
      _changed();
      final outcome = await _uploadWithSizeRetry(
        context,
        prepared!,
        uri: item.uri,
        active: () => _items.contains(item) && !item.deferred,
        replacePrepared: (retry) {
          item.path = retry.path;
          _prepared[item.id] = (context, retry);
        },
      );
      // 上传途中被移除:结果不再计入
      if (!_items.contains(item)) return;
      switch (outcome) {
        case UploadSucceeded(:final aid):
          item
            ..aid = aid
            ..state = AttachmentState.done;
          _changed();
        case UploadFailed(:final message):
          if (item.deferred) {
            item.state = AttachmentState.waiting;
            _changed();
          } else {
            _fail(item, message);
          }
      }
    } on ImagePrepException catch (e) {
      _fail(item, e.message);
    } catch (_) {
      _fail(item, '图片上传失败，请重试');
    }
  }

  final _prepared = <int, (UploadContext, PreparedImage)>{};

  void _fail(ComposeImage item, String message) {
    if (!_items.contains(item)) return;
    item
      ..state = AttachmentState.failed
      ..error = message;
    _changed();
  }

  void _discard(ComposeImage item) {
    _discardPrepared(item);
    discardSource(item.uri);
  }

  void _discardPrepared(ComposeImage item) {
    _prepared.remove(item.id);
    final path = item.path;
    item.path = null;
    if (path != null) _discardPreparedFile(item.uri, path).ignore();
  }

  Future<void> _discardPreparedFile(String uri, String path) async {
    if (path != _sourcePath(uri)) await pipeline.platform.discard(path);
  }

  void discardSource(String uri) {
    final path = _sourcePath(uri);
    if (path != null) pipeline.platform.discard(path).ignore();
  }

  String? _sourcePath(String uri) {
    final source = Uri.tryParse(uri);
    return source?.scheme == 'file' ? source!.toFilePath() : null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final item in _items) {
      _discard(item);
    }
    _items.clear();
    super.dispose();
  }
}
