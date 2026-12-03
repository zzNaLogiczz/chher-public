import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Rect;

import '../core/app_log.dart';
import '../core/app_paths.dart';
import 'editor_document.dart';

typedef DraftPhotoSource = ({int id, String uri, String? aid});
typedef _DraftKey = (String? uid, Object target);

class ThreadDraftSnapshot {
  const ThreadDraftSnapshot({
    required this.title,
    required this.document,
    required this.photos,
    this.typeid,
    this.renditionAids = const {},
  });

  final String title;
  final EditorDocument document;
  final List<DraftPhotoSource> photos;
  final int? typeid;
  final Map<(ImageLayout, String), String> renditionAids;

  bool get _isEmpty =>
      title.trim().isEmpty &&
      photos.isEmpty &&
      document.blocks.every(
        (block) => block is ParagraphBlock && block.text.trim().isEmpty,
      );
}

class ThreadDraftStore {
  ThreadDraftStore({AppPaths? paths})
    : _paths =
          paths ??
          (Platform.isAndroid || Platform.isIOS ? AppPaths.instance : null);

  static final shared = ThreadDraftStore();
  static const _folder = 'thread-drafts-v1';
  static final _photoName = RegExp(r'^[A-Za-z0-9_-]+\.[a-z0-9]{1,8}$');
  static final _extension = RegExp(r'\.[a-z0-9]{1,8}$');
  static final _random = Random.secure();

  final AppPaths? _paths;
  Future<Directory?>? _root;
  static final _replyKey = RegExp(r'^thread:([0-9]+):([0-9]+)$');
  static final _uid = RegExp(r'^[1-9][0-9]*$');
  static bool supportsReplyKey(String key) => _replyKey.hasMatch(key);
  final _pending = <String, Future<void>>{};
  final _unreadable = <_DraftKey>{};
  final _copies = <_DraftKey, Map<String, String>>{};

  Future<Directory?>? get _directory => _root ??= _paths?.subdir(_folder);
  Future<bool> get available async => await _directory != null;

  Future<ThreadDraftSnapshot?> read(int fid, {required String? uid}) =>
      _read((uid, fid));
  Future<ThreadDraftSnapshot?> readReply(
    String target, {
    required String? uid,
  }) => _read((uid, target));

  Future<ThreadDraftSnapshot?> _read(_DraftKey key) => _run(
    key,
    (board) async {
      final file = File('${board.path}/draft.json');
      try {
        if (!await file.exists()) {
          _unreadable.remove(key);
          return null;
        }
        final snapshot = _decode(
          jsonDecode(await file.readAsString()),
          Directory('${board.path}/photos'),
        );
        _unreadable.remove(key);
        return snapshot;
      } on IOException {
        _unreadable.add(key);
        AppLog.w('DRAFT', '草稿读取失败');
        return null;
      } on FormatException {
        _unreadable.add(key);
        AppLog.w('DRAFT', '草稿格式无法读取');
        return null;
      }
    },
    unavailable: null,
    claimLegacy: true,
  );

  Future<bool> save(
    int fid,
    ThreadDraftSnapshot snapshot, {
    required String? uid,
    Iterable<String> retainSources = const [],
  }) => _save((uid, fid), snapshot, retainSources: retainSources);

  Future<bool> saveReply(
    String target,
    ThreadDraftSnapshot snapshot, {
    required String? uid,
    Iterable<String> retainSources = const [],
  }) => _save((uid, target), snapshot, retainSources: retainSources);

