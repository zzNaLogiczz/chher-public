/// 邪恶指数刻度：按用户组区间排成一排格子，点或拖动选分。
library;

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../design/rating_tokens.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../models/post_interaction.dart';

/// 分值写法：正分带「+」，负分用减号「−」，零分写 0。
String formatRatingPoints(int value) =>
    value > 0 ? '+$value' : (value < 0 ? '−${-value}' : '0');

/// The cells of one score type. A small range shows every non-zero value. A
/// wider one shows the source's own common values (getratelist(): about ten
/// evenly spaced values from max down to min), and a drag can stop between
/// them. Values past today's quota stay on the scale but cannot be picked.
class RatingScalePlan {
  final List<int> cells;

  /// Cells skip values: drags interpolate and the reading gets ±1 steps.
  final bool fine;
  final int low;
  final int high;

  const RatingScalePlan._(
    this.cells, {
    required this.fine,
    required this.low,
    required this.high,
  });

  static const exactCells = 12;

  factory RatingScalePlan.of(RateScoreType type) {
    final low = math.max(type.min, -type.remaining);
    final high = math.min(type.max, type.remaining);
    final count =
        type.max - type.min + 1 - (type.min <= 0 && type.max >= 0 ? 1 : 0);
    if (count <= exactCells) {
      return RatingScalePlan._(
        [
          for (var n = type.min; n <= type.max; n++)
            if (n != 0) n,
        ],
        fine: false,
        low: low,
        high: high,
      );
    }
    final step = ((type.max - type.min) / 10).ceil();
    return RatingScalePlan._(
      [
        for (var n = type.max; n >= type.min; n -= step)
          if (n != 0) n,
      ].reversed.toList(growable: false),
      fine: true,
      low: low,
      high: high,
    );
  }

  /// Whether any non-zero value can be picked today.
  bool get usable => low <= high && (low < 0 || high > 0);
  bool allows(int value) => value >= low && value <= high;
  int clamp(int value) => low <= high ? value.clamp(low, high) : 0;
}

class RatingScale extends StatelessWidget {
  final RatingScalePlan plan;
  final int value;
  final bool enabled;
  final String label;
  final ValueChanged<int> onChanged;

  const RatingScale({
    super.key,
    required this.plan,
    required this.value,
    required this.enabled,
    required this.label,
    required this.onChanged,
  });

  void _pick(int next) {
    if (!enabled || next == value) return;
    HapticFeedback.selectionClick();
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final up = plan.clamp(value + 1), down = plan.clamp(value - 1);
    return Semantics(
      container: true,
      slider: true,
      enabled: enabled,
      label: label,
      value: formatRatingPoints(value),
      increasedValue: formatRatingPoints(up),
      decreasedValue: formatRatingPoints(down),
      onIncrease: enabled && up != value ? () => _pick(up) : null,
      onDecrease: enabled && down != value ? () => _pick(down) : null,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final geometry = _ScaleGeometry(plan.cells, box.maxWidth);
            int dragged(Offset at) =>
                plan.clamp(geometry.valueAt(at.dx, fine: plan.fine));
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: enabled
                  ? (d) {
                      final n =
                          plan.cells[geometry.nearest(d.localPosition.dx)];
                      if (plan.allows(n)) _pick(n);
                    }
                  : null,
              onHorizontalDragStart: enabled
                  ? (d) => _pick(dragged(d.localPosition))
                  : null,
              onHorizontalDragUpdate: enabled
                  ? (d) => _pick(dragged(d.localPosition))
                  : null,
              child: SizedBox(
                height: RatingTokens.cellHeight,
                child: Stack(
                  children: [
                    for (var i = 0; i < plan.cells.length; i++)
                      Positioned(
                        left: geometry.left(i),
                        width: geometry.cellWidth,
                        top: 0,
                        bottom: 0,
                        child: _cell(context, geometry, i),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, _ScaleGeometry geometry, int i) {
    final t = AppTokens.of(context);
    final cells = plan.cells;
    final n = cells[i];
    final positive = n > 0;
    final current = n == value;
    final reached =
        !current &&
        value != 0 &&
        (n > 0) == (value > 0) &&
        n.abs() <= value.abs();
    var fill = t.isDark ? t.surface2 : t.fill3;
    var ink = t.text3;
    if (current) {
      fill = positive ? t.accent : t.text;
      ink = positive ? t.onAccent : t.bg;
    } else if (reached) {
      fill = positive ? t.accentFill : t.fill;
      ink = positive ? t.accent : t.text;
    }
    Radius corner(bool outer, bool group) => Radius.circular(
      outer
          ? RatingTokens.outerRadius
          : (group ? RatingTokens.groupRadius : RatingTokens.innerRadius),
    );
    final groupEnd = geometry.signed && n < 0 && cells[i + 1] > 0;
    final groupStart = geometry.signed && n > 0 && cells[i - 1] < 0;
    final dense = cells.length > 10 || cells.first <= -10;
    return Opacity(
      opacity: plan.allows(n) ? 1 : RatingTokens.blockedOpacity,
      child: AnimatedContainer(
        key: ValueKey('rating-cell-$n'),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : RatingTokens.cellFade,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.horizontal(
            left: corner(i == 0, groupStart),
            right: corner(i == cells.length - 1, groupEnd),
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            n > 0 ? '$n' : '−${-n}',
            maxLines: 1,
            style: AppType.subhead.copyWith(
              fontSize: dense
                  ? RatingTokens.denseCellSize
                  : RatingTokens.cellSize,
              fontWeight: FontWeight.w600,
              height: 1,
              letterSpacing: dense ? RatingTokens.denseTracking : 0,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _ScaleGeometry {
  final List<int> cells;
  final double width;
  late final bool signed = cells.first < 0 && cells.last > 0;
  late final double cellWidth =
      (width -
          RatingTokens.cellGap * (cells.length - 1) -
          (signed ? RatingTokens.signGap : 0)) /
      cells.length;

  _ScaleGeometry(this.cells, this.width);

  double left(int i) =>
      i * (cellWidth + RatingTokens.cellGap) +
      (signed && cells[i] > 0 ? RatingTokens.signGap : 0);
  double center(int i) => left(i) + cellWidth / 2;

  int nearest(double dx) {
    var best = 0;
    for (var i = 1; i < cells.length; i++) {
      if ((center(i) - dx).abs() < (center(best) - dx).abs()) best = i;
    }
    return best;
  }

  int valueAt(double dx, {required bool fine}) {
    if (!fine) return cells[nearest(dx)];
    final last = cells.length - 1;
    if (dx <= center(0)) return cells.first;
    if (dx >= center(last)) return cells.last;
    for (var i = 0; i < last; i++) {
      final a = center(i), b = center(i + 1);
      if (dx <= b) {
        final t = (dx - a) / (b - a);
        return (cells[i] + t * (cells[i + 1] - cells[i])).round();
      }
    }
    return cells.last;
  }
}
