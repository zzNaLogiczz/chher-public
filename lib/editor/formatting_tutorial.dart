import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/app_paths.dart';

/// Account-independent editor preferences, stored alongside reading preferences.
class FormattingTutorial extends ChangeNotifier {
  FormattingTutorial({Future<Directory?> Function()? directory})
    : _directory = directory ?? (() => AppPaths.instance.subdir('prefs'));

  static final shared = FormattingTutorial();

  final Future<Directory?> Function() _directory;
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _disposed = false;
  bool _ready = false;
  bool _selectionLearned = false;
  bool _pressLearned = false;
  bool _dragLearned = false;
  bool _automaticDemoSeen = false;

  bool get ready => _ready;
  bool get selectionLearned => _selectionLearned;
  bool get pressLearned => _pressLearned;
  bool get dragLearned => _dragLearned;

  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    try {
      final directory = await _directory();
      if (directory != null) {
        final json = jsonDecode(await _file(directory).readAsString());
        if (json is Map && json['version'] == 1) {
          _selectionLearned |= json['selectionLearned'] == true;
          _pressLearned |= json['pressLearned'] == true;
          _dragLearned |= json['dragLearned'] == true;
          _automaticDemoSeen |= json['automaticDemoSeen'] == true;
        }
      }
    } on IOException {
      // Missing private storage must not block formatting.
    } on FormatException {
      // Ignore damaged preferences.
    }
    _ready = true;
    if (!_disposed) notifyListeners();
  }

  bool claimAutomaticDemo() {
    if (!_ready || _selectionLearned || _automaticDemoSeen) return false;
    _automaticDemoSeen = true;
    _save();
    return true;
  }

  void markSelectionLearned() {
    if (_selectionLearned) return;
    _selectionLearned = true;
    _save();
    notifyListeners();
  }

  void markPressLearned() {
    if (_pressLearned) return;
    _pressLearned = true;
    _save();
    notifyListeners();
  }

  void markDragLearned() {
    if (_dragLearned) return;
    _dragLearned = true;
    _save();
    notifyListeners();
  }

  Future<void> flush() => _writes;

  File _file(Directory directory) =>
      File('${directory.path}/rich-editor-v1.json');

  void _save() {
    _writes = _writes.then((_) async {
      await load();
      try {
        final directory = await _directory();
        if (directory == null) return;
        await directory.create(recursive: true);
        final target = _file(directory);
        final temporary = File('${target.path}.tmp');
        await temporary.writeAsString(
          jsonEncode({
            'version': 1,
            'selectionLearned': _selectionLearned,
            'pressLearned': _pressLearned,
            'dragLearned': _dragLearned,
            'automaticDemoSeen': _automaticDemoSeen,
          }),
          flush: true,
        );
        await temporary.rename(target.path);
      } on IOException {
        // Keep the current in-memory preferences when persistence fails.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
