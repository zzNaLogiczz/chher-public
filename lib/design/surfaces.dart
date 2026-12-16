import 'package:flutter/material.dart';

import 'tokens.dart';

/// 统一的纸面、凹槽和浮件。描边不参与布局。
abstract final class AppFaces {
  static BoxShadow _shadow(
    Color hue,
    double alpha,
    double dy,
    double blur, [
    double spread = 0,
  ]) => BoxShadow(
    color: hue.withValues(alpha: alpha),
    offset: Offset(0, dy),
    blurRadius: blur,
    spreadRadius: spread,
  );

  static BoxDecoration sheet(AppTokens t, {double radius = 22}) => _Finish(
    radius,
    color: t.sheet,
    rim: t.isDark ? Colors.white.withValues(alpha: .045) : null,
    light: t.isDark ? t.highlight : null,
    shadows: t.isDark
        ? [_shadow(t.hue, .85, 18, 36, -18)]
        : [
            _shadow(t.hue, .08, 0, 0, .5),
            _shadow(t.hue, .035, 1, 1),
            _shadow(t.hue, .06, 3, 8, -3),
            _shadow(t.hue, .18, 16, 32, -20),
          ],
  );

  /// A lazy group paints its end caps once, regardless of the row count.
  static BoxDecoration sheetSlice(
    AppTokens t, {
    required bool first,
    required bool last,
  }) {
    if (first && last) return sheet(t);
    return _Slice(t, first, last);
  }

  /// A sliver may be thousands of dp tall. Keep the blur mask confined
  /// to the two ends, even when its total extent is only an estimate.
  static BoxDecoration longSheet(AppTokens t) => _LongSheet(t);

  static BoxDecoration floating(
    AppTokens t, {
    double radius = 99,
    bool docked = false,
  }) => _Finish(
    radius,
    color: t.floating,
    docked: docked,
    rim: t.isDark ? Colors.white.withValues(alpha: .06) : null,
    light: t.isDark ? Colors.white.withValues(alpha: .09) : null,
    shadows: t.isDark
        ? [_shadow(t.hue, .9, 22, 44, -14)]
        : [
            _shadow(t.hue, .09, 0, 0, .5),
            _shadow(t.hue, .07, 2, 4, -1),
            _shadow(t.hue, .38, 22, 44, -18),
          ],
  );

  /// A well set straight on the page instead of inside a sheet. Light pages
  /// recess below the canvas; the dark canvas is already the darkest step.
  static Color canvasWell(AppTokens t) =>
      t.isDark ? t.wellSolid : Color.alphaBlend(t.pressed, t.bg);

  static BoxDecoration well(
    AppTokens t, {
    double radius = 14,
    bool solid = false,
    Color? color,
  }) => _Finish(
    radius,
    color: color ?? (solid ? t.wellSolid : t.pressed),
    rim: t.isDark
        ? Colors.white.withValues(alpha: .04)
        : t.hue.withValues(alpha: .06),
    inset: t.hue.withValues(alpha: t.isDark ? .55 : .08),
    blur: t.isDark ? 3 : 2,
  );

  static BoxDecoration thumb(AppTokens t, {double radius = 99}) => _Finish(
    radius,
    color: t.thumb,
    light: t.isDark ? Colors.white.withValues(alpha: .10) : null,
    shadows: t.isDark
        ? [_shadow(t.hue, .5, 1, 3)]
        : [
            _shadow(t.hue, .10, 0, 0, .5),
            _shadow(t.hue, .10, 1, 2),
            _shadow(t.hue, .16, 3, 8, -3),
          ],
  );

  static BoxDecoration ring(AppTokens t, {double radius = 16}) => BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    boxShadow: [
      _shadow(t.isDark ? Colors.white : t.hue, t.isDark ? .08 : .12, 0, 0, .5),
    ],
  );

  static BoxDecoration bottom(AppTokens t) => _Finish(
    0,
    color: t.sheet,
    light: t.isDark ? t.highlight : null,
    shadows: t.isDark
        ? null
        : [_shadow(t.hue, .04, -1, 0), _shadow(t.hue, .40, -14, 30, -22)],
  );

  static BoxDecoration satin(
    AppTokens t, {
    bool bubble = false,
    double radius = 99,
  }) {
    final dark = t.isDark;
    return _Finish(
      radius,
      color: t.primaryBase,
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.alphaBlend(
            Colors.white.withValues(alpha: bubble ? .04 : .06),
            t.primaryBase,
          ),
          Color.alphaBlend(
            Colors.black.withValues(alpha: bubble ? .03 : .035),
            t.primaryBase,
          ),
        ],
      ),
      light: Colors.white.withValues(
        alpha: bubble ? (dark ? .12 : .16) : (dark ? .16 : .22),
      ),
      lightWidth: .5,
      rim: bubble
          ? null
          : dark
          ? Colors.white.withValues(alpha: .04)
          : Colors.black.withValues(alpha: .08),
      shadows: bubble
          ? (dark ? null : [_shadow(t.hue, .12, 1, 1.5)])
          : dark
          ? [_shadow(t.hue, .7, 8, 18, -10)]
          : [
              _shadow(t.hue, .14, 1, 2),
              _shadow(
                t.style == AppearanceStyle.misty
                    ? const Color(0xff0d64be)
                    : const Color(0xff96181c),
                t.style == AppearanceStyle.misty ? .30 : .26,
                6,
                14,
                -8,
              ),
            ],
    );
  }
}

