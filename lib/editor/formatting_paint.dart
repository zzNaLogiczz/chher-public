part of 'formatting_surface.dart';

const _markerHalf = FormattingTokens.markerWidth / 2;

double _progress(Duration elapsed, Duration duration) =>
    (elapsed.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0);

double _lerp(double a, double b, double t) => a + (b - a) * t;

class _SpringAxis {
  _SpringAxis(this.value) : target = value;

  double value;
  double target;
  double velocity = 0;

  bool get isMoving => value != target || velocity != 0;

  void snap(double next) {
    value = target = next;
    velocity = 0;
  }

  bool tick(double dt, double stiffness) {
    if (!isMoving) return false;
    final rate = math.sqrt(stiffness);
    final error = value - target;
    final change = velocity + rate * error;
    final decay = math.exp(-rate * dt);
    value = target + (error + change * dt) * decay;
    velocity = (velocity - rate * change * dt) * decay;
    if ((value - target).abs() > .25 || velocity.abs() > 3) return true;
    snap(target);
    return false;
  }
}

class _BandRow {
  _BandRow(double origin)
    : left = _SpringAxis(origin),
      right = _SpringAxis(origin);
  final _SpringAxis left, right;
  late Rect target;
  bool removing = false;

  Rect get rect => Rect.fromLTRB(
    left.value,
    target.top,
    math.max(left.value, right.value),
    target.bottom,
  );
}

class _ParagraphMotion {
  _ParagraphMotion(this.paragraph);

  final _FormattingParagraphState paragraph;
  Ticker? _ticker;
  final bands = ValueNotifier(0);
  final marks = ValueNotifier(0);
  final rows = <int, _BandRow>{};
  TextRange? _range;
  _Boundary? starts, ends, _caret;
  Timer? _blinkTimer;
  Duration _clock = Duration.zero;
  Duration? _fading, _appearing, _sliding, _dotStart, _blinkStart, _demoStart;
  bool _reduced = false, _retracting = false, _drag = false, _visible = false;
  bool _blinkDown = false;
  double alpha = 1, dotScale = 1, caretAlpha = 1, caretX = 0, _caretFrom = 0;
  int? _demo;
  Rect? _demoRect;
  double demoProgress = 0, demoAlpha = 0;

  _Boundary? get caret => _caret;
  bool get dots => !_drag;
  Rect? get demoRect => _demoRect;
  bool get reduced => _reduced;

  void sync({
    required TextRange? range,
    required _Boundary? starts,
    required _Boundary? ends,
    required _Boundary? caret,
    required _Boundary? origin,
    required bool originBefore,
    required bool retracting,
    required bool drag,
    required int? demo,
    required bool reduced,
    required bool layoutChanged,
  }) {
    final motionChanged = reduced != _reduced;
    _reduced = reduced;
    _retracting = retracting;
    if (range != _range || layoutChanged || motionChanged) {
      _updateBands(range, origin, originBefore, layoutChanged);
      _range = range;
    }
    final gripChanged =
        !_sameBoundary(this.starts, starts) ||
        !_sameBoundary(this.ends, ends) ||
        _drag != drag;
    final wasVisible = this.starts != null || this.ends != null;
    final hasHandle = starts != null || ends != null;
    if (!reduced && hasHandle && !drag && (_drag || !wasVisible)) {
      dotScale = 0;
      _dotStart = _clock;
      _start();
    } else if (drag || reduced || !hasHandle) {
      _dotStart = null;
      dotScale = 1;
    }
    this.starts = starts;
    this.ends = ends;
    _drag = drag;
    final caretChanged =
        !_sameBoundary(_caret, caret) || layoutChanged || motionChanged;
    if (caretChanged) {
      if (caret != null && !reduced && _caret?.line == caret.line) {
        _caretFrom = caretX;
        _sliding = _clock;
        _start();
      } else {
        caretX = caret?.x ?? 0;
        _sliding = null;
      }
      _caret = caret;
      _resumeCaret();
    }
    if (_demo != demo || (layoutChanged && demo != null)) {
      _demo = demo;
      _demoStart = demo != null ? _clock : null;
      _demoRect = demo != null && caret != null ? _demoBounds(caret) : null;
      demoAlpha = 0;
      if (_demoRect != null) _start();
      bands.value++;
    }
    if (gripChanged || caretChanged) marks.value++;
  }

