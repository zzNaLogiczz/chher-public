import 'package:flutter/widgets.dart';

import '../core/reading_prefs.dart';
import 'reading_fonts.dart';

/// Only reading content consumes these tokens; navigation keeps its own scale.
class ReadingMetrics {
  static const double paragraphGap = 14;
  static const double articleBodyInset = 20;
  static const double articleTextTop = 10;
  static const double articleTextBottom = 16;
  static const double articleBlockVerticalSpacing = 16;

  final ReadingPrefs prefs;
  const ReadingMetrics.fromPrefs(this.prefs);

  ReadingFontSpec get font => prefs.font.spec;

  /// 设置里显示的档位字号；实际排版用按字体补偿后的 [bodySize]。
  double get nominalBodySize =>
      const [15.0, 16.0, 17.0, 18.0, 20.0][prefs.fontSize.index];
  double get bodySize => nominalBodySize * font.scale;
  double get bodyHeight => const [1.55, 1.7, 1.85][prefs.lineHeight.index];
  double get threadBodyHeight =>
      const [1.55, 1.8, 1.85][prefs.lineHeight.index];
  double get commentGutter => gutter;
  double get threadAvatarGap => 12;
  double get threadNestedGap => 8;
  double get threadBodyInset => commentGutter + avatar + threadAvatarGap;
  // Reply spacing is shared by whole posts and lazily built slices.
  static const threadFooterInset = 4.0;
  double threadTop(bool nested) => nested ? 12 : 16;
  double get commentSize => (nominalBodySize - 1) * font.scale;
  double get commentHeight => bodyHeight - .1;
  bool get _compact => prefs.layout == ReadingLayout.compact;
  double get gutter => _compact ? 16 : 20;
  double get postVPad => _compact ? 8 : 12;
  double get commentVPad => _compact ? postVPad : 10;
  double get avatar => _compact ? 28 : 32;
  double get avatarNested => _compact ? 22 : 24;
  double get threadAvatarNested => avatarNested;
  double get openingAvatar => 40;
  double get titleSize => _compact ? 22 : 24;
  double get imageGap => _compact ? 8 : 12;
  double get sectionBand => _compact ? 6 : 8;

  TextScaler textScaler(TextScaler system) =>
      system.clamp(maxScaleFactor: 26 / bodySize);

  static ReadingMetrics of(BuildContext context) => ReadingMetrics.fromPrefs(
    ReadingScope.maybeOf(context)?.prefs ?? const ReadingPrefs(),
  );
}

class ReadingScope extends InheritedNotifier<ReadingPrefsController> {
  const ReadingScope({
    super.key,
    required ReadingPrefsController controller,
    required super.child,
  }) : super(notifier: controller);

  static ReadingPrefsController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReadingScope>()?.notifier;
}