class _Finish extends BoxDecoration {
  _Finish(
    double radius, {
    required super.color,
    super.gradient,
    List<BoxShadow>? shadows,
    this.rim,
    this.light,
    this.lightWidth = 1,
    this.inset,
    this.blur = 0,
    bool docked = false,
  }) : super(
         borderRadius: docked
             ? BorderRadius.vertical(top: Radius.circular(radius))
             : BorderRadius.circular(radius),
         boxShadow: shadows,
       );

  final Color? rim, light, inset;
  final double lightWidth, blur;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _FinishPainter(this, super.createBoxPainter(onChanged));

  @override
  bool operator ==(Object other) =>
      other is _Finish &&
      super == other &&
      other.light == light &&
      other.rim == rim &&
      other.inset == inset &&
      other.lightWidth == lightWidth &&
      other.blur == blur;
  @override
  int get hashCode =>
      Object.hash(super.hashCode, light, rim, inset, lightWidth, blur);
}

class _FinishPainter extends BoxPainter {
  _FinishPainter(this.finish, this.base);
  final _Finish finish;
  final BoxPainter base;
  @override
  void dispose() {
    base.dispose();
    super.dispose();
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    base.paint(canvas, offset, configuration);
    final rect = offset & configuration.size!;
    if (rect.isEmpty) return;
    final shape = finish.borderRadius!
        .resolve(configuration.textDirection)
        .toRRect(rect)
        .scaleRadii();
    if (finish.inset case final color?) {
      canvas.save();
      canvas.clipRRect(shape);
      final width = finish.blur * 2;
      canvas.drawRRect(
        shape.inflate(width / 2).shift(const Offset(0, 1)),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, finish.blur / 2),
      );
      canvas.restore();
    }
    if (finish.rim case final color?) {
      canvas.drawDRRect(shape, shape.deflate(.5), Paint()..color = color);
    }
    if (finish.light case final color?) {
      canvas.save();
      canvas.clipRRect(shape);
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRRect(shape)
          ..addRRect(shape.shift(Offset(0, finish.lightWidth))),
        Paint()..color = color,
      );
      canvas.restore();
    }
  }
}

class _Slice extends BoxDecoration {
  _Slice(this.tokens, this.first, this.last)
    : super(
        color: tokens.sheet,
        borderRadius: BorderRadius.vertical(
          top: first ? const Radius.circular(22) : Radius.zero,
          bottom: last ? const Radius.circular(22) : Radius.zero,
        ),
      );
  final AppTokens tokens;
  final bool first, last;
  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _SlicePainter(this);
  @override
  bool operator ==(Object other) =>
      other is _Slice && super == other && tokens == other.tokens;
  @override
  int get hashCode => Object.hash(super.hashCode, tokens);
}

class _SlicePainter extends BoxPainter {
  _SlicePainter(this.slice)
    : cap = slice.first || slice.last
          ? AppFaces.sheet(slice.tokens).createBoxPainter()
          : null;
  final _Slice slice;
  final BoxPainter? cap;
  @override
  void dispose() {
    cap?.dispose();
    super.dispose();
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size!;
    final rect = offset & size;
    if (cap != null) {
      // Extend unseen corners past this slice. Clip only at the shared seam.
      const extra = 96.0;
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(
          rect.left - extra,
          rect.top - (slice.first ? extra : 0),
          rect.right + extra,
          rect.bottom + (slice.last ? extra : 0),
        ),
        doAntiAlias: false,
      );
      cap!.paint(
        canvas,
        offset - Offset(0, slice.first ? 0 : extra),
        configuration.copyWith(size: Size(size.width, size.height + extra)),
      );
      canvas.restore();
      return;
    }
    final t = slice.tokens;
    canvas.drawRect(rect, Paint()..color = t.sheet);
    final side = Paint()
      ..color = (t.isDark ? Colors.white : t.hue).withValues(
        alpha: t.isDark ? .045 : .08,
      );
    for (final x in [
      rect.left - (t.isDark ? 0 : .5),
      rect.right - (t.isDark ? .5 : 0),
    ]) {
      canvas.drawRect(Rect.fromLTWH(x, rect.top, .5, size.height), side);
    }
  }
}

class _LongSheet extends BoxDecoration {
  _LongSheet(this.tokens)
    : super(color: tokens.sheet, borderRadius: BorderRadius.circular(22));
  final AppTokens tokens;
  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _LongSheetPainter(tokens);
}

class _LongSheetPainter extends BoxPainter {
  _LongSheetPainter(AppTokens t)
    : full = AppFaces.sheet(t).createBoxPainter(),
      start = AppFaces.sheetSlice(
        t,
        first: true,
        last: false,
      ).createBoxPainter(),
      middle = AppFaces.sheetSlice(
        t,
        first: false,
        last: false,
      ).createBoxPainter(),
      end = AppFaces.sheetSlice(t, first: false, last: true).createBoxPainter();
  final BoxPainter full, start, middle, end;
  @override
  void dispose() {
    full.dispose();
    start.dispose();
    middle.dispose();
    end.dispose();
    super.dispose();
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size!;
    const cap = 96.0;
    if (size.height <= 2 * cap) {
      full.paint(canvas, offset, configuration);
      return;
    }
    final edge = configuration.copyWith(size: Size(size.width, cap));
    start.paint(canvas, offset, edge);
    middle.paint(
      canvas,
      offset + const Offset(0, cap),
      configuration.copyWith(size: Size(size.width, size.height - 2 * cap)),
    );
    end.paint(canvas, offset + Offset(0, size.height - cap), edge);
  }
}