  bool _sameBoundary(_Boundary? a, _Boundary? b) =>
      a?.line == b?.line && a?.x == b?.x;

  void _updateBands(
    TextRange? range,
    _Boundary? origin,
    bool originBefore,
    bool layoutChanged,
  ) {
    if (range == null && !(_retracting && !_reduced)) {
      if (rows.isNotEmpty) {
        _fading = _clock;
        _appearing = null;
        _start();
      }
      return;
    }
    final targets = range == null ? <int, Rect>{} : paragraph.bandRects(range);
    final isNew = rows.isEmpty || _fading != null;
    if (_fading != null || layoutChanged) rows.clear();
    _fading = null;
    alpha = 1;
    if (_reduced && isNew && targets.isNotEmpty) {
      _appearing = _clock;
      alpha = 0;
      _start();
    }
    for (final entry in targets.entries) {
      final rect = entry.value;
      final fromLeft = origin == null
          ? originBefore
          : entry.key > origin.line.number;
      final from = origin?.line.number == entry.key
          ? origin!.x.clamp(rect.left, rect.right)
          : fromLeft
          ? rect.left
          : rect.right;
      final row = rows.putIfAbsent(entry.key, () => _BandRow(from));
      row
        ..target = rect
        ..removing = false;
      if (_reduced || layoutChanged) {
        row.left.snap(rect.left);
        row.right.snap(rect.right);
      } else {
        row.left.target = rect.left;
        row.right.target = rect.right;
        _start();
      }
    }
    for (final entry in rows.entries.toList()) {
      if (targets.containsKey(entry.key)) continue;
      final row = entry.value;
      if (_reduced || layoutChanged) {
        rows.remove(entry.key);
      } else {
        final fromLeft = origin == null
            ? originBefore
            : entry.key > origin.line.number;
        final target = _retracting || !fromLeft
            ? row.right.value
            : row.left.value;
        row.removing = true;
        row.left.target = row.right.target = target;
        _start();
      }
    }
    bands.value++;
  }

  Rect? _demoBounds(_Boundary caret) {
    final text = paragraph.widget.block.text;
    if (text.isEmpty || caret.line.width <= 0) return null;
    final line = caret.line;
    final from = line.hit(line.left + .01).character?.range.start;
    final to = line.hit(line.left + line.width - .01).character?.range.end;
    if (from == null || to == null || to <= from) return null;
    final sentence = sentenceRange(text, paragraph.session.caretOffset);
    final start = math.max(sentence.start, from);
    final end = math.min(sentence.end, to);
    final fallbackEnd =
        text.substring(from, to).characters.take(6).join().length + from;
    final range = end - start >= 3
        ? TextRange(start: start, end: end)
        : TextRange(start: from, end: fallbackEnd);
    return paragraph.bandRects(range)[line.number];
  }

  void setVisible(bool value) {
    if (value == _visible) return;
    _visible = value;
    _resumeCaret();
  }

  void _resumeCaret() {
    _blinkTimer?.cancel();
    _blinkStart = null;
    _blinkDown = true;
    caretAlpha = 1;
    if (_caret != null && _visible && !_reduced) {
      _blinkTimer = Timer(FormattingTokens.caretPause, _blink);
    }
  }

  void _blink() {
    _blinkStart = _clock;
    _start();
  }

  void _start() {
    final ticker = _ticker ??= paragraph.createTicker(_tick);
    if (ticker.isActive) return;
    final previous = _clock;
    // Preserve local time when a new ticker interval starts.
    _baseTime = previous;
    ticker.start();
  }

  Duration _baseTime = Duration.zero;