  Future<bool> _save(
    _DraftKey key,
    ThreadDraftSnapshot snapshot, {
    Iterable<String> retainSources = const [],
  }) {
    final retained = retainSources.toList();
    return _run(key, (board) async {
      if (_unreadable.contains(key)) return false;
      final metadata = File('${board.path}/draft.json');
      final originals = Directory('${board.path}/photos');
      final priorCopies = _copies[key] ?? const <String, String>{};
      final copies = <String, String>{};
      final created = <File>[];
      final temporary = File('${metadata.path}.tmp');
      try {
        if (snapshot._isEmpty) {
          await _removeIfPresent(metadata);
        } else {
          await board.create(recursive: true);
          for (final photo in snapshot.photos) {
            final uri = photo.uri;
            copies[uri] ??= await _copyPhoto(
              uri,
              originals,
              priorCopies[uri],
              created,
            );
          }
          await temporary.writeAsString(
            jsonEncode(_encode(snapshot, copies)),
            flush: true,
          );
          await temporary.rename(metadata.path);
        }
      } on IOException {
        for (final file in [temporary, ...created]) {
          await _tryRemove(file);
        }
        AppLog.w('DRAFT', '草稿保存失败');
        return false;
      }

      // Keep originals used by the current edit session while an undo is available.
      final used = {
        ...copies.values,
        for (final uri in retained)
          ?(_ownedName(originals, uri) ?? priorCopies[uri]),
      };
      await _prune(originals, used);
      if (used.isEmpty) {
        _copies.remove(key);
      } else {
        _copies[key] = {
          for (final entry in priorCopies.entries)
            if (used.contains(entry.value)) entry.key: entry.value,
          ...copies,
        };
      }
      return true;
    }, unavailable: false);
  }

  Future<bool> clear(int fid, {required String? uid}) => _clear((uid, fid));
  Future<bool> clearReply(String target, {required String? uid}) =>
      _clear((uid, target));

  Future<bool> _clear(_DraftKey key) => _run(key, (board) async {
    try {
      await _removeIfPresent(File('${board.path}/draft.json'));
    } on IOException {
      AppLog.w('DRAFT', '草稿删除失败');
      return false;
    }
    _copies.remove(key);
    _unreadable.remove(key);
    await _tryRemove(File('${board.path}/draft.json.tmp'));
    await _prune(Directory('${board.path}/photos'), const {});
    return true;
  }, unavailable: false);

  Future<T> _run<T>(
    _DraftKey key,
    Future<T> Function(Directory) action, {
    required T unavailable,
    bool claimLegacy = false,
  }) {
    final (uid, target) = key;
    if (uid == null || !_uid.hasMatch(uid)) return Future.value(unavailable);
    final match = target is String ? _replyKey.firstMatch(target) : null;
    final name = switch (target) {
      int() when target >= 0 => '$target',
      _ when match != null => 'reply-${match[1]}-${match[2]}',
      _ => null,
    };
    if (name == null) return Future.value(unavailable);
    // Serialize a legacy claim across accounts of the same target.
    final operation = (_pending[name] ?? Future<void>.value()).then((_) async {
      final root = await _directory;
      if (root == null) return unavailable;
      final board = Directory('${root.path}/uid-$uid/$name');
      if (claimLegacy) {
        final legacy = Directory('${root.path}/$name');
        try {
          if (!await board.exists() &&
              await File('${legacy.path}/draft.json').exists()) {
            await board.parent.create(recursive: true);
            await legacy.rename(board.path);
          }
        } on IOException {
          _unreadable.add(key);
          AppLog.w('DRAFT', '旧草稿迁移失败');
          return unavailable;
        }
      }
      return action(board);
    });
    final completed = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending[name] = completed;
    unawaited(
      completed.then((_) {
        if (identical(_pending[name], completed)) _pending.remove(name);
      }),
    );
    return operation;
  }

  static String? _ownedName(Directory directory, String source) {
    final uri = _localUri(source);
    if (uri == null || uri.pathSegments.isEmpty) return null;
    final file = File.fromUri(uri);
    final name = uri.pathSegments.last;
    return file.parent.path == directory.path && _photoName.hasMatch(name)
        ? name
        : null;
  }

  static Uri? _localUri(String source) {
    final uri = Uri.tryParse(source);
    return uri?.scheme == 'file' &&
            uri!.hasAbsolutePath &&
            uri.authority.isEmpty &&
            !uri.hasQuery &&
            !uri.hasFragment
        ? uri
        : null;
  }

