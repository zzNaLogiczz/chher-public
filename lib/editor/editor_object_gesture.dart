import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../design/editor_tokens.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import 'editor_document.dart';
import 'editor_image_drag.dart';

class EditorObjectPress extends StatefulWidget {
  const EditorObjectPress({
    super.key,
    required this.selected,
    required this.radius,
    required this.builder,
    this.outline = true,
  });

  final bool selected;
  final double radius;
  final Widget Function(BuildContext, EditorObjectPressState) builder;
  final bool outline;

  @override
  State<EditorObjectPress> createState() => EditorObjectPressState();
}

class EditorObjectPressState extends State<EditorObjectPress>
    with SingleTickerProviderStateMixin {
  late final _charge = AnimationController(
    vsync: this,
    duration: EditorObjectTokens.chargeDuration,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _pressed = false;
  bool _charging = false;

  void _press() => setState(() => _pressed = true);

  void _startCharge() {
    _charge.forward(from: 0);
    setState(() => _charging = true);
  }

  void _release() {
    if (!mounted || (!_pressed && !_charging)) return;
    _charge.reset();
    setState(() {
      _pressed = false;
      _charging = false;
    });
  }

  @override
  void dispose() {
    _charge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _charge,
      child: widget.builder(context, this),
      builder: (context, child) {
        final value = _charge.value;
        final scale = !_pressed || reduced
            ? 1.0
            : _charging
            ? EditorObjectTokens.pressScale +
                  (EditorObjectTokens.chargeScale -
                          EditorObjectTokens.pressScale) *
                      EditorObjectTokens.chargeCurve.transform(value)
            : EditorObjectTokens.pressScale;
        return Transform.scale(
          scale: scale,
          transformHitTests: false,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              child!,
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: _charging
                        ? const ValueKey('editor-object-charge')
                        : null,
                    painter: _ObjectOutline(
                      radius: widget.radius,
                      accent: tokens.accent,
                      background: tokens.bg,
                      selected: widget.selected && widget.outline,
                      charge: _charging ? value : null,
                      reduced: reduced,
                      pressed: _pressed,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class EditorObjectOutline extends StatelessWidget {
  const EditorObjectOutline({
    super.key,
    required this.radius,
    required this.child,
  });

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return CustomPaint(
      foregroundPainter: _ObjectOutline(
        radius: radius,
        accent: tokens.accent,
        background: tokens.bg,
        selected: true,
      ),
      child: child,
    );
  }
}

class _ObjectOutline extends CustomPainter {
  const _ObjectOutline({
    required this.radius,
    required this.accent,
    required this.background,
    this.selected = false,
    this.charge,
    this.reduced = false,
    this.pressed = false,
  });

  final double radius;
  final Color accent;
  final Color background;
  final bool selected;
  final double? charge;
  final bool reduced;
  final bool pressed;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final paint = Paint();
    if (selected) {
      const gap = EditorObjectTokens.selectionGap;
      const stroke = EditorObjectTokens.selectionStroke;
      paint.style = PaintingStyle.stroke;
      canvas.drawRRect(
        bounds.inflate(gap / 2),
        paint
          ..color = background
          ..strokeWidth = gap,
      );
      canvas.drawRRect(
        bounds.inflate(gap + stroke / 2),
        paint
          ..color = accent
          ..strokeWidth = stroke,
      );
    }
    if (reduced && pressed) {
      canvas.drawRRect(
        bounds,
        paint
          ..style = PaintingStyle.fill
          ..color = accent.withValues(alpha: .13),
      );
    }
    if (charge case final progress?) {
      if (progress == 0) return;
      final ring = bounds.inflate(1.5);
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = reduced
            ? accent.withValues(
                alpha:
                    (progress *
                            EditorObjectTokens.chargeDuration.inMilliseconds /
                            AppMotion.reducedFade.inMilliseconds)
                        .clamp(0.0, 1.0),
              )
            : accent;
      if (reduced) {
        canvas.drawRRect(ring, paint);
      } else {
        final path = Path()..addRRect(ring);
        final metric = path.computeMetrics().first;
        canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ObjectOutline oldDelegate) =>
      radius != oldDelegate.radius ||
      accent != oldDelegate.accent ||
      background != oldDelegate.background ||
      selected != oldDelegate.selected ||
      charge != oldDelegate.charge ||
      reduced != oldDelegate.reduced ||
      pressed != oldDelegate.pressed;
}

class EditorObjectGesture extends StatelessWidget {
  const EditorObjectGesture({
    super.key,
    required this.block,
    required this.press,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
    this.member,
    this.memberSelected = false,
  });

  final EditorBlock block;
  final EditorObjectPressState press;
  final String label;
  final bool selected;
  final EditorPhoto? member;
  final bool memberSelected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final drag = context.findAncestorStateOfType<EditorImageDragRegionState>();
    return Semantics(
      label: label,
      button: true,
      selected: member == null ? selected : memberSelected,
      onTap: onTap,
      child: drag == null
          ? GestureDetector(
              onTap: onTap,
              excludeFromSemantics: true,
              child: child,
            )
          : RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              gestures: {
                _ObjectRecognizer:
                    GestureRecognizerFactoryWithHandlers<_ObjectRecognizer>(
                      _ObjectRecognizer.new,
                      (recognizer) => recognizer
                        ..onPress = press._press
                        ..onCharge = press._startCharge
                        ..onRelease = press._release
                        ..onTap = onTap
                        ..onLift = ((point) {
                          final box =
                              (member == null ? press.context : context)
                                      .findRenderObject()!
                                  as RenderBox;
                          drag.start(
                            block,
                            member,
                            point,
                            MatrixUtils.transformRect(
                              box.getTransformTo(null),
                              Offset.zero & box.size,
                            ),
                          );
                        })
                        ..onMove = drag.move
                        ..onFinish = drag.finish
                        ..onCancel = drag.cancel,
                    ),
              },
              child: child,
            ),
    );
  }
}

class _ObjectRecognizer extends OneSequenceGestureRecognizer {
  late VoidCallback onPress;
  late VoidCallback onCharge;
  late VoidCallback onRelease;
  late VoidCallback onTap;
  late ValueChanged<Offset> onLift;
  late ValueChanged<Offset> onMove;
  late ValueChanged<Offset> onFinish;
  late VoidCallback onCancel;

  int? _pointer;
  Timer? _charge;
  Timer? _hold;
  Offset _origin = Offset.zero;
  Offset _point = Offset.zero;
  bool _accepted = false;
  bool _wantsLift = false;
  bool _lifted = false;
  bool _released = false;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null &&
      event.buttons == kPrimaryButton &&
      super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _point = _origin = event.position;
    onPress();
    _charge = Timer(EditorObjectTokens.chargeAfter, onCharge);
    _hold = Timer(EditorObjectTokens.liftAfter, _lift);
  }

  void _lift() {
    if (_pointer == null) return;
    _wantsLift = true;
    resolve(GestureDisposition.accepted);
    if (_accepted && !_lifted) _startDrag();
  }

  void _startDrag() {
    _lifted = true;
    onLift(_point);
    onRelease();
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _point = event.position;
    if (event is PointerMoveEvent) {
      if (_lifted) {
        onMove(_point);
      } else {
        final distance = (_point - _origin).distance;
        if (distance > EditorObjectTokens.holdSlop) {
          resolve(GestureDisposition.rejected);
          _reset();
        }
      }
    } else if (event is PointerUpEvent) {
      _released = true;
      resolve(GestureDisposition.accepted);
      if (_accepted && _pointer != null) _finish();
    } else if (event is PointerCancelEvent) {
      if (_lifted) onCancel();
      resolve(GestureDisposition.rejected);
      _reset();
    }
  }

  void _finish() {
    final lifted = _lifted;
    final point = _point;
    _reset();
    if (lifted) {
      onFinish(point);
    } else {
      onTap();
    }
  }

  void _reset() {
    final pointer = _pointer;
    if (pointer == null) return;
    _pointer = null;
    _charge?.cancel();
    _hold?.cancel();
    _accepted = _released = _wantsLift = _lifted = false;
    onRelease();
    stopTrackingPointer(pointer);
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer) return;
    _accepted = true;
    if (_wantsLift && !_lifted) _startDrag();
    if (_released) _finish();
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer != _pointer) return;
    if (_lifted) onCancel();
    _reset();
  }

  @override
  void dispose() {
    _charge?.cancel();
    _hold?.cancel();
    super.dispose();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'editor object';
}
