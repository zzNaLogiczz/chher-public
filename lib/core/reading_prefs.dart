/// 阅读偏好独立于账号，存储不可用时仍可切换。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'app_log.dart';
import 'app_paths.dart';

enum ReadingFontSize { xs, s, m, l, xl }

enum ReadingLineHeight { compact, standard, loose }

enum ReadingLayout { comfy, compact }

enum CommentViewMode { threaded, floors, author }

/// 阅读字体，顺序即选择卡片的顺序。
enum ReadingFont {
  system,
  neoXiHei,
  notoSerif,
  zhuque,
  wenkai,
  xiaolai,
  yozai,
  smiley,
  marker,
}

@immutable
class ReadingPrefs {
  final ReadingFontSize fontSize;
  final ReadingLineHeight lineHeight;
  final ReadingLayout layout;
  final bool imagesExpanded;
  final bool imagesStackHintSeen;
  final CommentViewMode commentMode;
  final ReadingFont font;

  const ReadingPrefs({
    this.fontSize = ReadingFontSize.m,
    this.lineHeight = ReadingLineHeight.standard,
    this.layout = ReadingLayout.comfy,
    this.imagesExpanded = false,
    this.imagesStackHintSeen = false,
    this.commentMode = CommentViewMode.threaded,
    this.font = ReadingFont.system,
  });

  ReadingPrefs copyWith({
    ReadingFontSize? fontSize,
    ReadingLineHeight? lineHeight,
    ReadingLayout? layout,
    bool? imagesExpanded,
    bool? imagesStackHintSeen,
    CommentViewMode? commentMode,
    ReadingFont? font,
  }) => ReadingPrefs(
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    layout: layout ?? this.layout,
    imagesExpanded: imagesExpanded ?? this.imagesExpanded,
    imagesStackHintSeen: imagesStackHintSeen ?? this.imagesStackHintSeen,
    commentMode: commentMode ?? this.commentMode,
    font: font ?? this.font,
  );

  bool get isDefault =>
      copyWith(imagesStackHintSeen: false) == const ReadingPrefs();

  @override
  bool operator ==(Object other) =>
      other is ReadingPrefs &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.layout == layout &&
      other.imagesExpanded == imagesExpanded &&
      other.imagesStackHintSeen == imagesStackHintSeen &&
      other.commentMode == commentMode &&
      other.font == font;

  @override
  int get hashCode => Object.hash(
    fontSize,
    lineHeight,
    layout,
    imagesExpanded,
    imagesStackHintSeen,
    commentMode,
    font,
  );
}

class ReadingPrefsController extends ChangeNotifier {
  final Future<Directory?> Function() _directory;
  ReadingPrefs _prefs = const ReadingPrefs();
  Future<void>? _loading;
  Future<void> _writes = Future<void>.value();
  int _revision = 0;
  bool _disposed = false;
  bool _ready = false;

  /// 注入偏好目录后不访问平台通道。
  ReadingPrefsController({Future<Directory?> Function()? directory})
    : _directory = directory ?? (() => AppPaths.instance.subdir('prefs'));

  ReadingPrefs get prefs => _prefs;
  bool get ready => _ready;

  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    final revision = _revision;
    var stored = const ReadingPrefs();
    try {
      final directory = await _directory();
      if (directory != null) {
        final decoded = jsonDecode(
          await File('${directory.path}/reading-v1.json').readAsString(),
        );
        if (decoded is Map && decoded['version'] == 1) {
          stored = ReadingPrefs(
            fontSize: ReadingFontSize.values.byName(
              decoded['fontSize'] as String,
            ),
            lineHeight: ReadingLineHeight.values.byName(
              decoded['lineHeight'] as String,
            ),
            layout: ReadingLayout.values.byName(decoded['layout'] as String),
            imagesExpanded: decoded['imagesExpanded'] as bool? ?? false,
            imagesStackHintSeen:
                decoded['imagesStackHintSeen'] as bool? ?? false,
            commentMode: CommentViewMode.values.byName(
              decoded['commentMode'] as String? ?? 'threaded',
            ),
            // 字体是后加的，旧文件或不认识的名字回到系统字体。
            font:
                ReadingFont.values.asNameMap()[decoded['font']] ??
                ReadingFont.system,
          );
        }
      }
    } catch (_) {
      // 缺失或损坏的偏好不阻断启动。
    }
    // 启动读取超时后,用户的新选择优先于迟到的磁盘数据。
    if (_disposed || revision != _revision) return;
    final changed = !_ready || stored != _prefs;
    _ready = true;
    _prefs = stored;
    if (changed) notifyListeners();
  }

  Future<void> set(ReadingPrefs prefs) {
    _revision++;
    final changed = !_ready || _prefs != prefs;
    _ready = true;
    if (changed) {
      _prefs = prefs;
      notifyListeners();
    }
    // 串行原子写,快速切换时最后一次选择必须最后落盘。
    return _writes = _writes.then((_) => _persist(prefs));
  }

  // Claim before starting motion so adjacent galleries cannot both hint.
  bool claimImageStackHint() {
    if (!_ready || _disposed || _prefs.imagesStackHintSeen) return false;
    unawaited(set(_prefs.copyWith(imagesStackHintSeen: true)));
    return true;
  }

  Future<void> reset() =>
      set(ReadingPrefs(imagesStackHintSeen: _prefs.imagesStackHintSeen));

  Future<void> _persist(ReadingPrefs prefs) async {
    try {
      final directory = await _directory();
      if (directory == null) {
        AppLog.w('READING', '阅读偏好目录不可用');
        return;
      }
      await directory.create(recursive: true);
      final file = File('${directory.path}/reading-v1.json');
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'fontSize': prefs.fontSize.name,
          'lineHeight': prefs.lineHeight.name,
          'layout': prefs.layout.name,
          'imagesExpanded': prefs.imagesExpanded,
          'imagesStackHintSeen': prefs.imagesStackHintSeen,
          'commentMode': prefs.commentMode.name,
          'font': prefs.font.name,
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    } catch (_) {
      AppLog.w('READING', '阅读偏好保存失败');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
