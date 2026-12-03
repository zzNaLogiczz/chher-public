part of 'formatting_surface.dart';

/// One scroll activity spans the edge drag, including its per-frame updates.
class _EdgeScrollActivity extends ScrollActivity {
  _EdgeScrollActivity(ScrollPositionWithSingleContext position)
    : super(position) {
    position.beginActivity(this);
  }

  bool active = true;

  @override
  bool get shouldIgnorePointer => false;

  @override
  bool get isScrolling => true;

  @override
  double get velocity => 0;

  void stop() {
    if (active) delegate.goIdle();
  }

  @override
  void dispose() {
    active = false;
    super.dispose();
  }
}

enum _GestureMode { pending, swipe, hold, grab }

typedef _Grip = ({FormattingEdge edge, _Boundary boundary});
typedef _Sample = ({Duration time, Offset finger, FormattingCharacter focus});

class _DragState {
  _DragState({
    required this.mode,
    required this.anchor,
    required this.focus,
    required this.line,
    required this.finger,
    required this.offset,
    required this.preferredEdge,
  });

  final _GestureMode mode;
  final FormattingCharacter anchor;
  final Offset offset;
  final FormattingEdge? preferredEdge;
  FormattingCharacter focus;
  _TextLine line;
  Offset finger;
  bool moved = false;
  bool autoScrolled = false;
  final samples = <_Sample>[];

  void record(Duration time, Offset finger) {
    final threshold = time - FormattingTokens.releaseWindow;
    while (samples.length > 1 && samples[1].time <= threshold) {
      samples.removeAt(0);
    }
    if (samples.lastOrNull?.time == time && samples.length > 1) {
      samples.removeLast();
    }
    samples.add((time: time, finger: finger, focus: focus));
  }
}

class _SelectionRegion extends StatefulWidget {
  const _SelectionRegion({
    super.key,
    required this.surface,
    required this.child,
  });

  final _FormattingSurfaceState surface;
  final Widget child;

  @override
  State<_SelectionRegion> createState() => _SelectionRegionState();
}

class _SelectionRegionState extends State<_SelectionRegion>
    with AutomaticKeepAliveClientMixin {
  bool _tracking = false;
  @override
  bool get wantKeepAlive => _tracking;

  void _setTracking(bool value) {
    if (_tracking == value) return;
    _tracking = value;
    if (mounted) updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final surface = widget.surface;
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        if (surface.widget.enabled)
          _SelectionGesture:
              GestureRecognizerFactoryWithHandlers<_SelectionGesture>(
                _SelectionGesture.new,
                (recognizer) {
                  recognizer.hasCharacter = (point) =>
                      surface._hit(point)?.character != null;
                  recognizer.hasGrip = (point) => surface._grip(point) != null;
                  recognizer.onDown = surface.session.stopSwipeDemo;
                  recognizer.onTap = surface._tap;
                  recognizer.onStart = (origin, point, elapsed, mode) {
                    _setTracking(true);
                    surface._start(origin, point, elapsed, mode);
                  };
                  recognizer.onMove = surface._move;
                  recognizer.onEnd =
                      (point, elapsed, aim, {required cancelled}) {
                        surface._end(point, elapsed, aim, cancelled: cancelled);
                        _setTracking(false);
                      };
                },
              ),
      },
      child: widget.child,
    );
  }
}

/// A vertical-first gesture belongs to the Scrollable in the same arena.
class _SelectionGesture extends OneSequenceGestureRecognizer {
  bool gripsOnly = false;
  bool Function(Offset)? hasCharacter;
  bool Function(Offset)? hasGrip;
  VoidCallback? onDown;
  void Function(Offset point, double aim)? onTap;
  void Function(
    Offset origin,
    Offset point,
    Duration elapsed,
    _GestureMode mode,
  )?
  onStart;
  void Function(Offset point, Duration elapsed)? onMove;
  void Function(
    Offset point,
    Duration elapsed,
    double aim, {
    required bool cancelled,
  })?
  onEnd;

  int? _pointer;
  Timer? _hold;
  late Offset _origin;
  late Offset _last;
  late Duration _eventStart;
  late Duration _frameStart;
  late double _aim;
  bool _accepted = false;
  bool _moved = false;
  var _mode = _GestureMode.pending;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null &&
      event.buttons == kPrimaryButton &&
      (!gripsOnly || hasGrip?.call(event.position) == true) &&
      super.isPointerAllowed(event);

  Duration _elapsed(PointerEvent event) {
    final eventElapsed = event.timeStamp - _eventStart;
    final simulated =
        SchedulerBinding.instance.currentSystemFrameTimeStamp - _frameStart;
    return eventElapsed > simulated ? eventElapsed : simulated;
  }

  Offset _point(PointerEvent event) => event.position - Offset(0, _aim);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _eventStart = event.timeStamp;
    _frameStart = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final grabbing = hasGrip?.call(event.position) == true;
    _aim = !grabbing && event.kind == PointerDeviceKind.touch
        ? FormattingTokens.touchAim
        : 0;
    _origin = _last = _point(event);
    onDown?.call();
    if (grabbing) {
      // Resolve after all recognizers get pointer-down, then capture this end.
      _start(_GestureMode.grab, Duration.zero);
    } else if (hasCharacter?.call(_origin) == true) {
      _hold = Timer(
        AppMotion.longPress,
        () => _start(_GestureMode.hold, AppMotion.longPress),
      );
    }
  }

  void _start(_GestureMode mode, Duration elapsed) {
    _hold?.cancel();
    _mode = mode;
    resolve(GestureDisposition.accepted);
    if (_pointer != null) onStart?.call(_origin, _last, elapsed, mode);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    final elapsed = _elapsed(event);
    _last = _point(event);
    if (event is PointerMoveEvent) {
      final delta = _last - _origin;
      if (_mode == _GestureMode.pending) {
        if (delta.distance <= FormattingTokens.swipeSlop) return;
        if (delta.dx.abs() >=
                FormattingTokens.horizontalRatio * delta.dy.abs() &&
            hasCharacter?.call(_origin) == true) {
          _start(_GestureMode.swipe, elapsed);
        } else {
          resolve(GestureDisposition.rejected);
          _finish(elapsed, cancelled: true);
        }
        return;
      }
      if (_mode == _GestureMode.grab &&
          !_moved &&
          delta.distance <= FormattingTokens.gripSlop) {
        return;
      }
      _moved = true;
      onMove?.call(_last, elapsed);
    } else if (event is PointerUpEvent) {
      if (_mode == _GestureMode.pending) {
        resolve(GestureDisposition.accepted);
        if (_accepted) onTap?.call(_last, _aim);
      }
      _finish(elapsed, cancelled: false);
    } else if (event is PointerCancelEvent) {
      resolve(GestureDisposition.rejected);
      _finish(elapsed, cancelled: true);
    }
  }

  @override
  void acceptGesture(int pointer) => _accepted = pointer == _pointer;

  @override
  void rejectGesture(int pointer) {
    if (_pointer == pointer) _finish(Duration.zero, cancelled: true);
  }

  void _finish(Duration elapsed, {required bool cancelled}) {
    final pointer = _pointer;
    if (pointer == null) return;
    _pointer = null;
    _hold?.cancel();
    if (_mode != _GestureMode.pending) {
      onEnd?.call(_last, elapsed, _aim, cancelled: cancelled);
    }
    _mode = _GestureMode.pending;
    _accepted = _moved = false;
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    onEnd = null;
    _finish(Duration.zero, cancelled: true);
    super.dispose();
  }

  @override
  String get debugDescription => 'formatting character selection';
}
