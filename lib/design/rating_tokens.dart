import 'package:flutter/painting.dart';

/// 评分页（方向 A：刻度）的尺寸与动效，见 design-prototypes/rating-2026-12-11。
abstract final class RatingTokens {
  // 大号读数
  static const readingSize = 60.0, readingHeight = 1.05;
  static const readingTracking = -1.5, readingMaxScale = 1.2;

  // 刻度
  static const cellHeight = 48.0, cellGap = 3.0, signGap = 7.0;
  static const outerRadius = 14.0, innerRadius = 3.0, groupRadius = 4.0;
  static const cellSize = 15.0, denseCellSize = 12.5, denseTracking = -.4;
  static const blockedOpacity = .35;
  static const cellFade = Duration(milliseconds: 120);

  // 读数两侧的 ±1 微调
  static const stepTouch = 44.0, stepDot = 34.0;
  static const stepBar = 13.0, stepStroke = 2.0, stepBarRadius = 1.0;

  // 理由卡与卡内建议
  static const reasonRadius = 16.0;
  static const reasonPadding = EdgeInsets.fromLTRB(14, 12, 14, 10);
  static const chipHeight = 30.0, chipRadius = 15.0, chipSize = 14.0;
  static const chipPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 4);
  static const chipBorder = 1.0, chipSelectedBorder = 1.5;
  static const chipFade = Duration(milliseconds: 150);
  static const suggestionFade = 28.0;
  static const fadeMask = [
    Color(0xFF000000),
    Color(0xFF000000),
    Color(0x00000000),
  ];

  // 通知开关行、对象行
  static const switchRowHeight = 52.0, avatar = 24.0;
}
