import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:motor/motor.dart';

import '../core/appearance.dart';
import '../design/motion.dart';

import '../design/theme_reveal.dart';
import '../design/tokens.dart';
import '../design/surfaces.dart';
import '../design/typography.dart';
import '../ui/chrome_button.dart';
import '../ui/press.dart';

/// 共享卡面上的风格色样与明暗切换。
class SettingsAppearance extends StatefulWidget {
  final AppearanceController controller;
  const SettingsAppearance({super.key, required this.controller});

  @override
  State<SettingsAppearance> createState() => _SettingsAppearanceState();
}

class _SettingsAppearanceState extends State<SettingsAppearance> {
  Offset? _origin;

  void _change(VoidCallback change) {
    ThemeReveal.change(context, change, origin: _origin);
    _origin = null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final styles = AppearanceStyle.values;
    final modes = AppearanceMode.values;
    return Listener(
      onPointerDown: (event) => _origin = event.position,
      onPointerMove: (event) => _origin = event.position,
      onPointerCancel: (_) => _origin = null,
      onPointerUp: (_) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => _origin = null),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          children: [
            _StyleSelectorRow(
              styles: styles,
              selected: controller.style,
              showCinnabarDot: !controller.styleDotSeen,
              onSelect: (style) {
                if (style != controller.style) {
                  _change(() => controller.setStyle(style));
                }
              },
            ),
            const SizedBox(height: 12),
            _ModeSlideBar(
              modes: modes,
              selected: controller.mode,
              onSelect: (mode) {
                if (mode != controller.mode) {
                  _change(() => controller.set(mode));
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 共享弹簧轨道：支持点击滑动与水平拖拽跟手切换。
class _SpringSlideTrack extends StatefulWidget {
  final int count;
  final int index;
  final double gap;
  final ValueChanged<int> onSelect;
  final Widget Function(
    BuildContext context,
    double position,
    double itemWidth,
    double step,
  )
  builder;

  const _SpringSlideTrack({
    required this.count,
    required this.index,
    this.gap = 0,
    required this.onSelect,
    required this.builder,
  });

  @override
  State<_SpringSlideTrack> createState() => _SpringSlideTrackState();
}

class _SpringSlideTrackState extends State<_SpringSlideTrack>
    with SingleTickerProviderStateMixin {
  late final SingleMotionController _position;
  bool _dragging = false;
  int _dragNotified = -1;

  @override
  void initState() {
    super.initState();
    _position = SingleMotionController(
      motion: AppMotion.select,
      vsync: this,
      initialValue: widget.index.toDouble(),
    );
  }

  @override
  void didUpdateWidget(covariant _SpringSlideTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging && oldWidget.index != widget.index) {
      _snapTo(widget.index);
    }
  }

  void _snapTo(int target, {double? velocity}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target.toDouble();
    } else {
      _position.animateTo(target.toDouble(), withVelocity: velocity);
    }
  }

  void _onDragStart(DragStartDetails _) {
    _dragging = true;
    _dragNotified = widget.index;
    _position.stop();
  }

  void _onDragUpdate(DragUpdateDetails details, double step) {
    if (step <= 0) return;
    final next = (_position.value + (details.primaryDelta ?? 0) / step).clamp(
      0.0,
      (widget.count - 1).toDouble(),
    );
    _position.value = next;
    final nearest = next.round();
    if (nearest != _dragNotified) {
      _dragNotified = nearest;
      HapticFeedback.selectionClick();
    }
  }

  void _onDragEnd(DragEndDetails details, double step) {
    _dragging = false;
    final velocity = step > 0 ? (details.primaryVelocity ?? 0) / step : 0.0;
    final rawTarget = velocity.abs() > 0.65
        ? (velocity > 0
              ? (_position.value + 0.25).ceil()
              : (_position.value - 0.25).floor())
        : _position.value.round();
    final target = rawTarget.clamp(0, widget.count - 1);
    if (target != widget.index) {
      if (_dragNotified != target) HapticFeedback.selectionClick();
      widget.onSelect(target);
    }
    _snapTo(target, velocity: velocity);
  }

  void _onDragCancel() {
    _dragging = false;
    _snapTo(widget.index);
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final totalGap = widget.gap * (widget.count - 1);
      final itemWidth = (constraints.maxWidth - totalGap) / widget.count;
      final step = itemWidth + widget.gap;
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: (d) => _onDragUpdate(d, step),
        onHorizontalDragEnd: (d) => _onDragEnd(d, step),
        onHorizontalDragCancel: _onDragCancel,
        child: AnimatedBuilder(
          animation: _position,
          builder: (context, _) =>
              widget.builder(context, _position.value, itemWidth, step),
        ),
      );
    },
  );
}

class _StyleSelectorRow extends StatelessWidget {
  final List<AppearanceStyle> styles;
  final AppearanceStyle selected;
  final bool showCinnabarDot;
  final ValueChanged<AppearanceStyle> onSelect;

  const _StyleSelectorRow({
    required this.styles,
    required this.selected,
    required this.showCinnabarDot,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final selectedIndex = styles.indexOf(selected).clamp(0, styles.length - 1);
    return _SpringSlideTrack(
      count: styles.length,
      index: selectedIndex,
      gap: SettingsTokens.previewGap,
      onSelect: (index) => onSelect(styles[index]),
      builder: (context, position, itemWidth, step) => Row(
        children: [
          for (var i = 0; i < styles.length; i++) ...[
            if (i > 0) const SizedBox(width: SettingsTokens.previewGap),
            Expanded(
              child: StylePreviewCard(
                key: ValueKey('settings-style-${styles[i].name}'),
                style: styles[i],
                selected: selected == styles[i],

                dot: styles[i] == AppearanceStyle.cinnabar && showCinnabarDot,
                onTap: () {
                  if (selected == styles[i]) return;
                  HapticFeedback.selectionClick();
                  onSelect(styles[i]);
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeSlideBar extends StatelessWidget {
  final List<AppearanceMode> modes;
  final AppearanceMode selected;
  final ValueChanged<AppearanceMode> onSelect;

  const _ModeSlideBar({
    required this.modes,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final selectedIndex = modes.indexOf(selected).clamp(0, modes.length - 1);
    return SizedBox(
      key: const ValueKey('settings-mode-track'),
      height: SettingsTokens.modeHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            top: 4,
            bottom: 4,
            child: DecoratedBox(decoration: AppFaces.well(t, radius: 99)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: _SpringSlideTrack(
              count: modes.length,
              index: selectedIndex,
              onSelect: (index) => onSelect(modes[index]),
              builder: (context, position, itemWidth, step) => Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 6,
                    bottom: 6,
                    width: itemWidth,
                    child: Transform.translate(
                      offset: Offset(position * step, 0),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: const ValueKey('settings-mode-thumb'),
                          decoration: AppFaces.thumb(t),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < modes.length; i++)
                        Expanded(
                          child: _ModeOption(
                            mode: modes[i],

                            selected: selected == modes[i],
                            emphasis: (1 - (position - i).abs()).clamp(
                              0.0,
                              1.0,
                            ),
                            onTap: () {
                              if (selected == modes[i]) return;
                              HapticFeedback.selectionClick();
                              onSelect(modes[i]);
                            },
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeOption extends StatelessWidget {
  final AppearanceMode mode;

  final bool selected;
  final double emphasis;
  final VoidCallback onTap;

  const _ModeOption({
    required this.mode,

    required this.selected,
    required this.emphasis,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final labelColor = Color.lerp(t.text2, t.text, emphasis)!;
    return Semantics(
      selected: selected,
      child: PressScale(
        key: ValueKey('settings-mode-${mode.name}'),
        semanticLabel: mode.label,
        scale: AppPressScale.control,
        motion: AppMotion.entryTap,
        onTap: onTap,
        child: SizedBox(
          height: SettingsTokens.modeHeight,
          child: ExcludeSemantics(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  mode.label,
                  style: SettingsTokens.modeLabel.copyWith(
                    color: labelColor,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class StylePreviewCard extends StatelessWidget {
  final AppearanceStyle style;
  final bool selected;

  final bool dot;
  final VoidCallback onTap;
  const StylePreviewCard({
    super.key,
    required this.style,
    required this.selected,

    required this.dot,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      selected: selected,
      child: PressScale(
        semanticLabel: style.label,
        scale: AppPressScale.card,
        onTap: onTap,
        child: ExcludeSemantics(
          child: Column(
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: selected ? 1 : 0),
                duration: reduced ? AppMotion.reducedFade : AppMotion.fade,
                child: _StyleMiniature(style: style),
                builder: (context, opacity, child) => DecoratedBox(
                  key: ValueKey('settings-style-outline-${style.name}'),
                  decoration: SettingsTokens.swatch(
                    t,
                    opacity,
                    AppFaces.ring(t).boxShadow!,
                  ),
                  child: child,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      style.label,
                      style: AppType.subhead.copyWith(
                        color: selected ? t.accent : t.text,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (dot) ...[
                    const SizedBox(width: 4),
                    DotBadge(visible: dot),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StyleMiniature extends StatelessWidget {
  const _StyleMiniature({required this.style});
  final AppearanceStyle style;
  @override
  Widget build(BuildContext context) {
    final (bg, band, bar) = SettingsTokens.previewColors(
      style,
      AppTokens.of(context).isDark,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(SettingsTokens.previewRadius),
      child: ColoredBox(
        color: Color(bg),
        child: SizedBox(
          height: SettingsTokens.previewHeight,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 30,
                child: ColoredBox(color: Color(band)),
              ),
              for (final (top, right) in const [(42.0, 12.0), (64.0, 36.0)])
                Positioned(
                  top: top,
                  left: 12,
                  right: right,
                  height: 14,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(bar),
                      borderRadius: BorderRadius.circular(
                        SettingsTokens.previewBarRadius,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
