import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart';

import '../design/content_element_tokens.dart';
import '../design/editor_tokens.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import 'block_editor.dart' show EditorDividerBuilder, EditorImageBuilder;
import 'editor_document.dart';
import 'editor_text_style.dart';
import 'formatting_edge_gestures.dart';
import 'formatting_session.dart';

part 'formatting_paragraph.dart';
part 'formatting_paint.dart';
part 'formatting_gesture.dart';

/// Lazy model-backed body that replaces the writing engine during formatting.
class FormattingSurface extends StatefulWidget {
  const FormattingSurface({
    super.key,
    required this.session,
    this.style = EditorTokens.body,
    this.minHeight = 0,
    this.enabled = true,
    this.imageBuilder,
    this.dividerBuilder,
    this.hideCaret = false,
    this.onParagraphTap,
    this.onEndTap,
    this.horizontalPadding = 0,
  });

  final FormattingSession session;
  final TextStyle style;
  final double minHeight;
  final bool enabled;
  final EditorImageBuilder? imageBuilder;
  final EditorDividerBuilder? dividerBuilder;
  final bool hideCaret;
  final VoidCallback? onParagraphTap;
  final VoidCallback? onEndTap;
  final double horizontalPadding;

  /// Painted grips can extend outside the paragraph's hit-test bounds.
  static Widget withGripTargets({
    required GlobalKey<State<FormattingSurface>> surfaceKey,
    required Widget child,
    bool enabled = true,
  }) {
    _FormattingSurfaceState? surface() =>
        surfaceKey.currentState as _FormattingSurfaceState?;
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        if (enabled)
          _SelectionGesture:
              GestureRecognizerFactoryWithHandlers<_SelectionGesture>(
                _SelectionGesture.new,
                (recognizer) {
                  recognizer.gripsOnly = true;
                  recognizer.hasGrip = (point) {
                    final state = surface();
                    return state != null &&
                        state.widget.enabled &&
                        state._drag == null &&
                        state._grip(point) != null;
                  };
                  recognizer.onStart = (origin, point, elapsed, mode) =>
                      surface()?._start(origin, point, elapsed, mode);
                  recognizer.onMove = (point, elapsed) =>
                      surface()?._move(point, elapsed);
                  recognizer.onEnd =
                      (point, elapsed, aim, {required cancelled}) => surface()
                          ?._end(point, elapsed, aim, cancelled: cancelled);
                },
              ),
      },
      child: child,
    );
  }

  @override
  State<FormattingSurface> createState() => _FormattingSurfaceState();
}

