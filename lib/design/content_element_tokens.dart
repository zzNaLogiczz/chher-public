import 'package:flutter/widgets.dart';

import 'tokens.dart';

/// Static body elements from the approved reading design.
abstract final class ContentElementTokens {
  static const panelRadius = 18.0;
  static const supplementTop = 24.0;
  static const supplementGap = 18.0;
  static const supplementHeadingGap = 6.0;
  static const supplementDateGap = 10.0;
  static const supplementIconSize = 14.0;
  static const supplementHeading = TextStyle(
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w600,
    fontVariations: [FontVariation('wght', 650)],
  );
  static const supplementDate = TextStyle(
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w500,
  );
  static const supplementBody = TextStyle(fontSize: 15.5, height: 1.7);
  static const replySupplementBody = TextStyle(fontSize: 14.5, height: 1.65);
  static const lockInset = EdgeInsets.fromLTRB(16, 18, 16, 16);
  static const headingSize = 13.0;
  static const metadataSize = 12.5;
  static const bodySize = 16.0;
  static const lockSize = 40.0;
  static const lockTitleSize = 15.0;
  static const buttonSize = 14.0;
  static const buttonHeight = 44.0;
  static const buttonRadius = 22.0;
  static const suppressedAvatarAlpha = .5;
  static Color panel(AppTokens t) => t.fill;

  static const largeHeadingTop = 20.0;
  static const largeHeadingBottom = 10.0;
  static const largeHeadingHeight = 1.45;
  static const smallHeadingTop = 16.0;
  static const smallHeadingBottom = 8.0;
  static const smallHeadingHeight = 1.5;
  static const listMarkerWidth = 24.0;
  static const listItemGap = 4.0;
  static const dividerTop = 6.0;
  static const dividerBottom = 16.0;
  static const dividerStyle = TextStyle(fontSize: 13, letterSpacing: 8);

  static const readingHighlightLight = Color(0xFFFFE770);
  static const readingHighlightDark = Color.fromRGBO(255, 214, 10, .26);
  static const readingColorsDark = <int, Color>{
    0xFFCE2C31: Radix.red11Dark,
    0xFFCC4E00: Color(0xFFFFA057),
    0xFF218358: Color(0xFF3DD68C),
    0xFF0D74CE: Color(0xFF70B8FF),
    0xFF8145B5: Color(0xFFD19DFF),
    0xFF60646C: Radix.slate11Dark,
  };
}
