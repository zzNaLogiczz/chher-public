import 'package:chh_app/design/surfaces.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (t, colors) in const [
    (
      AppTokens.mistyLight,
      [0xfff4f6f9, 0xffffffff, 0xffffffff, 0xffffffff, 0xfff4f5f8],
    ),
    (
      AppTokens.cinnabarLight,
      [0xfff3eee8, 0xfffffdfa, 0xfffffdfa, 0xfffffdfa, 0xfff8f4f0],
    ),
    (
      AppTokens.mistyDark,
      [0xff08090b, 0xff17181b, 0xff222428, 0xff303238, 0xff101113],
    ),
    (
      AppTokens.cinnabarDark,
      [0xff0c0908, 0xff1b1615, 0xff272120, 0xff352d2b, 0xff130f0e],
    ),
  ]) {
    test('surface recipes ${t.style.name} dark=${t.isDark}', () {
      expect([
        t.canvas,
        AppFaces.sheet(t).color,
        AppFaces.floating(t).color,
        AppFaces.thumb(t).color,
        AppFaces.well(t, solid: true).color,
      ], colors.map(Color.new));
      for (final bubble in [false, true]) {
        final satin = AppFaces.satin(t, bubble: bubble);
        final base = t == AppTokens.cinnabarDark
            ? const Color(0xff8f2622)
            : t.accent;
        expect(satin.gradient!.colors, [
          Color.alphaBlend(
            Colors.white.withValues(alpha: bubble ? .04 : .06),
            base,
          ),
          Color.alphaBlend(
            Colors.black.withValues(alpha: bubble ? .03 : .035),
            base,
          ),
        ]);
        final shadows = satin.boxShadow ?? [];
        expect(
          shadows.map((s) => s.blurRadius),
          bubble
              ? (t.isDark ? [] : [1.5])
              : t.isDark
              ? [18]
              : [2, 14],
        );
        for (final shadow in shadows.where((s) => s.blurRadius > 2)) {
          expect(shadow.spreadRadius, lessThanOrEqualTo(-8));
          expect(shadow.color.a, lessThanOrEqualTo(t.isDark ? .7 : .30));
        }
      }
    });
  }
}
