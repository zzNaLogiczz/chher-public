/// 统一按压反馈
///
/// 块状控件用 [PressScale](整体缩小),整行用 [PressHighlight](底色变深)。
/// 块状控件按下立即反馈；滚动行按住后才高亮，避免起滑闪条。
/// 两者共享同一套按压核心:移动超过 touch slop 取消、
/// Enter/Space 触发、仅键盘焦点显示焦点环。
library;

import 'dart:async';

import 'package:flutter/gestures.dart'
    show kTouchSlop, LongPressGestureRecognizer, TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:motor/motor.dart';

import '../design/feedback.dart';
import '../design/motion.dart';
import '../design/shapes.dart';
import '../design/tokens.dart';
import '../widgets/expressive_controls.dart' show ActionFocusRing;

/// 按压核心:只负责手势、键盘、语义与焦点环,反馈由 [builder] 与 [onPressedChanged] 决定。
class _PressCore extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Duration? longPressDuration;
  final String? semanticLabel;
  final ValueChanged<bool> onPressedChanged;
  final VoidCallback onPressCancelled;
  final Widget Function(BuildContext context, Widget ringed) builder;
  final Widget child;
  final bool deferPressInScrollable;

  const _PressCore({
    required this.onTap,
    required this.onLongPress,
    this.longPressDuration,
    required this.semanticLabel,
    required this.onPressedChanged,
    required this.onPressCancelled,
    required this.builder,
    required this.child,
    this.deferPressInScrollable = false,
  });

  @override
  State<_PressCore> createState() => _PressCoreState();
}

class _PressCoreState extends State<_PressCore> {
  Offset? _origin;
  bool _down = false;
  bool _showFocus = false;
  Timer? _pressDelay;
  bool _rowMoved = false;
  bool _highlightOnTap = false;
  ScrollPosition? _scrollPosition;

  bool get _isScrollableRow =>
      widget.deferPressInScrollable && _scrollPosition != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (_scrollPosition == position) return;
    _scrollPosition?.isScrollingNotifier.removeListener(_scrollChanged);
    _scrollPosition = position;
    position?.isScrollingNotifier.addListener(_scrollChanged);
  }

  void _scrollChanged() {
    if (_scrollPosition?.isScrollingNotifier.value == true) _cancel();
  }

  void _cancel() {
    _origin = null;
    _cancelDelay();
    _highlightOnTap = false;
    if (!_down) return;
    _down = false;
    widget.onPressCancelled();
  }

  @override
  void dispose() {
    _cancelDelay();
    _scrollPosition?.isScrollingNotifier.removeListener(_scrollChanged);
    super.dispose();
  }

  void _press(bool down) {
    if (!mounted || _down == down || (down && widget.onTap == null)) return;
    _down = down;
    widget.onPressedChanged(down);
  }

  void _cancelDelay() {
    _pressDelay?.cancel();
    _pressDelay = null;
  }

  @override
  void didUpdateWidget(covariant _PressCore oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 按压中途被禁用:立刻释放反馈
    if (widget.onTap == null) _cancel();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final child = widget.builder(
      context,
      ActionFocusRing(visible: _showFocus && enabled, child: widget.child),
    );
    final onTap = enabled
        ? () {
            if (_rowMoved) return;
            if (_highlightOnTap) {
              _highlightOnTap = false;
              _press(true);
              _press(false);
            }
            widget.onTap?.call();
          }
        : null;
    void onLongPress() {
      if (!_rowMoved) widget.onLongPress?.call();
    }

    final duration = widget.longPressDuration;
    final gestures = duration == null
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onTap,
            onTapCancel: _cancel,
            onLongPress: widget.onLongPress == null ? null : onLongPress,
            child: child,
          )
        : RawGestureDetector(
            key: ValueKey(duration),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            gestures: {
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (recognizer) => recognizer
                      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                        context,
                      )
                      ..onTap = onTap
                      ..onTapCancel = _cancel,
                  ),
              // An unavailable hold action still consumes the gesture.
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(duration: duration),
                    (recognizer) => recognizer
                      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                        context,
                      )
                      ..onLongPress = onLongPress,
                  ),
            },
            child: child,
          );
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      enabled: enabled,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: FocusableActionDetector(
        enabled: enabled,
        onShowFocusHighlight: (value) {
          if (mounted && value != _showFocus) {
            setState(() => _showFocus = value);
          }
        },
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap?.call();
              return null;
            },
          ),
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            _cancelDelay();
            _rowMoved = false;
            _highlightOnTap = false;
            _origin = event.position;
            if (_isScrollableRow) {
              if (enabled &&
                  _scrollPosition?.isScrollingNotifier.value == false) {
                _pressDelay = Timer(AppMotion.listPressDelay, () {
                  _pressDelay = null;
                  _press(true);
                });
              }
            } else {
              _press(true);
            }
          },
          onPointerMove: (event) {
            final origin = _origin;
            final slop = _isScrollableRow
                ? FeedbackMetrics.listPressSlop
                : kTouchSlop;
            if (origin != null &&
                (event.position - origin).distanceSquared > slop * slop) {
              _rowMoved = _isScrollableRow;
              _cancel();
            }
          },
          onPointerUp: (_) {
            _origin = null;
            _highlightOnTap = _pressDelay != null;
            _cancelDelay();
            _press(false);
          },
          onPointerCancel: (_) => _cancel(),
          child: gestures,
        ),
      ),
    );
  }
}

