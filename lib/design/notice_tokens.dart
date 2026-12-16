import 'package:flutter/material.dart';

import 'typography.dart';

abstract final class NoticeTokens {
  static const timeWidthFraction = 0.46;
  static const avatar = 32.0;
  static const conversationAvatar = 48.0;
  static const avatarGap = 12.0;
  static const dot = 7.0;
  static const rowRadius = 18.0;
  static const titleGap = 4.0;
  static const rowPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);
  static final sentence = AppType.footnote.copyWith(
    height: 1.2,
    letterSpacing: 0,
  );
  static final preview = AppType.callout.copyWith(letterSpacing: 0);
  static const name = TextStyle(fontSize: 15, height: 1.2, letterSpacing: 0);
  static final time = sentence.copyWith(
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}
