/// 馆藏自己的尺寸(设计稿 museum-2026-12-28)。
library;

import 'package:flutter/material.dart';

import 'tokens.dart';

abstract final class MuseumTokens {
  static final thumbRadius = BorderRadius.circular(10);

  /// 「有楼被屏蔽」的琥珀色。
  static Color amber(AppTokens t) =>
      t.isDark ? const Color(0xffffca16) : const Color(0xffa35f00);

  /// 整帖没了、移出这类。
  static Color danger(AppTokens t) =>
      t.isDark ? Radix.red11Dark : Radix.red11Light;

  static final searchCoverRadius = BorderRadius.circular(9);

  /// 图集:格子的圆角,卡片外角那几张大一些。
  static const tileRadius = Radius.circular(4);
  static const tileCornerRadius = Radius.circular(16);

  static final rowCoverRadius = BorderRadius.circular(12);
  static final stackSmallRadius = BorderRadius.circular(6);
  static const badgeRadius = BorderRadius.all(Radius.circular(9));
  static const badgeFill = Color(0x8c000000);
  static const badgeText = TextStyle(
    fontSize: 10.5,
    fontWeight: FontWeight.w600,
    color: Color(0xffffffff),
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const badgeInk = Color(0xffffffff);
  static const listTitle = TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.35,
  );

  static const cardRadius = BorderRadius.all(Radius.circular(16));

  /// 选中的格式卡:外圈 2 底色 + 1.5 强调色。
  static List<BoxShadow> cardRing(AppTokens t) => [
    BoxShadow(color: t.accent, spreadRadius: 3.5),
    BoxShadow(color: t.sheet, spreadRadius: 2),
  ];

  /// 长图:版块、标题、底部出处。
  static const printForum = TextStyle(fontSize: 12, height: 1.5);
  static const printTitle = TextStyle(
    fontSize: 15,
    height: 1.45,
    fontWeight: FontWeight.w600,
  );
  static const printBrand = TextStyle(
    fontSize: 12.5,
    height: 1.75,
    fontWeight: FontWeight.w600,
  );
  static const printSource = TextStyle(
    fontSize: 11.5,
    height: 1.75,
    fontFamily: 'monospace',
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 搜索命中底色的圆角。
  static const hitRadius = Radius.circular(4);

  /// 特展里的小图:饱和度压到 .35,深色再暗一档。
  static ColorFilter faded(AppTokens t) {
    const s = .35,
        r = .2126 * (1 - s),
        g = .7152 * (1 - s),
        b = .0722 * (1 - s);
    final k = t.isDark ? .85 : 1.0;
    return ColorFilter.matrix([
      (r + s) * k, g * k, b * k, 0, 0, //
      r * k, (g + s) * k, b * k, 0, 0,
      r * k, g * k, (b + s) * k, 0, 0,
      0, 0, 0, 1, 0,
    ]);
  }

  /// 深色下把小图压暗一点。
  static const darkDim = Color(0xffebebeb);

  /// 「我的」卡上叠着的封面:一圈卡片色描边加轻阴影。
  static List<BoxShadow> stackShadow(AppTokens t) => [
    BoxShadow(
      color: t.hue.withValues(alpha: t.isDark ? .7 : .35),
      offset: const Offset(0, 2),
      blurRadius: 6,
      spreadRadius: -2,
    ),
    BoxShadow(color: t.sheet, spreadRadius: 2),
  ];
}
