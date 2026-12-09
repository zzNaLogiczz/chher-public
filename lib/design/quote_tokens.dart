import 'package:flutter/widgets.dart';

/// 正文引用定稿；正文尺寸可由 ReadingMetrics 覆盖。
abstract final class QuoteTokens {
  static const radius = 18.0;
  static const padding = EdgeInsets.fromLTRB(14, 10, 14, 12);
  static const collapsedLines = 3;
  static const gap = 5.0;
  static const actionHeight = 44.0;
  static const fadeHeight = 24.0;
  static const body = TextStyle(fontSize: 15, height: 1.6);
  static const author = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
  static const time = TextStyle(fontSize: 12);
  static const avatarSize = 18.0;
  static const avatarGap = 6.0;
  static const signatureGap = 6.0;
  static const arrowSize = 14.0;
  static const capsuleHeight = 32.0;
  static const capsuleRadius = 16.0;
  static const afterQuoteGap = 12.0;
}
