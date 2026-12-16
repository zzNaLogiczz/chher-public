import 'package:flutter/painting.dart';

import '../core/reading_prefs.dart';
import 'typography.dart';

/// 阅读设置里的字体卡片带。
abstract final class ReadingFontTokens {
  static const cardWidth = 70.0;
  static const cardHeight = 78.0;
  static const radius = 14.0;
  static const cardGap = 6.0;
  static const groupGap = 14.0;
  static const ring = 1.5;

  /// 「读帖」样字，再按各字体的字面补偿
  static const sampleSize = 25.0;
  static const label = TextStyle(fontSize: 11, height: 1.2);
  static const group = TextStyle(fontSize: 11);

  /// 右缘渐隐，提示还能往右滑
  static const fade = LinearGradient(
    colors: [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
    stops: [0, .9, 1],
  );
}

/// 阅读字体只换标题和正文；昵称、徽章、按钮等界面文字仍走系统字。
class ReadingFontSpec {
  final String label;

  /// 选择卡片上方的风格分组
  final String group;

  /// null 时跟随系统字体
  final String? family;

  /// 选择卡片上「读帖」的预览字体，只含这两个字形，打开面板时不必载入整套字体
  final String? preview;

  /// 按实测字面大小补偿，让同一档字号在各字体下看起来一样大
  final double scale;

  const ReadingFontSpec({
    required this.label,
    required this.group,
    this.family,
    this.preview,
    this.scale = 1,
  });

  /// 正文字号已在 [ReadingMetrics] 里补偿，这里只换字体族。
  TextStyle apply(TextStyle style) =>
      family == null ? style : style.copyWith(fontFamily: family);

  /// 固定字号的阅读文字（标题）：换字体族并补偿字号。
  TextStyle applySized(TextStyle style) => family == null
      ? style
      : style.copyWith(
          fontFamily: family,
          fontSize: style.fontSize == null ? null : style.fontSize! * scale,
        );
}

extension ReadingFontSpecs on ReadingFont {
  ReadingFontSpec get spec => switch (this) {
    ReadingFont.system => const ReadingFontSpec(label: '系统字体', group: '系统'),
    // 新晰黑按 IPA 授权整包放原文件，预览直接用它本身。
    ReadingFont.neoXiHei => const ReadingFontSpec(
      label: '霞鹜新晰黑',
      group: '黑体',
      family: 'LXGWNeoXiHei',
      preview: 'LXGWNeoXiHei',
    ),
    ReadingFont.notoSerif => const ReadingFontSpec(
      label: '思源宋体',
      group: '宋体 · 仿宋',
      family: 'ChhersSerif',
      preview: 'ChhersPeekSerif',
      scale: .97,
    ),
    ReadingFont.zhuque => const ReadingFontSpec(
      label: '朱雀仿宋',
      group: '宋体 · 仿宋',
      family: 'ChhersFangsong',
      preview: 'ChhersPeekFangsong',
    ),
    // 文楷的保留字体名不能用在裁剪版上，只叫「文楷」。
    ReadingFont.wenkai => const ReadingFontSpec(
      label: '文楷',
      group: '楷体',
      family: AppType.kaiFontFamily,
      preview: 'ChhersPeekKai',
    ),
    ReadingFont.xiaolai => const ReadingFontSpec(
      label: '小赖字体',
      group: '手写',
      family: 'ChhersXiaolai',
      preview: 'ChhersPeekXiaolai',
      scale: 1.03,
    ),
    ReadingFont.yozai => const ReadingFontSpec(
      label: '悠哉字体',
      group: '手写',
      family: 'ChhersYouzai',
      preview: 'ChhersPeekYouzai',
    ),
    ReadingFont.smiley => const ReadingFontSpec(
      label: '得意黑',
      group: '美术字',
      family: 'SmileySans',
      preview: 'ChhersPeekOblique',
      scale: 1.05,
    ),
    ReadingFont.marker => const ReadingFontSpec(
      label: '霞鹜漫黑',
      group: '美术字',
      family: 'ChhersMarker',
      preview: 'ChhersPeekMarker',
    ),
  };
}