/// 块状控件的按压:按下整体缩小,松手以 [AppMotion.tap] 弹回。
class PressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Duration? longPressDuration;
  final double scale;
  final String? semanticLabel;
  final Widget Function(Widget scaledChild)? surroundScaledChild;

  /// Optional contrast feedback for small inline marks whose scale is subtle.
  final double pressedOpacity;

  /// 可选的紧凑圆角底色,与缩放共享同一次按压状态。
  final Color? pressedColor;
  final double? pressedRadius;
  final CupertinoMotion motion;

  const PressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.longPressDuration,
    this.scale = AppPressScale.control,
    this.semanticLabel,
    this.surroundScaledChild,
    this.pressedOpacity = 1,
    this.pressedColor,
    this.pressedRadius,
    this.motion = AppMotion.tap,
  }) : assert(pressedOpacity > 0 && pressedOpacity <= 1);

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  late final _scale = SingleMotionController(
    motion: widget.motion,
    vsync: this,
    initialValue: 1,
  );
  bool _reduced = false;
  bool _pressed = false;
  bool _cancelled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _scale.value = 1;
  }

  void _onPressed(bool down) {
    _cancelled = false;
    if ((widget.pressedOpacity < 1 || widget.pressedColor != null) &&
        _pressed != down) {
      setState(() => _pressed = down);
    }
    if (_reduced) {
      _scale.value = 1;
    } else {
      _scale.animateTo(down ? widget.scale : 1);
    }
  }

  void _onCancelled() {
    _cancelled = true;
    if (_pressed) setState(() => _pressed = false);
    _scale.value = 1;
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  Widget _scaled(Widget child) => AnimatedBuilder(
    animation: _scale,
    child: child,
    builder: (_, child) => Transform.scale(scale: _scale.value, child: child),
  );

  @override
  Widget build(BuildContext context) {
    return _PressCore(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      longPressDuration: widget.longPressDuration,
      semanticLabel: widget.semanticLabel,
      onPressedChanged: _onPressed,
      onPressCancelled: _onCancelled,
      builder: (_, ringed) {
        final color = widget.pressedColor;
        var content = ringed;
        if (widget.pressedOpacity < 1) {
          content = AnimatedOpacity(
            opacity: _pressed ? widget.pressedOpacity : 1,
            duration: _pressed || _reduced || _cancelled
                ? Duration.zero
                : AppMotion.fade,
            curve: Curves.easeOut,
            child: content,
          );
        }
        if (color != null) {
          content = AnimatedContainer(
            duration: _pressed || _reduced || _cancelled
                ? Duration.zero
                : AppMotion.fade,
            curve: Curves.easeOut,
            decoration: ShapeDecoration(
              color: color.withValues(alpha: _pressed ? color.a : 0),
              shape: appShape(widget.pressedRadius ?? AppRadii.sm),
            ),
            child: content,
          );
        }
        final surround = widget.surroundScaledChild;
        return surround == null ? _scaled(content) : surround(_scaled(content));
      },
      child: widget.child,
    );
  }
}

/// 滚动行按住 70ms 后铺上 `pressed` 底色，松手淡回，不缩放；
/// 未放入滚动视口的独立条目仍在按下时反馈。
class PressHighlight extends StatefulWidget {
  /// 松手后底色淡回的时长(规格 §5.7 规则 3 规定,允许的非弹簧例外)
  static const fadeBack = Duration(milliseconds: 200);

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final String? semanticLabel;

  /// 按下底色,默认 `pressed`;浮动胶囊内的格子用 `fill`(规格 §6.2)
  final Color? color;
  final EdgeInsets paintInset;

  const PressHighlight({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.semanticLabel,
    this.color,
    this.paintInset = EdgeInsets.zero,
  });

  @override
  State<PressHighlight> createState() => _PressHighlightState();
}

class _PressHighlightState extends State<PressHighlight>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: PressHighlight.fadeBack,
  );

  void _onPressed(bool down) {
    if (down) {
      _fade.value = 1;
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _fade.value = 0;
    } else {
      _fade.reverse();
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pressed = widget.color ?? AppTokens.of(context).pressed;
    return _PressCore(
      deferPressInScrollable: true,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      semanticLabel: widget.semanticLabel,
      onPressedChanged: _onPressed,
      onPressCancelled: () => _fade.value = 0,
      builder: (_, ringed) => AnimatedBuilder(
        animation: _fade,
        child: ringed,
        builder: (_, child) {
          final tint = ColoredBox(
            color: Color.lerp(
              pressed.withValues(alpha: 0),
              pressed,
              _fade.value,
            )!,
            child: child,
          );
          final radius = widget.borderRadius;
          return Padding(
            padding: widget.paintInset,
            child: radius == null
                ? tint
                : ClipRRect(borderRadius: radius, child: tint),
          );
        },
      ),
      child: widget.child,
    );
  }
}
