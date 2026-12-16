import 'motion.dart';
import 'list_end_tokens.dart';
import 'package:flutter/painting.dart';
import 'tokens.dart';
import 'typography.dart';

/// Page-level geometry from the approved thread V1/V3 prototype.
abstract final class ThreadPageTokens {
  static const titleSize = 24.0;
  static const titleHeight = 1.38;
  static const titleTracking = -.4;
  static const headingTop = 22.0;
  static const headingBottom = 20.0;
  static const eyebrowGap = 9.0;
  static const statsGap = 10.0;
  static const skeletonRadius = 7.0;
  static const skeletonLine = 14.0;
  static const skeletonTitleWidths = [.92, .63];
  static const skeletonAuthorWidths = [.44, .32];
  static const skeletonBodyWidths = [1.0, .91, .76];
  static const commentsBottom = 18.0;
  static const cardRadius = 22.0;
  static const cardInset = 4.0;
  static const readingBarSize = 52.0;
  static const chromeSize = 40.0;
  static const inlineTitleInset = 64.0;
  static final inlineTitle = AppType.subhead.copyWith(
    fontWeight: FontWeight.w600,
  );
  static const readingBarFadeHeight = ListEndTokens.markerGap;
  static const readingBarBottomPadding = 6.0;
  static const discussionBarBottomPadding = 8.0;
  static const readingBarTravel = 100.0;
  static const progressHeight = 2.0;
  static const commentHeadingGap = 8.0;
  // Keep the 44dp hit box while measuring spacing from the 34dp rail.
  static const _railPadding =
      (CommentModeTokens.hitHeight - CommentModeTokens.compactTrackHeight) / 2;
  static const commentHeadingBottom = 12.0 - _railPadding;
  static const loadBeforePages = 15;
  static const loadBeforeGap = 16.0;
  static const openingCommentsGap = 28.0 - _railPadding;
  static const expansionHeight = 36.0;
  static const expansionPadding =
      (AppSizes.singleLineHeight - expansionHeight) / 2;
  static const expansionLabel = TextStyle(
    fontSize: ThreadMetrics.metaSize,
    fontWeight: FontWeight.w400,
  );
  static const focusDuration = AppMotion.noticeHighlightDuration;
}
