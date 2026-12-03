import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The active formatting line has priority over Android back at its edges.
class FormattingEdgeGestures {
  static const channel = MethodChannel('chh/formatting_edge_gestures');
  static const _edgeWidth = 24.0;
  static const _lineRadius = 100.0;

  // The Android channel controls a single FlutterView, including across
  // formatting surfaces that are disposed and reopened when changing posture.
  static FormattingEdgeGestures? _owner;
  static (Rect, Rect)? _sent;
  static (Rect, Rect)? _requested;
  static Future<void>? _sending;

  /// [viewport] uses the full available width and the visible body height.
  /// Both arguments are in global logical pixels.
  Future<void> update(Rect viewport, double? activeLineCenter) {
    if (activeLineCenter == null ||
        !activeLineCenter.isFinite ||
        !viewport.isFinite ||
        viewport.isEmpty ||
        activeLineCenter < viewport.top ||
        activeLineCenter >= viewport.bottom) {
      return clear();
    }
    final top = math.max(viewport.top, activeLineCenter - _lineRadius);
    final bottom = math.min(viewport.bottom, activeLineCenter + _lineRadius);
    final width = math.min(_edgeWidth, viewport.width / 2);
    return _set((
      Rect.fromLTRB(viewport.left, top, viewport.left + width, bottom),
      Rect.fromLTRB(viewport.right - width, top, viewport.right, bottom),
    ));
  }

  Future<void> clear() => _set(null);

  Future<void> _set((Rect, Rect)? rectangles) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (rectangles != null) {
      _owner = this;
    } else {
      if (_owner != this) return;
      _owner = null;
    }
    _requested = rectangles;
    if (_sending == null && _sent == rectangles) return;
    await (_sending ??= _sendLatest());
  }

  static Future<void> _sendLatest() async {
    while (_sent != _requested) {
      final rectangles = _sent = _requested;
      try {
        await channel.invokeMethod<void>('setExclusionRects', [
          if (rectangles case (final left, final right))
            for (final rect in [left, right])
              [rect.left, rect.top, rect.right, rect.bottom],
        ]);
      } on MissingPluginException {
        // Older clients can still format without requesting exclusion.
      } on PlatformException {
        // Formatting remains available even if the OS rejects the request.
      }
    }
    _sending = null;
  }
}