  void _tick(Duration elapsed) {
    final time = _baseTime + elapsed;
    final dt = (time - _clock).inMicroseconds / 1e6;
    _clock = time;
    var pending = false;
    if (rows.isNotEmpty) {
      final stiffness = _retracting
          ? FormattingTokens.retractStiffness
          : FormattingTokens.bandStiffness;
      var moving = false;
      for (final entry in rows.entries.toList()) {
        final row = entry.value;
        final left = row.left.tick(dt, stiffness);
        final right = row.right.tick(dt, stiffness);
        if (left || right) {
          moving = true;
        } else if (row.removing) {
          rows.remove(entry.key);
        }
      }
      if (_fading case final start?) {
        final p = _progress(
          time - start,
          _reduced ? AppMotion.reducedFade : FormattingTokens.bandFade,
        );
        alpha = 1 - p;
        if (p == 1) {
          rows.clear();
          _fading = null;
        } else {
          moving = true;
        }
      }
      if (_appearing case final start?) {
        alpha = _progress(time - start, AppMotion.reducedFade);
        if (alpha == 1) {
          _appearing = null;
        } else {
          moving = true;
        }
      }
      pending |= moving;
      bands.value++;
    }
    if (_sliding case final start?) {
      final p = _progress(time - start, FormattingTokens.caretSlide);
      caretX = _lerp(_caretFrom, _caret!.x, Curves.easeOut.transform(p));
      if (p == 1) _sliding = null;
      pending |= _sliding != null;
      marks.value++;
    }
    if (_dotStart case final start?) {
      final p = _progress(time - start, AppMotion.mediaFade);
      dotScale = Curves.easeOutBack.transform(p);
      if (p == 1) _dotStart = null;
      pending |= _dotStart != null;
      marks.value++;
    }
    if (_blinkStart case final start?) {
      final p = _progress(time - start, const Duration(milliseconds: 250));
      final tween = Curves.easeInOut.transform(p);
      caretAlpha = _blinkDown ? 1 - tween : tween;
      if (p == 1) {
        _blinkStart = null;
        _blinkDown = !_blinkDown;
        // The transition and steady state make up each half-cycle.
        _blinkTimer = Timer(
          FormattingTokens.caretBlink ~/ 2 - const Duration(milliseconds: 250),
          _blink,
        );
      }
      pending |= _blinkStart != null;
      marks.value++;
    }
    if (_demoStart case final start? when _demoRect != null) {
      final t = time - start;
      final fadeIn = _reduced
          ? AppMotion.reducedFade
          : FormattingTokens.swipeDemoIn;
      final fadeOut = _reduced
          ? AppMotion.reducedFade
          : FormattingTokens.swipeDemoOut;
      final outAt = FormattingTokens.swipeDemoDuration - fadeOut;
      demoProgress = _reduced
          ? 1
          : Curves.easeInOutCubic.transform(
              _progress(
                t - FormattingTokens.swipeDemoIn,
                FormattingTokens.swipeDemoTravel,
              ),
            );
      demoAlpha = _progress(t, fadeIn) * (1 - _progress(t - outAt, fadeOut));
      pending |= demoAlpha > 0 || t < fadeIn;
      bands.value++;
    }
    if (!pending) _ticker!.stop();
  }

  void dispose() {
    _blinkTimer?.cancel();
    _ticker?.dispose();
    bands.dispose();
    marks.dispose();
  }
}

class _BandPainter extends CustomPainter {
  _BandPainter(this.motion, this.tokens) : super(repaint: motion.bands);
  final _ParagraphMotion motion;
  final AppTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final base = tokens.isDark
        ? FormattingTokens.bandDarkAlpha
        : FormattingTokens.bandLightAlpha;
    final paint = Paint()
      ..color = tokens.accent.withValues(alpha: base * motion.alpha);
    for (final row in motion.rows.values) {
      if (row.rect.width <= .1) continue;
      _drawBand(canvas, row.rect, paint);
    }
    final demo = motion.demoRect;
    if (demo == null || motion.demoAlpha <= 0) return;
    final x = _lerp(demo.left, demo.right, motion.demoProgress);
    final opacity = motion.demoAlpha;
    _drawBand(
      canvas,
      Rect.fromLTRB(demo.left, demo.top, x, demo.bottom),
      Paint()
        ..color = tokens.accent.withValues(
          alpha: base * FormattingTokens.swipeDemoAlpha * opacity,
        ),
    );
    if (motion.reduced) return;
    final center = Offset(x, demo.center.dy + FormattingTokens.touchAim);
    final ink = tokens.text;
    const radius = FormattingTokens.swipeDemoDotRadius;
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = ink.withValues(alpha: .09 * opacity),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = ink.withValues(alpha: .20 * opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_BandPainter oldDelegate) => oldDelegate.tokens != tokens;
}

