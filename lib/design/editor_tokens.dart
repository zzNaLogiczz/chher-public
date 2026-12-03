import 'package:flutter/animation.dart';
import 'package:flutter/painting.dart';

import 'tokens.dart';
import 'typography.dart';

abstract final class EditorTokens {
  static const insets = EdgeInsets.fromLTRB(
    AppSpace.screen,
    24,
    AppSpace.screen,
    40,
  );
  static const destinationGap = 20.0;
  static const destination = TextStyle(fontSize: 14, height: 1.4);
  static const title = TextStyle(
    fontSize: AppType.sizeTitle2,
    fontWeight: FontWeight.w600,
    height: 1.45,
  );
  static const body = AppType.reading;
}

abstract final class EditorObjectTokens {
  static const radius = 12.0;
  static const memberRadius = 6.0;
  static const dividerRadius = 8.0;
  static const selectionGap = 2.0;
  static const selectionStroke = 2.0;
  static const previewMaxHeight = 440.0;
  static const photoGap = 4.0;
  static const captionHeight = 28.0;
  static const statusHeight = 48.0;
  static const pressScale = .985;
  static const chargeScale = .96;
  static const chargeAfter = Duration(milliseconds: 200);
  static const chargeDuration = Duration(milliseconds: 800);
  static const liftAfter = Duration(seconds: 1);
  static const chargeCurve = Cubic(.3, 0, .2, 1);
  static const holdSlop = 10.0;
  static const tagBounce = Duration(milliseconds: 850);
  static const undoWindow = Duration(seconds: 5);
}

abstract final class EditorDragTokens {
  static const cardSize = Size(132, 96);
  static const cardLift = 96.0;
  static const cardEdge = 6.0;
  static const cardAngle = -0.05235987755982989; // −3°
  static const snap = SpringDescription(mass: 1, stiffness: 520, damping: 28);
  static const overview = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 36,
  );
  static const overviewInset = 8.0;
  static const overviewMinScale = .3;
  static const overviewMaxScale = .6;
  static const room = 40.0;
  static const roomDuration = Duration(milliseconds: 260);
  static const mergeDuration = Duration(milliseconds: 240);
  static const cardMergeDuration = Duration(milliseconds: 220);
  static const insertionDocumentExtra = 24.0;
  static const insertionCardExtra = 64.0;
  static const insertionHeight = 3.0;
  static const mergeScale = 1.04;
  static const mergeStroke = 4.0;
  static const swapStroke = 3.0;
  static const mergeCardScale = .8;
  static const returnSlop = 24.0;
  static const deleteInset = 16.0;
  static const deleteBottom = 18.0;
  static const deleteHeight = 58.0;
  static const deleteFingerDepth = 8.0;
  static const capsuleLowThreshold = 116.0;
  static const capsuleHighThreshold = 170.0;
  static const capsuleSide = 20.0;
  static const capsuleBottom = 92.0;
}

abstract final class FormattingTokens {
  static const swipeSlop = 8.0;
  static const horizontalRatio = 1.1;
  static const touchAim = 5.0;
  static const gripWidth = 22.0;
  static const gripHeight = 10.0;
  static const gripDotReach = 24.0;
  static const gripSlop = 4.0;
  static const gripTap = Duration(milliseconds: 300);
  static const lineStickiness = 10.0;
  static const releaseWindow = Duration(milliseconds: 80);
  static const releaseSlop = 10.0;
  static const edgeZone = 34.0;
  static const edgeRamp = Duration(milliseconds: 1200);

  static const bandRadius = 6.0;
  static const bandInsets = EdgeInsets.symmetric(horizontal: 1.5, vertical: 1);
  static const bandLightAlpha = .17;
  static const bandDarkAlpha = .32;
  static const bandStiffness = 1300.0;
  static const retractStiffness = 420.0;
  static const bandFade = Duration(milliseconds: 140);
  static const markerWidth = 2.0;
  static const markerExtraHeight = 4.0;
  static const gripDotRadius = 4.5;
  static const caretSlide = Duration(milliseconds: 90);
  static const caretBlink = Duration(milliseconds: 1100);
  static const caretPause = Duration(milliseconds: 520);

  static const loupeSize = Size(168, 54);
  static const loupeRadius = 19.0;
  static const loupeScale = 1.5;
  static const loupeSide = 8.0;
  static const loupeRowGap = 10.0;
  static const loupeFingerGap = 40.0;
  static const loupeTop = 6.0;

  static const firstSwipeDemo = Duration(milliseconds: 900);
  static const swipeDemoIn = Duration(milliseconds: 260);
  static const swipeDemoTravel = Duration(milliseconds: 1050);
  static const swipeDemoHold = Duration(milliseconds: 520);
  static const swipeDemoOut = Duration(milliseconds: 360);
  static const swipeDemoDuration = Duration(milliseconds: 2190);
  static const swipeDemoAlpha = .85;
  static const swipeDemoDotRadius = 15.0;
}
