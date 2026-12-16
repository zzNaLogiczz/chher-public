import 'package:flutter/painting.dart';

import 'tokens.dart';

/// Approved message selector geometry and semantic colors.
abstract final class MessageTokens {
  static const segmentHeight = 36.0;
  static const segmentInset = 2.0;
  static const segmentRadius = 18.0;
  static const thumbRadius = 16.0;
  static const compactHeight = 34.0;
  static const compactWidth = 168.0;
  static const compactInset = 3.0;
  static const compactRadius = 17.0;
  static const compactThumbRadius = 14.0;
  static const badgeGap = 6.0;
  static const swipeThreshold = 1 / 3;
  static const swipeVelocity = 500.0;
  static const overscrollLimit = .18;

  static Color standardSelected(AppTokens t, bool onLac) =>
      onLac && !t.isDark ? const Color(0xFF5A0E10) : t.text;

  static Color selected(AppTokens t, bool onLac) =>
      onLac && !t.isDark ? t.lacBot : t.text;
}