  static Future<String> _copyPhoto(
    String source,
    Directory directory,
    String? previous,
    List<File> created,
  ) async {
    final owned = _ownedName(directory, source);
    if (owned != null) return owned;
    if (previous != null &&
        await File('${directory.path}/$previous').exists()) {
      return previous;
    }
    final uri = _localUri(source);
    if (uri == null) throw const FileSystemException();
    final ext =
        _extension.firstMatch(uri.path.toLowerCase())?.group(0) ?? '.img';
    final token = base64Url
        .encode(List.generate(16, (_) => _random.nextInt(256)))
        .replaceAll('=', '');
    final name = '$token$ext';
    await directory.create(recursive: true);
    final temporary = File('${directory.path}/$name.tmp');
    created.add(temporary);
    await File.fromUri(uri).copy(temporary.path);
    final output = await temporary.open(mode: FileMode.append);
    try {
      await output.flush();
    } finally {
      await output.close();
    }
    final photo = await temporary.rename('${directory.path}/$name');
    created.add(photo);
    return name;
  }

  static Future<void> _removeIfPresent(File file) async {
    if (await file.exists()) await file.delete();
  }

  static Future<void> _tryRemove(FileSystemEntity file) async {
    try {
      await file.delete();
    } on IOException {
      // Uncommitted or unreferenced files can be collected by the next save.
    }
  }

  static Future<void> _prune(Directory originals, Set<String> retain) async {
    try {
      if (!await originals.exists()) return;
      await for (final entity in originals.list(followLinks: false)) {
        if (entity is Directory) continue;
        final name = entity.uri.pathSegments.last;
        if (!retain.contains(name)) await _tryRemove(entity);
      }
    } on IOException {
      // The manifest has already been committed.
    }
  }

  static Map<String, Object?> _encode(
    ThreadDraftSnapshot snapshot,
    Map<String, String> files,
  ) => {
    'version': 1,
    'title': snapshot.title,
    'typeid': snapshot.typeid,
    'blocks': snapshot.document.blocks.map(_encodeBlock).toList(),
    'photos': [
      for (final photo in snapshot.photos)
        {'id': photo.id, 'file': files[photo.uri], 'aid': photo.aid},
    ],
    'renditions': [
      for (final entry in snapshot.renditionAids.entries)
        {'layout': entry.key.$1.name, 'key': entry.key.$2, 'aid': entry.value},
    ],
  };

  static ThreadDraftSnapshot _decode(Object? json, Directory originals) {
    if (json case {
      'version': 1,
      'title': final String title,
      'typeid': final int? typeid,
      'blocks': final List<Object?> blocks,
      'photos': final List<Object?> photos,
      'renditions': final List<Object?> renditions,
    }) {
      return ThreadDraftSnapshot(
        title: title,
        typeid: typeid,
        document: EditorDocument(blocks.map(_decodeBlock).toList()),
        photos: photos.map((photo) {
          if (photo case {
            'id': final int id,
            'file': final String name,
            'aid': final String? aid,
          } when id >= 0 && _photoName.hasMatch(name)) {
            return (
              id: id,
              uri: File('${originals.path}/$name').uri.toString(),
              aid: aid,
            );
          }
          throw const FormatException('Invalid draft photo');
        }).toList(),
        renditionAids: Map.fromEntries(
          renditions.expand((rendition) {
            if (rendition case {
              'layout': final String layout,
              'key': final String key,
              'aid': final String aid,
            }) {
              // An attachment made with the old grid may contain blank cells.
              // Recompose it from the draft photos when the draft is posted.
              if (layout == 'gridNine') return const [];
              return [MapEntry((_enum(ImageLayout.values, layout), key), aid)];
            }
            throw const FormatException('Invalid draft rendition');
          }),
        ),
      );
    }
    throw const FormatException('Invalid draft');
  }

