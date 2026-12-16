import 'package:flutter/widgets.dart';

import 'loading_tokens.dart';

abstract final class ToastColors {
  static const ink = Color(0xFF1E1E20);
}

/// Feedback dimensions from the opening-post and reply reference designs.
abstract final class FeedbackMetrics {
  static const listPressSlop = 8.0;
  static const floorRadius = 14.0;
  static const disclosureHeight = 32.0;
  static const disclosureSlop = (touchTarget - disclosureHeight) / 2;
  static const capsuleHeight = 28.0;
  static const stripHeight = 36.0;
  static const ratingTop = 8.0;
  static const touchTarget = 44.0;
  static const capsuleHitSlop = (touchTarget - capsuleHeight) / 2;
  static const gap = 8.0;
  static const smallGap = 6.0;
  static const tinyGap = 4.0;
  static const cardGap = 12.0;
  static const floorCardGap = 10.0;
  static const inset = 14.0;
  static const compactInset = 12.0;
  static const rowGap = 10.0;
  static const rowPadding = (stripHeight - rowAvatar) / 2;
  static const compactRowPadding = 6.0;
  static const compactRowHeight = smallAvatar + 2 * compactRowPadding;
  static const openingTop = 12.0;
  static const floorTop = 10.0;
  static const bottom = 0.0;
  static const summarySize = 13.0;
  static const floorSummarySize = 13.0;
  static const labelSize = 12.0;
  static const summaryLabelSize = 13.0;
  static const floorSummaryLabelSize = 12.0;
  static const headerHeight = 32.0;
  static const floorHeaderVPad = 8.0;
  static const headerGap = 12.0;
  static const rowSize = 13.0;
  static const reasonSize = 13.0;
  static const reasonHeight = 1.6;
  static const reasonTop = 4.0;
  static const reasonLoadingGutter = LoadingTokens.input + smallGap;
  static const ratingRowRadius = 0.0;
  static const compactRatingRowRadius = floorRadius - compactInset;
  static const commentSize = 15.0;
  static const capsuleSize = 12.0;
  static const lineHeight = 1.6;
  static const metaHeight = 1.1;
  static const summaryAvatar = 20.0;
  static const floorSummaryAvatar = 18.0;
  static const floorAvatar = 20.0;
  static const rowAvatar = 20.0;
  static const smallAvatar = 18.0;
  static const compactAvatarBorder = 1.5;
  static const compactOverlap = 6.0;
  static const avatarIconRatio = .6;
  static const userWidth = 52.0;
  static const compactUserWidth = 76.0;
  static const scoreWidth = 32.0;
  static const compactScoreWidth = 44.0;
  static const userFraction = .3;
  static const stripUserFraction = .4;
  static const stripMinReasonWidth = 28.0;
  static const arrowSize = 14.0;
  static const halfTurn = .5;
  static const halfTurnQuarters = 2;
  static const openingFold = 3;
  static const compactFold = 2;
  static const headerAvatars = 3;
  static const floorHeaderAvatars = 4;
  static const tabular = [FontFeature.tabularFigures()];
}
