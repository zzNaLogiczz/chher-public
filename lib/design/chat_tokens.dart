import 'package:flutter/material.dart';
import 'tokens.dart';

abstract final class ChatTokens {
  static const bubbleRadius = 22.0;
  static const avatar = 32.0;
  static const headerAvatar = 24.0;
  static const composerRadius = 26.0;
  static const listPadding = EdgeInsets.fromLTRB(20, 0, 20, 24);
  static const bodySize = 15.0;
  static const hold = Duration(milliseconds: 400);
  static const heldScale = .97;
  static const pendingAlpha = .55;
  static List<BoxShadow> composerShadow(AppTokens t) => [
    BoxShadow(
      color: t.isDark
          ? const Color(0xD9000000)
          : t.style == AppearanceStyle.misty
          ? const Color(0x3D000000)
          : const Color(0x4D3C1E19),
      offset: const Offset(0, -10),
      blurRadius: 30,
      spreadRadius: t.isDark ? -12 : -16,
    ),
  ];
  static Color menu(AppTokens t) => t.isDark ? t.fill : t.text;
  static Color menuText(AppTokens t) => t.isDark ? t.text : t.surface;
}
