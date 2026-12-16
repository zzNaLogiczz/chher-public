import 'package:flutter/painting.dart';

abstract final class HomeFeatureTokens {
  /// Fixed for every feature. The photo crops into it; the card never takes
  /// the shape of whichever picture arrived.
  static const imageRatio = 4 / 3;
  static const imageAlignment = Alignment(0, -.2);
  static const photoFade = Duration(milliseconds: 360);
  static const border = 6.0;
  static const padding = EdgeInsets.fromLTRB(16, 12, 16, 16);
  static const titleGap = 4.0;
  static const summaryGap = 6.0;
  static const title = TextStyle(
    fontSize: 20,
    letterSpacing: -.2,
    height: 1.4,
    fontWeight: FontWeight.w700,
  );
  static const summary = TextStyle(fontSize: 15, height: 1.6);

  /// 同一套图文边距，栏目一行、标题和摘要各按两行估算。
  static double estimatedHeight(double cardWidth, TextScaler scaler) {
    return border +
        (cardWidth - border * 2) / imageRatio +
        padding.vertical +
        scaler.scale(13) * 1.4 +
        titleGap +
        scaler.scale(title.fontSize!) * title.height! * 2 +
        summaryGap +
        scaler.scale(summary.fontSize!) * summary.height! * 2;
  }
}