void _drawBand(Canvas canvas, Rect rect, Paint paint) {
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTRB(
        rect.left - FormattingTokens.bandInsets.left,
        rect.top - FormattingTokens.bandInsets.top,
        rect.right + FormattingTokens.bandInsets.right,
        rect.bottom + FormattingTokens.bandInsets.bottom,
      ),
      const Radius.circular(FormattingTokens.bandRadius),
    ),
    paint,
  );
}

class _MarkerPainter extends CustomPainter {
  _MarkerPainter(this.motion, this.accent) : super(repaint: motion.marks);
  final _ParagraphMotion motion;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (motion.caret case final caret?) {
      final line = caret.line;
      final x = motion.caretX;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            x - _markerHalf,
            line.top,
            x + _markerHalf,
            line.bottom,
          ),
          const Radius.circular(_markerHalf),
        ),
        Paint()..color = accent.withValues(alpha: motion.caretAlpha),
      );
    }
    final paint = Paint()..color = accent;
    if (motion.starts case final start?) _grip(canvas, start, paint, true);
    if (motion.ends case final end?) _grip(canvas, end, paint, false);
  }

  void _grip(Canvas canvas, _Boundary boundary, Paint paint, bool start) {
    final x = boundary.x;
    final top = boundary.line.top - FormattingTokens.markerExtraHeight / 2;
    final bottom =
        boundary.line.bottom + FormattingTokens.markerExtraHeight / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(x - _markerHalf, top, x + _markerHalf, bottom),
        const Radius.circular(_markerHalf),
      ),
      paint,
    );
    if (motion.dots && motion.dotScale > 0) {
      const radius = FormattingTokens.gripDotRadius;
      canvas.drawCircle(
        Offset(x, start ? top - radius + 1 : bottom + radius - 1),
        radius * motion.dotScale,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_MarkerPainter oldDelegate) =>
      oldDelegate.accent != accent;
}

class _TextPainter extends CustomPainter {
  _TextPainter(this.text);
  final TextPainter text;

  @override
  void paint(Canvas canvas, Size size) => text.paint(canvas, Offset.zero);

  @override
  bool shouldRepaint(_TextPainter oldDelegate) => true;
}

abstract final class FormattingMagnifierGeometry {
  static const size = FormattingTokens.loupeSize;
  static const radius = FormattingTokens.loupeRadius;
  static const scale = FormattingTokens.loupeScale;

  static Rect bounds(
    Offset finger,
    Size viewport, {
    required double lineTop,
    EdgeInsets safe = EdgeInsets.zero,
  }) {
    const side = FormattingTokens.loupeSide;
    final left = safe.left + side;
    final right = math.max(
      left,
      viewport.width - safe.right - size.width - side,
    );
    final bottom = math.min(
      lineTop - FormattingTokens.loupeRowGap,
      finger.dy - FormattingTokens.loupeFingerGap,
    );
    return Rect.fromLTWH(
      (finger.dx - size.width / 2).clamp(left, right),
      math.max(safe.top + FormattingTokens.loupeTop, bottom - size.height),
      size.width,
      size.height,
    );
  }

  static Offset paintOrigin(Offset focus) =>
      size.center(Offset.zero) - focus * scale;
}

class _FormattingLoupe extends ChangeNotifier {
  _FormattingLoupe(this.surface) {
    _ticker = surface.createTicker(_tick);
  }

  final _FormattingSurfaceState surface;
  late final Ticker _ticker;
  final _top = _SpringAxis(0);
  final rowCenter = _SpringAxis(0);
  _Boundary? boundary;
  Rect _target = Rect.zero;
  Offset _finger = Offset.zero;
  Offset _closeCenter = Offset.zero;
  double opacity = 0, _fromOpacity = 0, _fromScale = .55;
  double _progressValue = 0;
  bool _reduced = false, _shown = false;
  Duration _last = Duration.zero, _animationStart = Duration.zero;