class _FormattingSurfaceState extends State<FormattingSurface>
    with TickerProviderStateMixin {
  final _paragraphs = <int, _FormattingParagraphState>{};
  final _edgeGestures = FormattingEdgeGestures();
  final _bodyStart = GlobalKey();
  OverlayEntry? _loupeEntry;
  late final _FormattingLoupe _loupe;
  late final Ticker _edgeTicker;
  ScrollPosition? _scroll;
  Rect? _viewport;
  _DragState? _drag;
  _EdgeScrollActivity? _edgeScroll;
  Timer? _firstDemo;
  bool _demoScheduled = false;
  bool _geometryPending = false;
  bool _reduced = false;
  bool _routeVisible = true;
  double _edgeDepth = 0;
  Duration _edgeElapsed = Duration.zero;

  FormattingSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _loupe = _FormattingLoupe(this);
    _edgeTicker = createTicker(_scrollEdge);
    session.addListener(_selectionChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _stopEdgeScroll();
      _scroll?.removeListener(_scheduleGeometry);
      _scroll = scroll;
      scroll?.addListener(_scheduleGeometry);
    }
    _selectionChanged();
  }

  void _selectionChanged() {
    _scheduleGeometry();
    if (_demoScheduled || !session.tutorial.ready) return;
    _demoScheduled = true;
    if (session.tutorial.selectionLearned) return;
    _firstDemo = Timer(FormattingTokens.firstSwipeDemo, () {
      if (!mounted ||
          session.selection != null ||
          !widget.enabled ||
          !_routeVisible ||
          !_caretIsVisible ||
          session.swipeDemoActive) {
        return;
      }
      if (session.tutorial.claimAutomaticDemo()) session.playSwipeDemo();
    });
  }

  bool get _caretIsVisible {
    final paragraph = _paragraphs[session.caret.index];
    if (paragraph?.box == null || !paragraph!.hasText) return false;
    final point = paragraph.boundary(
      session.caret.offset,
      affinity: session.caretAffinity,
    );
    return _viewport?.contains(point.globalCenter) ?? false;
  }

  void _scheduleGeometry() {
    if (_geometryPending || !mounted) return;
    _geometryPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _geometryPending = false;
      if (mounted) _updateGeometry();
    });
  }

  void _updateGeometry() {
    final paragraph = _paragraphs.values
        .where((p) => p.box != null)
        .firstOrNull;
    final box = paragraph?.box;
    final candidate = box == null ? null : RenderAbstractViewport.maybeOf(box);
    final viewport = candidate is RenderBox ? candidate as RenderBox : null;
    if (viewport == null || !viewport.attached || !viewport.hasSize) {
      _viewport = null;
      unawaited(_edgeGestures.clear());
      return;
    }
    final rect = viewport.localToGlobal(Offset.zero) & viewport.size;
    final first = _bodyStart.currentContext?.findRenderObject();
    final start = first is RenderBox
        ? first.localToGlobal(Offset.zero).dy
        : rect.top;
    final bodyTop = start.isFinite ? start : rect.top;
    _viewport = Rect.fromLTRB(
      rect.left,
      math.min(rect.bottom, math.max(bodyTop, rect.top)),
      rect.right,
      rect.bottom,
    );
    final selection = session.selection;
    final active = selection?.moving ?? session.caret;
    final activeParagraph = _paragraphs[active.index];
    final focus = activeParagraph?.box == null
        ? null
        : activeParagraph!.boundary(
            active.offset,
            affinity: selection == null
                ? session.caretAffinity
                : selection.edge == FormattingEdge.end
                ? TextAffinity.upstream
                : TextAffinity.downstream,
          );
    for (final p in _paragraphs.values) {
      p.motion.setVisible(
        _routeVisible &&
            p == _paragraphs[active.index] &&
            focus != null &&
            _viewport!.contains(focus.globalCenter),
      );
    }
    final center = focus?.globalCenter.dy;
    unawaited(
      _edgeGestures.update(
        _viewport!,
        widget.enabled && _routeVisible ? center : null,
      ),
    );
    final drag = _drag;
    if (drag != null && drag.moved && _edgeTicker.isActive) {
      _track(drag, drag.finger);
    }
  }

  @override
  void dispose() {
    _firstDemo?.cancel();
    session.removeListener(_selectionChanged);
    _scroll?.removeListener(_scheduleGeometry);
    _edgeTicker.dispose();
    final edgeScroll = _edgeScroll;
    if (edgeScroll != null) scheduleMicrotask(edgeScroll.stop);
    _removeLoupe();
    _loupe.dispose();
    unawaited(_edgeGestures.clear());
    super.dispose();
  }

  _Hit? _hit(Offset point, [_TextLine? sticky]) {
    if (sticky != null && sticky.paragraph.box != null) {
      final local = sticky.paragraph.box!.globalToLocal(point);
      if (local.dy >= sticky.top - FormattingTokens.lineStickiness &&
          local.dy <= sticky.bottom + FormattingTokens.lineStickiness) {
        return sticky.hit(local.dx);
      }
    }
    _TextLine? line;
    var nearest = double.infinity;
    for (final paragraph in _paragraphs.values) {
      final box = paragraph.box;
      if (box == null) continue;
      final local = box.globalToLocal(point);
      final distance = (local.dy - local.dy.clamp(0.0, box.size.height)).abs();
      if (distance >= nearest) continue;
      nearest = distance;
      line = paragraph.lineAt(local.dy);
    }
    return line?.hit(line.paragraph.box!.globalToLocal(point).dx);
  }

  _Grip? _grip(Offset point) {
    final selection = session.selection;
    if (selection == null) return null;
    _Grip? result;
    var distance = double.infinity;
    for (final edge in FormattingEdge.values) {
      final start = edge == FormattingEdge.start;
      final position = start ? selection.start : selection.end;
      final paragraph = _paragraphs[position.index];
      if (paragraph == null || paragraph.box == null) continue;
      final boundary = paragraph.boundary(
        position.offset,
        affinity: start ? TextAffinity.downstream : TextAffinity.upstream,
      );
      final local = paragraph.box!.globalToLocal(point);
      final dy = FormattingTokens.gripHeight;
      final reach = FormattingTokens.gripDotReach;
      final delta = (local.dx - boundary.x).abs();
      if (delta > FormattingTokens.gripWidth ||
          local.dy < boundary.line.top - (start ? reach : dy) ||
          local.dy > boundary.line.bottom + (start ? dy : reach)) {
        continue;
      }
      final score = (boundary.globalCenter - point).distance;
      if (score >= distance) continue;
      distance = score;
      result = (edge: edge, boundary: boundary);
    }
    return result;
  }

  void _start(
    Offset origin,
    Offset point,
    Duration elapsed,
    _GestureMode mode,
  ) {
    final grip = mode == _GestureMode.grab ? _grip(origin) : null;
    final hit = _hit(origin);
    if (hit == null) return;
    FormattingCharacter? anchor = hit.character;
    FormattingCharacter? focus = anchor;
    var offset = Offset.zero;
    var line = hit.line;
    final selection = session.selection;
    if (grip != null && selection != null) {
      final fixed = grip.edge == FormattingEdge.start
          ? selection.end
          : selection.start;
      final moved = grip.edge == FormattingEdge.start
          ? selection.start
          : selection.end;
      anchor = _characterAt(fixed, upstream: grip.edge == FormattingEdge.start);
      focus = _characterAt(moved, upstream: grip.edge == FormattingEdge.end);
      final boundary = grip.boundary;
      line = boundary.line;
      final inset = grip.edge == FormattingEdge.start ? .8 : -.8;
      offset = boundary.globalCenter + Offset(inset, 0) - origin;
    }
    if (anchor == null || focus == null) return;
    session.beginTextInteraction();
    final drag = _drag = _DragState(
      mode: mode,
      anchor: anchor,
      focus: focus,
      line: line,
      finger: point,
      offset: offset,
      preferredEdge: grip?.edge,
    );
    drag.record(Duration.zero, origin);
    if (mode == _GestureMode.hold) {
      drag.moved = true;
      session.track(anchor, focus);
      _showLoupe(drag);
      _updateEdge(point);
    } else if (mode == _GestureMode.swipe) {
      drag.moved = true;
      _move(point, elapsed);
    }
  }

  FormattingCharacter? _characterAt(
    FormattingPosition position, {
    required bool upstream,
  }) {
    final document = session.display.value;
    final block = document.blocks[position.index] as ParagraphBlock;
    if (block.text.isEmpty) return null;
    final offset = upstream ? position.offset - 1 : position.offset;
    var start = 0;
    for (final character in block.text.characters) {
      final end = start + character.length;
      if (offset < end) {
        return (
          index: position.index,
          range: TextRange(start: start, end: end),
        );
      }
      start = end;
    }
    return null;
  }

  void _move(Offset point, Duration elapsed) {
    final drag = _drag;
    if (drag == null) return;
    drag.moved = true;
    _track(drag, point);
    drag.record(elapsed, point);
    _updateEdge(point);
  }

  void _track(_DragState drag, Offset point) {
    drag.finger = point;
    final hit = _hit(point + drag.offset, drag.line);
    if (hit != null && hit.character != null) {
      drag.line = hit.line;
      drag.focus = hit.character!;
      session.track(drag.anchor, drag.focus, preferredEdge: drag.preferredEdge);
    }
    _showLoupe(drag);
  }

  void _showLoupe(_DragState drag) {
    final selection = session.selection;
    if (selection == null) return;
    final focus = selection.moving;
    final paragraph = _paragraphs[focus.index];
    if (paragraph == null || paragraph.box == null) return;
    final boundary = paragraph.boundary(
      focus.offset,
      affinity: selection.edge == FormattingEdge.end
          ? TextAffinity.upstream
          : TextAffinity.downstream,
    );
    final overlay = Overlay.of(context);
    final render = overlay.context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return;
    final finger = render.globalToLocal(drag.finger);
    final rowTop = render
        .globalToLocal(
          paragraph.box!.localToGlobal(Offset(0, boundary.line.top)),
        )
        .dy;
    final target = FormattingMagnifierGeometry.bounds(
      finger,
      render.size,
      lineTop: rowTop,
      safe: MediaQuery.viewPaddingOf(context),
    );
    _insertLoupe(overlay);
    _loupe.show(finger, target, boundary, reduced: _reduced);
  }

  void _end(
    Offset point,
    Duration elapsed,
    double aim, {
    required bool cancelled,
  }) {
    final drag = _drag;
    _drag = null;
    final scrollingAtEdge = _edgeDepth != 0 && drag?.autoScrolled == true;
    _stopEdgeScroll();
    _edgeDepth = 0;
    if (drag == null) return;
    if (!drag.moved) {
      if (!cancelled && elapsed < FormattingTokens.gripTap) _tap(point, aim);
      return;
    }
    if (!cancelled && !scrollingAtEdge) {
      final earlier = drag.samples.reversed
          .where(
            (sample) => elapsed - sample.time >= FormattingTokens.releaseWindow,
          )
          .firstOrNull;
      if (earlier != null &&
          earlier.focus != drag.focus &&
          (point - earlier.finger).distance < FormattingTokens.releaseSlop) {
        session.track(
          drag.anchor,
          earlier.focus,
          preferredEdge: drag.preferredEdge,
          haptic: false,
        );
      }
    }
    _loupe.hide();
    session.finishDrag(learned: !cancelled && drag.mode != _GestureMode.grab);
  }

  void _tap(Offset point, double aim) {
    if (widget.onEndTap case final onEndTap?) {
      final last = _paragraphs[session.display.value.blocks.length - 1];
      if (last?.box case final box?) {
        final y = box.globalToLocal(point + Offset(0, aim)).dy;
        if (y >= (last!.hasText ? box.size.height : 0)) {
          onEndTap();
          return;
        }
      }
    }
    final hit = _hit(point);
    if (hit == null) return;
    session.tap(
      hit.line.paragraph.widget.index,
      hit.caret,
      affinity: hit.affinity,
    );
    widget.onParagraphTap?.call();
  }

  void _updateEdge(Offset point) {
    final viewport = _viewport;
    if (viewport == null || _scroll == null) return;
    const zone = FormattingTokens.edgeZone;
    final previousDepth = _edgeDepth;
    _edgeDepth = point.dy < viewport.top + zone
        ? point.dy - viewport.top - zone
        : point.dy > viewport.bottom - zone
        ? point.dy - viewport.bottom + zone
        : 0;
    if (_edgeDepth.sign != previousDepth.sign) {
      _drag?.autoScrolled = false;
      _stopEdgeScroll();
    }
    final scroll = _scroll!;
    final canScroll =
        scroll.hasContentDimensions &&
        (_edgeDepth < 0
            ? scroll.pixels > scroll.minScrollExtent
            : _edgeDepth > 0 && scroll.pixels < scroll.maxScrollExtent);
    if (!canScroll) {
      _stopEdgeScroll();
    } else if (!_edgeTicker.isActive) {
      _edgeElapsed = Duration.zero;
      _edgeTicker.start();
    }
  }

  void _stopEdgeScroll() {
    _edgeTicker.stop();
    _edgeScroll?.stop();
    _edgeScroll = null;
  }

  void _scrollEdge(Duration elapsed) {
    final scroll = _scroll;
    final drag = _drag;
    if (scroll is! ScrollPositionWithSingleContext ||
        !scroll.hasContentDimensions ||
        drag == null) {
      _stopEdgeScroll();
      return;
    }
    final dt = ((elapsed - _edgeElapsed).inMicroseconds / 1e6).clamp(0.0, .032);
    _edgeElapsed = elapsed;
    final depth = (_edgeDepth.abs() / FormattingTokens.edgeZone).clamp(
      0.0,
      1.6,
    );
    final dwell =
        (elapsed.inMicroseconds / FormattingTokens.edgeRamp.inMicroseconds)
            .clamp(0.0, 1.0);
    final velocity = (80 + 640 * depth * depth) * (.55 + .9 * dwell);
    final target = (scroll.pixels + _edgeDepth.sign * velocity * dt).clamp(
      scroll.minScrollExtent,
      scroll.maxScrollExtent,
    );
    if (target != scroll.pixels) {
      final activity = _edgeScroll ??= _EdgeScrollActivity(scroll);
      if (!activity.active) {
        _stopEdgeScroll();
        return;
      }
      drag.autoScrolled = true;
      activity.delegate.setPixels(target);
    } else if (dt > 0) {
      _stopEdgeScroll();
    }
  }

  void _insertLoupe(OverlayState overlay) {
    if (_loupeEntry != null) return;
    final tokens = AppTokens.of(context);
    const size = FormattingMagnifierGeometry.size;
    _loupeEntry = OverlayEntry(
      builder: (_) => Positioned(
        top: 0,
        left: 0,
        width: size.width,
        height: size.height,
        child: IgnorePointer(
          key: const ValueKey('format-magnifier'),
          child: ExcludeSemantics(
            child: AnimatedBuilder(
              animation: _loupe,
              child: RepaintBoundary(
                child: CustomPaint(painter: _LoupePainter(_loupe, tokens)),
              ),
              builder: (_, child) => Transform.translate(
                offset: _loupe.center - size.center(Offset.zero),
                child: Transform.scale(
                  scale: _loupe.scale,
                  child: Opacity(opacity: _loupe.opacity, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_loupeEntry!);
  }

  void _removeLoupe() {
    _loupeEntry?.remove();
    _loupeEntry?.dispose();
    _loupeEntry = null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final style = widget.style;
    final base = DefaultTextStyle.of(
      context,
    ).style.merge(style.copyWith(color: style.color ?? tokens.text));
    return ValueListenableBuilder(
      valueListenable: session.display,
      builder: (context, document, _) {
        final numbers = editorListNumbers(document.blocks);
        return SliverList.builder(
          itemCount: document.blocks.length,
          itemBuilder: (context, index) {
            final block = document.blocks[index];
            final body = switch (block) {
              ParagraphBlock() => _paragraph(
                block,
                index,
                numbers[index],
                base,
                tokens,
                last: index == document.blocks.length - 1,
              ),
              DividerBlock() =>
                widget.dividerBuilder?.call(context, block, index) ??
                    Divider(height: 32, thickness: .5, color: tokens.separator),
              ImageBlock(:final caption) =>
                widget.imageBuilder?.call(context, block, index) ??
                    ListTile(
                      leading: const Icon(AppIcons.image),
                      title: const Text('图片'),
                      subtitle: caption == null ? null : Text(caption),
                    ),
            };
            if (block is! ParagraphBlock) {
              return Padding(
                key: index == 0 ? _bodyStart : null,
                padding: EdgeInsets.symmetric(
                  horizontal: widget.horizontalPadding,
                ),
                child: body,
              );
            }
            return _SelectionRegion(
              key: index == 0 ? _bodyStart : null,
              surface: this,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: document.blocks.length == 1 ? widget.minHeight : 0,
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  heightFactor: 1,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.horizontalPadding,
                    ),
                    child: body,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _paragraph(
    ParagraphBlock block,
    int index,
    int number,
    TextStyle base,
    AppTokens tokens, {
    required bool last,
  }) {
    final quote = block.type == ParagraphType.quote;
    return Padding(
      padding: EdgeInsets.only(
        bottom: last ? 0 : editorParagraphBottom(block.type),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: quote ? tokens.fill : null,
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: Padding(
          padding: quote ? editorQuoteInsets : EdgeInsets.zero,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (block.type.isList)
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: ContentElementTokens.listMarkerWidth,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text(
                      number == 0 ? '•' : '$number.',
                      style: base.copyWith(color: tokens.text2),
                    ),
                  ),
                ),
              Expanded(
                child: _FormattingParagraph(
                  key: ValueKey(index),
                  index: index,
                  block: block,
                  style: editorParagraphStyle(block.type, base),
                  surface: this,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormattingParagraph extends StatefulWidget {
  const _FormattingParagraph({
    super.key,
    required this.index,
    required this.block,
    required this.style,
    required this.surface,
  });

  final int index;
  final ParagraphBlock block;
  final TextStyle style;
  final _FormattingSurfaceState surface;

  @override
  State<_FormattingParagraph> createState() => _FormattingParagraphState();
}