  static Map<String, Object?> _encodeBlock(EditorBlock block) =>
      switch (block) {
        ParagraphBlock() => {
          'kind': 'paragraph',
          'text': block.text,
          'type': block.type.name,
          'alignment': block.alignment.name,
          'styles': block.styles.map(_encodeStyle).toList(),
        },
        ImageBlock() => {
          'kind': 'image',
          'photos': [
            for (final photo in block.photos)
              {
                'id': photo.id,
                if (photo.crop case final crop?)
                  'crop': [crop.left, crop.top, crop.right, crop.bottom],
              },
          ],
          'attachmentIds': block.attachmentIds,
          'layout': block.layout.name,
          'compositeAttachmentId': block.compositeAttachmentId,
          'caption': block.caption,
        },
        DividerBlock() => {'kind': 'divider'},
      };

  static EditorBlock _decodeBlock(Object? json) {
    switch (json) {
      case {
        'kind': 'paragraph',
        'text': final String text,
        'type': final String type,
        'alignment': final String alignment,
        'styles': final List<Object?> styles,
      }:
        final ranges = <InlineStyleRange>[];
        var end = 0;
        for (final style in styles) {
          final range = _decodeStyle(style);
          if (range.start < end || range.end > text.length) {
            throw const FormatException('Invalid inline style position');
          }
          ranges.add(range);
          end = range.end;
        }
        return ParagraphBlock(
          text: text,
          type: _enum(ParagraphType.values, type),
          alignment: _enum(ParagraphAlignment.values, alignment),
          styles: ranges,
        );
      case {
            'kind': 'image',
            'photos': final List<Object?> photos,
            'attachmentIds': final List<Object?> ids,
            'layout': final String layout,
            'compositeAttachmentId': final String? composite,
            'caption': final String? caption,
          }
          when ids.every((id) => id is String):
        return ImageBlock(
          photos: photos.map(_decodePhoto).toList(),
          attachmentIds: ids.cast<String>(),
          layout: layout == 'gridNine'
              ? ImageLayout.grid
              : _enum(ImageLayout.values, layout),
          compositeAttachmentId: composite,
          caption: caption,
        );
      case {'kind': 'divider'}:
        return const DividerBlock();
      default:
        throw const FormatException('Invalid draft block');
    }
  }

  static EditorPhoto _decodePhoto(Object? json) {
    if (json case {'id': final int id} when id >= 0) {
      return switch (json['crop']) {
        null => EditorPhoto(id),
        [final num left, final num top, final num right, final num bottom]
            when left >= 0 &&
                top >= 0 &&
                right <= 1 &&
                bottom <= 1 &&
                left < right &&
                top < bottom =>
          EditorPhoto(
            id,
            crop: Rect.fromLTRB(
              left.toDouble(),
              top.toDouble(),
              right.toDouble(),
              bottom.toDouble(),
            ),
          ),
        _ => throw const FormatException('Invalid draft crop'),
      };
    }
    throw const FormatException('Invalid draft photo reference');
  }

  static Map<String, Object?> _encodeStyle(InlineStyleRange range) {
    final style = range.style;
    return {
      'start': range.start,
      'end': range.end,
      'bold': style.bold,
      'italic': style.italic,
      'underline': style.underline,
      'strikeThrough': style.strikeThrough,
      'highlighted': style.highlighted,
      'color': style.color,
      'size': style.size?.name,
      'font': style.font?.name,
    };
  }

  static InlineStyleRange _decodeStyle(Object? json) {
    if (json case {
      'start': final int start,
      'end': final int end,
      'bold': final bool bold,
      'italic': final bool italic,
      'underline': final bool underline,
      'strikeThrough': final bool strikeThrough,
      'highlighted': final bool highlighted,
      'color': final int? color,
      'size': final String? size,
      'font': final String? font,
    } when start >= 0 && end > start) {
      return InlineStyleRange(
        start,
        end,
        EditorInlineStyle(
          bold: bold,
          italic: italic,
          underline: underline,
          strikeThrough: strikeThrough,
          highlighted: highlighted,
          color: color,
          size: size == null ? null : _enum(EditorFontSize.values, size),
          font: font == null ? null : _enum(EditorFont.values, font),
        ),
      );
    }
    throw const FormatException('Invalid draft inline style');
  }

  static T _enum<T extends Enum>(List<T> values, String name) {
    return values.where((value) => value.name == name).firstOrNull ??
        (throw const FormatException('Invalid draft kind'));
  }
}
