import 'package:flutter/material.dart';

import 'tokens.dart';

abstract final class LinkCardTokens {
  static const radius = 14.0;
  static const compactRadius = 13.0;
  static const inset = 15.0;
  static const compactInset = 13.0;
  static const skeletonRadius = 6.0;
  static const titleLines = 2;
  static const categoryBottomGap = 3.0;
  static const metadataTopGap = 3.0;
  static const compactMetadataTopGap = 2.0;
  static const metadataSeparatorGap = 5.0;
  static const category = TextStyle(
    fontSize: 12.5,
    height: 1.4,
    fontWeight: FontWeight.w600,
  );
  static const compactCategory = TextStyle(
    fontSize: 12,
    height: 1.4,
    fontWeight: FontWeight.w600,
  );
  static const title = TextStyle(
    fontSize: 16,
    height: 1.42,
    fontWeight: FontWeight.w600,
  );
  static const compactTitle = TextStyle(
    fontSize: 15,
    height: 1.5,
    fontWeight: FontWeight.w600,
  );
  static const metadata = TextStyle(fontSize: 12.5, height: 1.4);
  static const compactMetadata = TextStyle(fontSize: 12, height: 1.4);
  static const rowPadding = EdgeInsets.fromLTRB(0, 11, 0, 12);
  static const compactPadding = EdgeInsets.fromLTRB(0, 10, 0, 11);
  static const skeletonForumWidth = .30;
  static const skeletonTitleWidth = .74;
  static const skeletonMetadataWidth = .36;
  static const skeletonForumHeight = 9.0;
  static const skeletonTitleBarHeight = 11.0;
  static const skeletonMetadataHeight = 9.0;
  static Color frame(AppTokens t) =>
      t.text.withValues(alpha: t.isDark ? .15 : .10);
  static Color separator(AppTokens t) =>
      t.text.withValues(alpha: t.isDark ? .11 : .08);
  static Color pressed(AppTokens t) =>
      t.text.withValues(alpha: t.isDark ? .06 : .04);
  static Color skeleton(AppTokens t) => t.text3.withValues(alpha: .16);
  static Color externalUnderline(AppTokens t) =>
      t.accent.withValues(alpha: .35);
}
