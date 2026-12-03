import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/motion.dart';
import '../design/tokens.dart';
import '../ui/press.dart';

abstract final class EditorDrawerMetrics {
  static const height = 64.0;
  static const radius = 15.0;
  static const hold = Duration(milliseconds: 420);
  static const teachDelay = Duration(milliseconds: 300);
  static const teachFill = Duration(milliseconds: 460);
  static const teachHold = Duration(milliseconds: 1250);
  static const teachTail = Duration(milliseconds: 1300);
  static const stagger = Duration(milliseconds: 24);
  static const pullStart = 4.0;
  static const pullOpen = 16.0;
  static const cancelDistance = 10.0;
  static const maxLift = 6.0;
  static const liftFactor = .35;
  static const handleWidth = 16.0;
  static const handleHeight = 3.0;
  static const handleTop = 6.0;
  static const handleGrowth = .75;
  static const fingerDiameter = 34.0;
}

class EditorDrawerOption {
  const EditorDrawerOption({
    required this.id,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String id;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
}

class EditorDrawer extends StatefulWidget {
  const EditorDrawer({
    super.key,
    required this.label,
    required this.enabled,
    required this.options,
    required this.child,
    this.selected = false,
    this.above,
    this.background,
    this.radius = EditorDrawerMetrics.radius,
    this.showHandle = true,
    this.optionHeight = 56,
    this.onOpen,
    this.onOpenedByPress,
    this.onTap,
    this.onDemoChanged,
  }) : _menuWidth = null;

  const EditorDrawer.tapMenu({
    super.key,
    required this.label,
    required this.enabled,
    required this.options,
    required this.child,
    required double width,
    this.radius = EditorDrawerMetrics.radius,
  }) : _menuWidth = width,
       selected = false,
       above = null,
       background = null,
       showHandle = false,
       optionHeight = 48,
       onOpen = null,
       onOpenedByPress = null,
       onTap = null,
       onDemoChanged = null;

  final String label;
  final bool enabled;
  final bool selected;
  final List<EditorDrawerOption> options;
  final Widget child;
  final GlobalKey? above;
  final Color? background;
  final double radius;
  final bool showHandle;
  final double optionHeight;
  final bool Function()? onOpen;
  final VoidCallback? onOpenedByPress;

  /// A light tap returns whether to demonstrate opening this drawer.
  /// When omitted, a light tap simply opens it.
  final bool Function()? onTap;
  final ValueChanged<bool>? onDemoChanged;
  final double? _menuWidth;

  @override
  State<EditorDrawer> createState() => _EditorDrawerState();
}

class _EditorDrawerState extends State<EditorDrawer>
    with TickerProviderStateMixin {
  final _portal = OverlayPortalController();
  late final _hold = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _return = AnimationController.unbounded(vsync: this);
  late final _drawer = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _pull = ValueNotifier<double>(0);
  late final _feedback = Listenable.merge([_hold, _return, _pull]);
  Timer? _holdTimer;
  Timer? _demoTimer;
  int? _pointer;
  Offset _down = Offset.zero;
  bool _pulled = false;
  bool _rejectTap = false;
  bool _open = false;
  bool _demo = false;
  bool _finger = false;
  bool _hint = false;
  bool _listensForDemoTouch = false;

  bool get _reduced => MediaQuery.disableAnimationsOf(context);
  bool get _tapMenu => widget._menuWidth != null;
  double get _charge => _open
      ? 1
      : math
            .max(
              _return.value,
              math.max(_hold.value, _pull.value / EditorDrawerMetrics.pullOpen),
            )
            .clamp(0.0, 1.0);

  @override
  void didUpdateWidget(covariant EditorDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.enabled) {
          if (!_tapMenu) {
            _releasePress();
            _stopDemo();
          }
          _close();
        }
      });
    }
  }

  void _downAt(PointerDownEvent event) {
    if (!widget.enabled ||
        _pointer != null ||
        event.buttons != kPrimaryButton) {
      return;
    }
    _stopDemo();
    _pointer = event.pointer;
    _down = event.position;
    _pulled = false;
    _rejectTap = false;
    _return.value = 0;
    _hold
      ..duration = EditorDrawerMetrics.hold
      ..forward(from: 0);
    _holdTimer = Timer(EditorDrawerMetrics.hold, _openFromPress);
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer || _open) return;
    final delta = event.position - _down;
    if (-delta.dy > EditorDrawerMetrics.pullStart &&
        -delta.dy >= delta.dx.abs()) {
      _pulled = true;
      _rejectTap = true;
      _pull.value = -delta.dy;
      if (_pull.value >= EditorDrawerMetrics.pullOpen) _openFromPress();
    } else {
      _pull.value = 0;
      if (delta.distance > EditorDrawerMetrics.cancelDistance) {
        _rejectTap = true;
        _releasePress();
      }
    }
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _rejectTap |= _pulled || event is PointerCancelEvent;
    _releasePress();
  }

  void _releasePress() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _pointer = null;
    final from = _charge;
    _hold.reset();
    _pull.value = 0;
    if (!_open) _rebound(from);
  }

  void _rebound(double from) {
    _return.value = from;
    AppMotion.settle(
      _return,
      target: 0,
      motion: AppMotion.tap,
      reduced: _reduced,
    );
  }

  void _openFromPress() {
    if (_pointer == null || !widget.enabled) return;
    _rejectTap = true;
    _openManually();
    _releasePress();
  }

  void _tap() {
    if (_rejectTap) {
      _rejectTap = false;
      return;
    }
    final action = widget.onTap;
    if (action == null) {
      _openManually(byPress: false);
    } else if (action()) {
      _startDemo();
    }
  }

  void _openManually({bool byPress = true}) {
    if (!widget.enabled || _open) return;
    _stopDemo();
    if (widget.onOpen?.call() == false) return;
    if (byPress) widget.onOpenedByPress?.call();
    HapticFeedback.selectionClick();
    _show();
  }

  void _show() {
    setState(() => _open = true);
    _portal.show();
    _drawer.forward(from: 0);
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    if (!_tapMenu) _rebound(1);
    _drawer.reverse().whenCompleteOrCancel(() {
      if (mounted && !_open && _portal.isShowing) _portal.hide();
    });
  }

  void _listenForDemoTouch(bool listen) {
    if (_listensForDemoTouch == listen) return;
    _listensForDemoTouch = listen;
    final router = GestureBinding.instance.pointerRouter;
    if (listen) {
      router.addGlobalRoute(_demoPointer);
    } else {
      router.removeGlobalRoute(_demoPointer);
    }
  }

  void _demoPointer(PointerEvent event) {
    if (event is PointerDownEvent) _stopDemo();
  }

  void _setHint(bool show) {
    if (_hint == show) return;
    _hint = show;
    widget.onDemoChanged?.call(show);
  }

  void _startDemo() {
    _stopDemo();
    _demo = true;
    _listenForDemoTouch(true);
    _demoTimer = Timer(EditorDrawerMetrics.teachDelay, () {
      _setHint(true);
      setState(() => _finger = true);
      _hold
        ..duration = EditorDrawerMetrics.teachFill
        ..forward(from: 0);
      _demoTimer = Timer(EditorDrawerMetrics.teachFill, () {
        _listenForDemoTouch(false);
        setState(() => _finger = false);
        _hold.reset();
        _show();
        _demoTimer = Timer(EditorDrawerMetrics.teachHold, () {
          _close();
          _listenForDemoTouch(true);
          _demoTimer = Timer(EditorDrawerMetrics.teachTail, _stopDemo);
        });
      });
    });
  }

  void _stopDemo({bool adopt = false}) {
    if (!_demo) return;
    _demo = false;
    _demoTimer?.cancel();
    _listenForDemoTouch(false);
    final from = _charge;
    if (_finger) {
      setState(() => _finger = false);
      _hold.reset();
      _rebound(from);
    }
    _setHint(false);
    if (!adopt) _close();
  }

  @override
  void dispose() {
    if (!_tapMenu) {
      _holdTimer?.cancel();
      _demoTimer?.cancel();
      _listenForDemoTouch(false);
      _hold.dispose();
      _pull.dispose();
      _return.dispose();
    }
    _drawer.dispose();
    super.dispose();
  }

  Widget _overlay(BuildContext context, OverlayChildLayoutInfo info) {
    final tokens = AppTokens.of(context);
    final surface = _tapMenu && tokens.isDark
        ? tokens.surface2
        : tokens.surface;
    final safe = MediaQuery.viewPaddingOf(context);
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final above = widget.above?.currentContext?.findRenderObject();
    final box = this.context.findRenderObject();
    final panelOffset = above is RenderBox && box is RenderBox
        ? box.localToGlobal(Offset.zero, ancestor: above).dy
        : 0.0;
    const margin = 10.0;
    final usableWidth = info.overlaySize.width - safe.horizontal;
    final width = math.min(
      widget._menuWidth ?? 480.0,
      usableWidth - 2 * margin,
    );
    final left = _tapMenu
        ? (anchor.center.dx - width / 2).clamp(
            safe.left + margin,
            info.overlaySize.width - safe.right - margin - width,
          )
        : (usableWidth - width) / 2 + safe.left;
    const padding = 8.0;
    final height = math.max(
      widget.optionHeight,
      MediaQuery.textScalerOf(context).scale(12) * 2.3 + 28,
    );
    final top = math.max(
      safe.top,
      anchor.top - panelOffset - height - padding * 2 - 10,
    );
    final origin = (anchor.center.dx - left).clamp(18.0, width - 18);
    final reduced = _reduced;
    final spring = AppMotion.curveOf(AppMotion.sheet);
    final base = spring.duration.inMilliseconds;
    final duration = reduced
        ? AppMotion.reducedFade
        : spring.duration +
              EditorDrawerMetrics.stagger * (widget.options.length - 1);
    return Stack(
      children: [
        if (_open)
          Positioned.fill(
            child: TextFieldTapRegion(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) {
                  _stopDemo();
                  _close();
                },
                child: const SizedBox.expand(),
              ),
            ),
          ),
        Positioned(
          left: left,
          top: top,
          width: width,
          child: IgnorePointer(
            ignoring: !_open,
            child: ExcludeSemantics(
              excluding: !_open,
              child: TextFieldTapRegion(
                child: AnimatedBuilder(
                  animation: _drawer,
                  builder: (_, child) {
                    final time = _drawer.value * duration.inMilliseconds;
                    final progress = reduced
                        ? _drawer.value
                        : spring.transform((time / base).clamp(0, 1));
                    return Opacity(
                      opacity: (progress * (reduced ? 1 : 1.6)).clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, reduced ? 0 : (1 - progress) * 12),
                        child: Transform.scale(
                          alignment: Alignment(2 * origin / width - 1, 1),
                          scale: reduced ? 1 : .82 + .18 * progress,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (_) => _stopDemo(adopt: true),
                    child: Stack(
                      key: const ValueKey('editor-drawer'),
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: origin - 5,
                          bottom: -5,
                          child: Transform.rotate(
                            angle: math.pi / 4,
                            child: ColoredBox(
                              color: surface,
                              child: const SizedBox.square(dimension: 12),
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(AppRadii.lg),
                            boxShadow: tokens.shadowE2,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(padding),
                            child: SizedBox(
                              height: height,
                              child: Row(
                                spacing: 4,
                                children: [
                                  for (final (index, option)
                                      in widget.options.indexed)
                                    Expanded(
                                      child: _choice(
                                        option,
                                        index,
                                        tokens,
                                        duration.inMilliseconds,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _choice(
    EditorDrawerOption option,
    int index,
    AppTokens tokens,
    int duration,
  ) {
    final radius = BorderRadius.circular(AppRadii.sm);
    final child = Semantics(
      key: ValueKey(option.id),
      selected: option.selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: option.selected ? tokens.accentFill : null,
          borderRadius: radius,
        ),
        child: PressHighlight(
          semanticLabel: option.label,
          borderRadius: radius,
          onTap: () {
            if (_tapMenu) {
              if (!_open || !widget.enabled) return;
              _close();
            }
            _stopDemo(adopt: true);
            option.onTap();
          },
          child: ExcludeSemantics(child: SizedBox.expand(child: option.child)),
        ),
      ),
    );
    if (_reduced) return child;
    return AnimatedBuilder(
      animation: _drawer,
      child: child,
      builder: (context, child) {
        final delay = index * EditorDrawerMetrics.stagger.inMilliseconds;
        final spring = AppMotion.curveOf(AppMotion.pop);
        final t =
            ((_drawer.value * duration - delay) /
                    spring.duration.inMilliseconds)
                .clamp(0.0, 1.0);
        final p = spring.transform(t);
        return Opacity(
          opacity: (t * 2).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - p) * 10),
            child: Transform.scale(scale: .86 + .14 * p, child: child),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final radius = BorderRadius.circular(widget.radius);
    final duration = _reduced
        ? AppMotion.reducedFade
        : AppMotion.sheetDuration +
              EditorDrawerMetrics.stagger * (widget.options.length - 1);
    _drawer
      ..duration = duration
      ..reverseDuration = _reduced ? AppMotion.reducedFade : AppMotion.fade;
    if (_tapMenu) {
      return PopScope(
        canPop: !_open,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: _overlay,
          child: Semantics(
            expanded: _open,
            child: PressHighlight(
              semanticLabel: widget.label,
              borderRadius: radius,
              onTap: widget.enabled ? _tap : null,
              child: Center(child: ExcludeSemantics(child: widget.child)),
            ),
          ),
        ),
      );
    }
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: _overlay,
      child: Semantics(
        selected: widget.selected || _open,
        onLongPress: widget.enabled ? _openManually : null,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _downAt,
          onPointerMove: _move,
          onPointerUp: _end,
          onPointerCancel: _end,
          child: AnimatedBuilder(
            animation: _pull,
            builder: (_, child) => Transform.translate(
              offset: Offset(
                0,
                _reduced
                    ? 0
                    : -math.min(
                        EditorDrawerMetrics.maxLift,
                        _pull.value * EditorDrawerMetrics.liftFactor,
                      ),
              ),
              child: child,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.showHandle && (_open || widget.selected)
                    ? tokens.accentFill
                    : widget.background,
                borderRadius: radius,
              ),
              child: PressHighlight(
                semanticLabel: widget.showHandle
                    ? '${widget.label}，按住选其他'
                    : widget.label,
                borderRadius: radius,
                onTap: widget.enabled ? _tap : null,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (!widget.showHandle)
                      ExcludeSemantics(child: widget.child)
                    else
                      Transform.translate(
                        offset: const Offset(0, 2),
                        child: ExcludeSemantics(child: widget.child),
                      ),
                    if (widget.showHandle)
                      Positioned(
                        top: EditorDrawerMetrics.handleTop,
                        child: RepaintBoundary(
                          child: SizedBox(
                            width:
                                EditorDrawerMetrics.handleWidth *
                                (1 + EditorDrawerMetrics.handleGrowth),
                            height: EditorDrawerMetrics.handleHeight,
                            child: CustomPaint(
                              key: const ValueKey('drawer-handle-progress'),
                              painter: _DrawerHandle(
                                listenable: _feedback,
                                progress: () => _charge,
                                reduced: _reduced,
                                base: tokens.text.withValues(alpha: .22),
                                accent: tokens.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (widget.showHandle)
                      IgnorePointer(
                        child: AnimatedSwitcher(
                          duration: _reduced
                              ? AppMotion.reducedFade
                              : AppMotion.fade,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: _reduced
                                    ? child
                                    : ScaleTransition(
                                        scale: animation.drive(
                                          Tween(begin: 1.3, end: 1.0),
                                        ),
                                        child: child,
                                      ),
                              ),
                          child: _finger
                              ? _PressFinger(tokens: tokens)
                              : const SizedBox.square(
                                  dimension: EditorDrawerMetrics.fingerDiameter,
                                ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DrawerHandle extends CustomPainter {
  _DrawerHandle({
    required Listenable listenable,
    required this.progress,
    required this.reduced,
    required this.base,
    required this.accent,
  }) : super(repaint: listenable);

  final double Function() progress;
  final bool reduced;
  final Color base;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress();
    final width =
        EditorDrawerMetrics.handleWidth *
        (1 + (reduced ? 0 : EditorDrawerMetrics.handleGrowth * p));
    final center = size.center(Offset.zero);
    final radius = Radius.circular(size.height / 2);
    final paint = Paint()..color = base;
    final bounds = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: width, height: size.height),
      radius,
    );
    canvas.drawRRect(bounds, paint);
    if (p > 0) {
      canvas.save();
      canvas.clipRRect(bounds);
      canvas.drawRect(
        Rect.fromCenter(center: center, width: width * p, height: size.height),
        paint..color = accent,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _DrawerHandle oldDelegate) => true;
}

class _PressFinger extends StatelessWidget {
  const _PressFinger({required this.tokens});

  final AppTokens tokens;

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: const Offset(0, 4),
    child: DecoratedBox(
      key: const ValueKey('drawer-press-demo-finger'),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.text.withValues(alpha: .10),
        border: Border.all(color: tokens.text.withValues(alpha: .22)),
        boxShadow: [
          BoxShadow(
            color: tokens.text.withValues(alpha: .14),
            offset: const Offset(0, 6),
            blurRadius: 14,
          ),
        ],
      ),
      child: const SizedBox.square(
        dimension: EditorDrawerMetrics.fingerDiameter,
      ),
    ),
  );
}

Widget editorChoiceGlyph(BuildContext context, Object choice, Widget glyph) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  return AnimatedSwitcher(
    duration: reduced ? AppMotion.reducedFade : AppMotion.pop.duration,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: reduced
          ? child
          : ScaleTransition(
              scale: animation.drive(
                Tween(
                  begin: .55,
                  end: 1.0,
                ).chain(CurveTween(curve: AppMotion.curveOf(AppMotion.pop))),
              ),
              child: child,
            ),
    ),
    layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
    child: KeyedSubtree(key: ValueKey(choice), child: glyph),
  );
}