  Offset get center {
    final rest = Offset(_target.center.dx, _top.value + _target.height / 2);
    if (_reduced) return rest;
    return _shown ? Offset.lerp(_finger, rest, _progressValue)! : _closeCenter;
  }

  double get scale =>
      _reduced ? 1 : _lerp(_fromScale, _shown ? 1 : .9, _progressValue);

  void show(
    Offset finger,
    Rect target,
    _Boundary focus, {
    required bool reduced,
  }) {
    final previous = boundary;
    final entering = previous == null;
    final changedParagraph = !identical(
      previous?.line.paragraph,
      focus.line.paragraph,
    );
    final changedLine = previous?.line != focus.line;
    _reduced = reduced;
    _finger = finger;
    _target = target;
    boundary = focus;
    if (entering || reduced || (!changedLine && _top.value == _top.target)) {
      _top.snap(target.top);
    }
    _top.target = target.top;
    if (changedParagraph || reduced) rowCenter.snap(focus.localCenter.dy);
    rowCenter.target = focus.localCenter.dy;
    if (!_shown) {
      _shown = true;
      _fromScale = .55;
      _beginFade();
    }
    if (_progressValue < 1 || _top.isMoving || rowCenter.isMoving) {
      _startTicker();
    }
    notifyListeners();
  }

  void hide() {
    if (!_shown) return;
    _closeCenter = center;
    _fromScale = scale;
    _shown = false;
    _beginFade();
    _startTicker();
  }

  void _beginFade() {
    _fromOpacity = opacity;
    _progressValue = 0;
    _animationStart = _last;
  }

  void _startTicker() {
    if (!_ticker.isActive) _ticker.start();
  }

  // Preserve the previous timestamp when a running spring is retargeted.
  Duration _base = Duration.zero;

  void _tick(Duration elapsed) {
    final now = _base + elapsed;
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    final duration = _reduced ? AppMotion.reducedFade : AppMotion.mediaFade;
    _progressValue = Curves.easeOut.transform(
      _progress(now - _animationStart, duration),
    );
    opacity = _lerp(_fromOpacity, _shown ? 1 : 0, _progressValue);
    final rowMoving = rowCenter.tick(dt, FormattingTokens.bandStiffness);
    final lensMoving = _top.tick(dt, FormattingTokens.bandStiffness);
    notifyListeners();
    if (!_shown && opacity <= 0) {
      boundary = null;
      _base = now;
      _ticker.stop();
      if (surface.mounted) surface._removeLoupe();
    } else if (_progressValue == 1 && !rowMoving && !lensMoving) {
      _base = now;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

class _LoupePainter extends CustomPainter {
  _LoupePainter(this.loupe, this.tokens) : super(repaint: loupe);

  final _FormattingLoupe loupe;
  final AppTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final boundary = loupe.boundary;
    if (boundary == null) return;
    final paragraph = boundary.line.paragraph;
    if (!paragraph.mounted) return;
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(FormattingMagnifierGeometry.radius),
    );
    final bg = tokens.isDark ? tokens.surface2 : tokens.bg;
    canvas.drawShadow(
      Path()..addRRect(shape),
      const Color(0x45000000),
      8,
      false,
    );
    canvas.drawRRect(shape, Paint()..color = bg);
    canvas.save();
    canvas.clipRRect(shape);
    final focus = Offset(boundary.x, loupe.rowCenter.value);
    final origin = FormattingMagnifierGeometry.paintOrigin(focus);
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(FormattingMagnifierGeometry.scale);
    final alpha = tokens.isDark
        ? FormattingTokens.bandDarkAlpha
        : FormattingTokens.bandLightAlpha;
    for (final row in paragraph.motion.rows.values) {
      if (row.rect.width > .1) {
        _drawBand(
          canvas,
          row.rect,
          Paint()..color = tokens.accent.withValues(alpha: alpha),
        );
      }
    }
    paragraph.text.paint(canvas, Offset.zero);
    canvas.restore();
    canvas.drawRRect(
      shape,
      Paint()
        ..color = tokens.separator
        ..strokeWidth = .5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_LoupePainter oldDelegate) => oldDelegate.tokens != tokens;
}
