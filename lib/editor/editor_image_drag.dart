import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../design/editor_tokens.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import 'editor_document.dart';
import 'editor_image_block.dart';
import 'editor_text_style.dart';

typedef EditorImageDrop = ({
  int? gap,
  ImageBlock? group,
  EditorPhoto? swap,
  bool delete,
});

enum _DropStatus { teaching, move, merge, swap, delete, back }

class EditorImageDragRegion extends StatefulWidget {
  const EditorImageDragRegion({
    super.key,
    required this.child,
    required this.document,
    required this.image,
    required this.onDrop,
    required this.canMerge,
    required this.onLift,
    required this.onReturn,
    this.intrinsicSize,
    this.onDragChanged,
    this.topStatusLink,
    this.sourceScrollOffset,
    this.title = '',
  });

  final Widget child;
  final EditorDocument document;
  final ImageProvider? Function(EditorPhoto) image;
  final Size? Function(EditorPhoto)? intrinsicSize;
  final void Function(EditorBlock, EditorPhoto?, EditorImageDrop, double?)
  onDrop;
  final bool Function(ImageBlock, EditorPhoto?, ImageBlock) canMerge;
  final VoidCallback onLift;
  final void Function(EditorBlock, EditorPhoto?) onReturn;
  final ValueChanged<bool>? onDragChanged;
  final LayerLink? topStatusLink;
  final double Function()? sourceScrollOffset;
  final String title;

  @override
  State<EditorImageDragRegion> createState() => EditorImageDragRegionState();
}

class EditorImageDragRegionState extends State<EditorImageDragRegion>
    with TickerProviderStateMixin {
  final _area = GlobalKey();
  final _deleteArea = GlobalKey();
  final _overviewDocument = GlobalKey();
  final _portal = OverlayPortalController();
  final _drop = ValueNotifier<EditorImageDrop?>(null);
  final _pointer = ValueNotifier(Offset.zero);
  late final AnimationController _snap;
  late final AnimationController _overview;
  late final AnimationController _capsuleFade;
  late final Listenable _cardPosition;
  List<GlobalKey> _rows = [];
  Map<int, GlobalKey> _mediaRows = {};
  Map<EditorPhoto, GlobalKey> _memberCells = {};
  List<Rect> _rowBounds = [];
  EditorDocument? _dragDocument;
  EditorBlock? _source;
  EditorPhoto? _photo;
  Widget? _previewDocument;
  Widget? _previewThumbnail;
  Offset _liftPoint = Offset.zero;
  double _viewportTop = 0;
  Rect _liftBounds = Rect.zero;
  Rect _screen = Rect.zero;
  Rect _deleteZone = Rect.zero;
  Size _documentSize = Size.zero;
  double _fromY = 0;
  double _overviewY = 0;
  double _overviewScale = 1;
  bool _reduced = false;
  bool _didMove = false;
  bool _leftOrigin = false;
  bool _wantsLowCapsule = false;
  bool _lowCapsule = false;

  @override
  void initState() {
    super.initState();
    _snap = AnimationController.unbounded(vsync: this);
    _overview = AnimationController.unbounded(vsync: this);
    _cardPosition = Listenable.merge([_snap, _pointer]);
    _capsuleFade = AnimationController(
      vsync: this,
      duration: AppMotion.reducedFade,
    );
  }

  void start(
    EditorBlock source,
    EditorPhoto? photo,
    Offset point,
    Rect sourceBounds,
  ) {
    if (_source != null || !widget.document.blocks.contains(source)) return;
    final media = MediaQuery.of(context);
    final document = widget.document;
    _reduced = media.disableAnimations;
    _screen = Offset.zero & media.size;
    _deleteZone = Rect.fromLTWH(
      EditorDragTokens.deleteInset,
      _screen.bottom -
          media.viewPadding.bottom -
          EditorDragTokens.deleteBottom -
          EditorDragTokens.deleteHeight,
      _screen.width - 2 * EditorDragTokens.deleteInset,
      EditorDragTokens.deleteHeight,
    );
    _fromY = EditorTokens.insets.top - (widget.sourceScrollOffset?.call() ?? 0);
    _overviewY = _fromY;
    _overviewScale = 1;
    _snap.value = _reduced ? 1 : 0;
    _overview.value = 0;
    _pointer.value = _liftPoint = point;
    _capsuleFade.forward(from: 0);
    HapticFeedback.selectionClick();
    setState(() {
      _source = source;
      _photo = photo;
      _liftBounds = sourceBounds;
      _dragDocument = document;
      _rows = List.generate(document.blocks.length, (_) => GlobalKey());
      _mediaRows = {
        for (final (index, block) in document.blocks.indexed)
          if (block is ImageBlock) index: GlobalKey(),
      };
      _memberCells = {
        if (source is ImageBlock && photo != null)
          for (final member in source.photos) member: GlobalKey(),
      };
    });
    _portal.show();
    widget.onDragChanged?.call(true);
    widget.onLift();
    if (!_reduced) _spring(_snap, EditorDragTokens.snap);
    final rows = _rows;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_rows, rows)) return;
      _measureOverview();
      _retargetAfterFrame(rows);
    });
    _updateCapsule();
  }

  TickerFuture _spring(
    AnimationController controller,
    SpringDescription spring,
  ) => controller.animateWith(
    SpringSimulation(
      spring,
      0,
      1,
      0,
      snapToEnd: true,
      tolerance: const Tolerance(distance: .001, velocity: .01),
    ),
  );

  void _measureOverview() {
    final area = _bounds(_area);
    final preview = _overviewDocument.currentContext?.findRenderObject();
    if (area == null || preview is! RenderBox || !preview.hasSize) return;
    final blocks = _dragDocument!.blocks;
    final own = blocks.indexOf(_source!);
    _viewportTop = area.top;
    _documentSize = preview.size;
    _rowBounds = [for (final key in _rows) _bounds(key, preview)!];
    final available = _deleteZone.top - area.top;
    _overviewScale = ((available - EditorDragTokens.room) / preview.size.height)
        .clamp(
          EditorDragTokens.overviewMinScale,
          EditorDragTokens.overviewMaxScale,
        );
    final anchor =
        _bounds(_memberCells[_photo], preview) ??
        _bounds(_mediaRows[own], preview) ??
        _rowBounds[own];
    _fromY = _liftBounds.center.dy - area.top - anchor.center.dy;
    const top = EditorDragTokens.overviewInset;
    final bottom = available - top - preview.size.height * _overviewScale;
    final desired =
        _cardCenter(_liftPoint).dy -
        area.top -
        anchor.center.dy * _overviewScale;
    _overviewY = bottom < top ? top : desired.clamp(top, bottom);
    setState(() {});
    if (_reduced) {
      _overview.value = 1;
    } else {
      final rows = _rows;
      _spring(
        _overview,
        EditorDragTokens.overview,
      ).whenCompleteOrCancel(() => _retargetAfterFrame(rows));
    }
  }

  void _retargetAfterFrame(List<GlobalKey> rows) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_rows, rows) && _didMove) _updateTarget();
    });
  }

  void move(Offset point) {
    if (_source == null || point == _pointer.value) return;
    _pointer.value = point;
    if (!_didMove) setState(() => _didMove = true);
    _leftOrigin =
        _leftOrigin ||
        (point - _liftPoint).distance > EditorDragTokens.returnSlop;
    _updateTarget();
    _updateCapsule();
  }

  void finish(Offset point) {
    final source = _source;
    if (source == null) return;
    move(point);
    final member = _photo;
    final target = identical(_dragDocument, widget.document)
        ? _drop.value
        : null;
    final revealOffset = target == null ? null : _revealOffset(source, target);
    cancel();
    if (target != null) {
      widget.onDrop(source, member, target, revealOffset);
    } else if (widget.document.blocks.contains(source)) {
      widget.onReturn(source, member);
    }
  }

  double? _revealOffset(EditorBlock source, EditorImageDrop target) {
    if (target.delete || _rowBounds.isEmpty) return null;
    final blocks = _dragDocument!.blocks;
    final destination = target.gap ?? blocks.indexOf(target.group ?? source);
    final sourceIndex = blocks.indexOf(source);
    var y = destination == _rowBounds.length
        ? _rowBounds.last.bottom
        : _rowBounds[destination].top;
    if (sourceIndex < destination && _photo == null) {
      y -= _rowBounds[sourceIndex].height;
    }
    return y;
  }

  void cancel() {
    if (_source == null || !mounted) return;
    _portal.hide();
    _snap.stop();
    _overview.stop();
    _capsuleFade.stop();
    setState(() {
      _source = null;
      _photo = null;
      _drop.value = null;
      _dragDocument = null;
      _rows = [];
      _mediaRows = {};
      _memberCells = {};
      _rowBounds = [];
      _previewDocument = null;
      _previewThumbnail = null;
      _didMove = _leftOrigin = _lowCapsule = _wantsLowCapsule = false;
    });
    widget.onDragChanged?.call(false);
  }

  Rect? _bounds(GlobalKey? key, [RenderBox? ancestor]) {
    final box = key?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(ancestor),
      Offset.zero & box.size,
    );
  }

  Offset _cardCenter(Offset point) {
    final half = EditorDragTokens.cardSize / 2;
    const edge = EditorDragTokens.cardEdge;
    final left = math.min(_screen.center.dx, half.width + edge);
    return Offset(
      point.dx.clamp(left, _screen.right - left),
      math.max(
        _screen.top + half.height + edge,
        point.dy - EditorDragTokens.cardLift,
      ),
    );
  }

  double get _paintScale => 1 + (_overviewScale - 1) * _overview.value;

  double get _paintY => _fromY + (_overviewY - _fromY) * _overview.value;

  void _updateTarget() {
    final old = _drop.value;
    final next = _targetAt(_pointer.value);
    if (next == old) return;
    if ((next?.delete == true && old?.delete != true) ||
        (next?.group != null && !identical(next?.group, old?.group)) ||
        (next?.swap != null && !identical(next?.swap, old?.swap))) {
      HapticFeedback.lightImpact();
    }
    setState(() => _drop.value = next);
  }

  EditorImageDrop? _targetAt(Offset point) {
    final document = _dragDocument;
    final source = _source;
    if (!_leftOrigin ||
        (point - _liftPoint).distance <= EditorDragTokens.returnSlop ||
        source == null ||
        document == null ||
        !identical(document, widget.document)) {
      return null;
    }
    final center = _cardCenter(point);
    final blocks = document.blocks;
    final own = blocks.indexOf(source);
    final sourceBounds = _bounds(_mediaRows[own] ?? _rows[own]);
    if (_photo != null && sourceBounds?.contains(center) == true) {
      for (final entry in _memberCells.entries) {
        if (entry.key != _photo &&
            _bounds(entry.value)?.contains(center) == true) {
          return (gap: null, group: null, swap: entry.key, delete: false);
        }
      }
      return null;
    }
    final deleteZone = _bounds(_deleteArea) ?? _deleteZone;
    if (deleteZone.contains(center) ||
        (deleteZone.contains(point) &&
            point.dy >= deleteZone.top + EditorDragTokens.deleteFingerDepth)) {
      return (gap: null, group: null, swap: null, delete: true);
    }
    if (_rowBounds.isEmpty) return null;
    if (sourceBounds?.contains(center) == true) return null;
    if (source is ImageBlock) {
      for (final entry in _mediaRows.entries) {
        final target = blocks[entry.key] as ImageBlock;
        if (entry.key != own &&
            _bounds(entry.value)?.contains(center) == true &&
            widget.canMerge(source, _photo, target)) {
          return (gap: null, group: target, swap: null, delete: false);
        }
      }
    }
    // Map the open gap back to its position in the document. This also keeps
    // the gap open when the card follows the insertion line into it.
    var y = center.dy;
    final currentGap = _drop.value?.gap;
    if (!_reduced && currentGap != null) {
      final top = _gapY(currentGap);
      if (y >= top) {
        if (y <= top + EditorDragTokens.room) {
          return (gap: currentGap, group: null, swap: null, delete: false);
        }
        y -= EditorDragTokens.room;
      }
    }
    var closest = double.infinity;
    var gap = 0;
    for (var index = 0; index <= _rowBounds.length; index++) {
      final distance = (y - _gapY(index)).abs();
      if (distance < closest) {
        closest = distance;
        gap = index;
      }
    }
    if (_photo == null && (gap == own || gap == own + 1)) return null;
    return (gap: gap, group: null, swap: null, delete: false);
  }

  double _gapY(int index) {
    final origin = _viewportTop + _paintY;
    if (index == 0) {
      return origin +
          _rowBounds.first.top * _paintScale -
          EditorDragTokens.insertionHeight;
    }
    final previous = _rowBounds[index - 1].bottom;
    if (index == _rowBounds.length) {
      return origin + previous * _paintScale + EditorDragTokens.insertionHeight;
    }
    return origin + (previous + _rowBounds[index].top) / 2 * _paintScale;
  }

  void _updateCapsule() {
    final top =
        _cardCenter(_pointer.value).dy - EditorDragTokens.cardSize.height / 2;
    final low =
        top <
        (_wantsLowCapsule
            ? EditorDragTokens.capsuleHighThreshold
            : EditorDragTokens.capsuleLowThreshold);
    if (low == _wantsLowCapsule) return;
    _wantsLowCapsule = low;
    if (_lowCapsule == low) {
      _capsuleFade.forward();
      return;
    }
    _capsuleFade.reverse().whenCompleteOrCancel(() {
      if (!mounted || _source == null || _capsuleFade.value != 0) return;
      setState(() => _lowCapsule = _wantsLowCapsule);
      _capsuleFade.forward();
    });
  }

  @override
  void dispose() {
    _snap.dispose();
    _overview.dispose();
    _capsuleFade.dispose();
    _pointer.dispose();
    _drop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    return OverlayPortal(
      overlayLocation: OverlayChildLocation.rootOverlay,
      controller: _portal,
      overlayChildBuilder: (context) => _floatingFeedback(context, source!),
      child: Stack(
        key: _area,
        fit: StackFit.passthrough,
        children: [
          ExcludeSemantics(excluding: source != null, child: widget.child),
          if (source != null)
            Positioned.fill(
              child: AbsorbPointer(
                child: ClipRect(
                  child: ExcludeSemantics(
                    child: _bodyFeedback(context, source),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _bodyFeedback(BuildContext context, EditorBlock source) {
    final t = AppTokens.of(context);
    final deleting = _drop.value?.delete == true;
    final gap = _drop.value?.gap;
    return Stack(
      key: const ValueKey('image-drag-overview'),
      children: [
        Positioned.fill(
          left: EditorTokens.insets.left,
          right: EditorTokens.insets.right,
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: 0,
            maxHeight: double.infinity,
            child: AnimatedBuilder(
              animation: _overview,
              child: _previewDocument ??= _makePreview(
                source,
                t,
                _dragDocument!.blocks,
              ),
              builder: (context, child) => Transform.translate(
                offset: Offset(0, _paintY),
                child: Transform.scale(
                  scale: _paintScale,
                  alignment: Alignment.topCenter,
                  child: child,
                ),
              ),
            ),
          ),
        ),
        if (gap != null) _insertionLine(t, gap),
        Positioned(
          key: _deleteArea,
          left: EditorDragTokens.deleteInset,
          right: EditorDragTokens.deleteInset,
          bottom:
              MediaQuery.viewPaddingOf(context).bottom +
              EditorDragTokens.deleteBottom,
          height: EditorDragTokens.deleteHeight,
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: deleting ? t.red : t.surface),
            duration: AppMotion.reducedFade,
            builder: (context, color, child) => DecoratedBox(
              key: deleting ? const ValueKey('image-drag-delete-hot') : null,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(AppRadii.lg),
                boxShadow: t.shadowE2,
              ),
              child: child,
            ),
            child: Center(
              key: const ValueKey('image-drag-delete'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: deleting ? _onDanger(t) : t.red,
                  ),
                  Text(
                    '拖到这里删除',
                    style: AppType.footnote.copyWith(
                      color: deleting ? _onDanger(t) : t.red,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _insertionLine(AppTokens t, int gap) {
    final width = math.max(
      _documentSize.width * _overviewScale +
          EditorDragTokens.insertionDocumentExtra,
      EditorDragTokens.cardSize.width + EditorDragTokens.insertionCardExtra,
    );
    return Positioned(
      top: 0,
      left: (_screen.width - width) / 2,
      width: width,
      height: EditorDragTokens.insertionHeight,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(gap),
        tween: Tween(begin: _reduced ? 1 : 0, end: 1),
        duration: _reduced ? Duration.zero : EditorDragTokens.roomDuration,
        curve: AppMotion.curveOf(AppMotion.pop),
        child: DecoratedBox(
          key: const ValueKey('image-drag-insertion'),
          decoration: BoxDecoration(
            color: t.accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        builder: (context, room, child) => AnimatedBuilder(
          animation: _overview,
          child: child,
          builder: (context, child) => Transform.translate(
            offset: Offset(
              0,
              _gapY(gap) -
                  _viewportTop +
                  (_reduced ? 0 : EditorDragTokens.room * room / 2) -
                  EditorDragTokens.insertionHeight / 2,
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _floatingFeedback(BuildContext context, EditorBlock source) {
    final t = AppTokens.of(context);
    final media = MediaQuery.of(context);
    final status = _status;
    final capsule = FadeTransition(
      opacity: _capsuleFade,
      alwaysIncludeSemantics: true,
      child: Align(child: _statusCapsule(t, status)),
    );
    final link = widget.topStatusLink;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            width: EditorDragTokens.cardSize.width,
            height: EditorDragTokens.cardSize.height,
            child: ExcludeSemantics(child: _floatingCard(t, source, status)),
          ),
          Positioned(
            left: EditorDragTokens.capsuleSide,
            right: EditorDragTokens.capsuleSide,
            top: _lowCapsule
                ? null
                : link == null
                ? media.padding.top + 6
                : 0,
            bottom: _lowCapsule
                ? media.viewPadding.bottom + EditorDragTokens.capsuleBottom
                : null,
            child: !_lowCapsule && link != null
                ? CompositedTransformFollower(
                    link: link,
                    targetAnchor: Alignment.center,
                    followerAnchor: Alignment.center,
                    child: capsule,
                  )
                : capsule,
          ),
        ],
      ),
    );
  }

  _DropStatus get _status {
    final drop = _drop.value;
    if (drop?.delete == true) return _DropStatus.delete;
    if (drop?.group != null) return _DropStatus.merge;
    if (drop?.swap != null) return _DropStatus.swap;
    if (drop?.gap != null) return _DropStatus.move;
    return _didMove ? _DropStatus.back : _DropStatus.teaching;
  }

  Color _onDanger(AppTokens t) => t.isDark ? t.bg : Radix.whiteA12;

  Widget _statusCapsule(AppTokens t, _DropStatus status) {
    final text = switch (status) {
      _DropStatus.teaching =>
        _source is DividerBlock ? '拖到段落之间换位置' : '拖到段落之间换位置，拖到照片上合成组图',
      _DropStatus.move => '松手：移到这里',
      _DropStatus.merge =>
        '松手：合成组图，共 ${_drop.value!.group!.photos.length + (_photo == null ? (_source! as ImageBlock).photos.length : 1)} 张',
      _DropStatus.swap => '松手：交换位置',
      _DropStatus.delete => '松手：删除',
      _DropStatus.back => '松手：放回原处',
    };
    final (background, foreground) = switch (status) {
      _DropStatus.merge => (t.accent, t.isDark ? t.bg : t.onAccent),
      _DropStatus.delete => (t.red, _onDanger(t)),
      _ => (t.surface, t.text),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      label: text,
      excludeSemantics: true,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: background),
        duration: AppMotion.reducedFade,
        builder: (context, color, child) => DecoratedBox(
          key: const ValueKey('image-drag-status'),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(AppRadii.full),
            boxShadow: t.shadowE2,
          ),
          child: child,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Text(
            text,
            style: AppType.footnote.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }

  Widget _floatingCard(AppTokens t, EditorBlock source, _DropStatus status) {
    const cardSize = EditorDragTokens.cardSize;
    final thumbnail = _previewThumbnail ??= RepaintBoundary(
      child: _thumbnail(source, t),
    );
    return AnimatedBuilder(
      animation: _cardPosition,
      child: TweenAnimationBuilder<double>(
        tween: Tween(
          end: !_reduced && status == _DropStatus.merge
              ? EditorDragTokens.mergeCardScale
              : 1,
        ),
        duration: _reduced ? Duration.zero : EditorDragTokens.cardMergeDuration,
        curve: AppMotion.curveOf(AppMotion.pop),
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: status == _DropStatus.delete
            ? ColorFiltered(colorFilter: _deleteFilter, child: thumbnail)
            : thumbnail,
      ),
      builder: (context, child) {
        final target = _cardCenter(_pointer.value);
        final progress = _snap.value.clamp(0.0, 1.08);
        final settle = math.min(1.0, progress);
        final center = Offset.lerp(_liftBounds.center, target, progress)!;
        final startScale = source is DividerBlock
            ? 1.0
            : (_liftBounds.width / cardSize.width).clamp(.5, 2.4);
        return Transform.translate(
          offset: center - cardSize.center(Offset.zero),
          child: Transform.rotate(
            angle: _reduced ? 0 : EditorDragTokens.cardAngle * settle,
            child: Transform.scale(
              scale: _reduced ? 1 : startScale + (1 - startScale) * settle,
              child: child,
            ),
          ),
        );
      },
    );
  }

  static const _deleteFilter = ColorFilter.matrix([
    .181,
    .608,
    .061,
    0,
    0,
    .181,
    .608,
    .061,
    0,
    0,
    .181,
    .608,
    .061,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  Widget _thumbnail(EditorBlock source, AppTokens t) {
    final image = source is ImageBlock ? source : null;
    final photo = _photo ?? image?.photos.firstOrNull;
    final count = _photo == null ? image?.photos.length ?? 0 : 1;
    return SizedBox.expand(
      key: const ValueKey('image-drag-thumbnail'),
      child: photo == null
          ? Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: t.surface,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                  boxShadow: t.shadowE2,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Text(
                    '分隔线',
                    style: AppType.footnote.copyWith(
                      color: t.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(EditorObjectTokens.radius),
                boxShadow: t.shadowE2,
              ),
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(
                      EditorObjectTokens.radius,
                    ),
                    child: EditorPhotoPreview(
                      image: widget.image(photo),
                      crop: photo.crop,
                      fill: true,
                    ),
                  ),
                  if (count > 1)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: t.accent,
                          borderRadius: BorderRadius.circular(AppRadii.full),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          child: Text(
                            '$count',
                            style: AppType.caption.copyWith(
                              color: t.isDark ? t.bg : t.onAccent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _makePreview(
    EditorBlock source,
    AppTokens tokens,
    List<EditorBlock> blocks,
  ) {
    final numbers = editorListNumbers(blocks);
    return RepaintBoundary(
      key: _overviewDocument,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                widget.title,
                style: EditorTokens.title.copyWith(color: tokens.text),
              ),
            ),
          for (final (index, block) in blocks.indexed)
            _roomRow(index, switch (block) {
              ParagraphBlock() => _overviewParagraph(
                block,
                numbers[index],
                tokens,
              ),
              ImageBlock() => EditorImageView(
                block: block,
                source: widget.image,
                intrinsicSize: widget.intrinsicSize,
                items: const {},
                compact: true,
                mediaKey: _mediaRows[index],
                dimmed: identical(block, source) && _photo == null,
                dimmedPhoto: identical(block, source) ? _photo?.id : null,
                compactPhotoWrapper: identical(block, source) && _photo != null
                    ? (photo, child) => _swapTarget(photo, tokens, child)
                    : null,
                mediaWrapper: (child) => _mergeTarget(block, tokens, child),
              ),
              DividerBlock() => Divider(
                height: 44,
                thickness: 2,
                endIndent: 0,
                color: identical(source, block)
                    ? tokens.text3.withValues(alpha: .28)
                    : tokens.text3,
              ),
            }),
        ],
      ),
    );
  }

  Widget _roomRow(int index, Widget child) => KeyedSubtree(
    key: _rows[index],
    child: ValueListenableBuilder<EditorImageDrop?>(
      valueListenable: _drop,
      child: child,
      builder: (context, drop, child) => TweenAnimationBuilder<double>(
        tween: Tween(
          end: !_reduced && drop?.gap != null && index >= drop!.gap! ? 1 : 0,
        ),
        duration: _reduced ? Duration.zero : EditorDragTokens.roomDuration,
        curve: AppMotion.curveOf(AppMotion.pop),
        child: child,
        builder: (context, value, child) => AnimatedBuilder(
          animation: value == 0 ? kAlwaysDismissedAnimation : _overview,
          child: child,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, EditorDragTokens.room * value / _paintScale),
            child: child,
          ),
        ),
      ),
    ),
  );

  Widget _mergeTarget(ImageBlock block, AppTokens t, Widget child) =>
      ValueListenableBuilder<EditorImageDrop?>(
        valueListenable: _drop,
        child: child,
        builder: (context, drop, child) {
          final merging = identical(drop?.group, block);
          return TweenAnimationBuilder<double>(
            tween: Tween(end: merging ? 1 : 0),
            duration: _reduced
                ? AppMotion.reducedFade
                : EditorDragTokens.mergeDuration,
            curve: AppMotion.curveOf(AppMotion.pop),
            child: child,
            builder: (context, value, child) => AnimatedBuilder(
              animation: value == 0 ? kAlwaysDismissedAnimation : _overview,
              child: child,
              builder: (context, child) {
                final scale = _reduced
                    ? 1.0
                    : 1 + (EditorDragTokens.mergeScale - 1) * value;
                return Transform.scale(
                  scale: scale,
                  child: CustomPaint(
                    key: merging ? const ValueKey('image-drag-merge') : null,
                    foregroundPainter: value == 0
                        ? null
                        : _MergeOutline(
                            t.accent.withValues(alpha: value.clamp(0, 1)),
                            EditorDragTokens.mergeStroke /
                                (_paintScale * scale),
                          ),
                    child: child,
                  ),
                );
              },
            ),
          );
        },
      );

  Widget _swapTarget(EditorPhoto photo, AppTokens t, Widget child) => Stack(
    key: _memberCells[photo],
    children: [
      child,
      Positioned.fill(
        child: ValueListenableBuilder<EditorImageDrop?>(
          valueListenable: _drop,
          builder: (context, drop, child) {
            final swapping = drop?.swap == photo;
            return TweenAnimationBuilder<double>(
              tween: Tween(end: swapping ? 1 : 0),
              duration: AppMotion.reducedFade,
              builder: (context, opacity, child) => AnimatedBuilder(
                animation: opacity == 0 ? kAlwaysDismissedAnimation : _overview,
                builder: (context, child) => DecoratedBox(
                  key: swapping ? const ValueKey('image-drag-swap') : null,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      EditorObjectTokens.memberRadius,
                    ),
                    border: opacity == 0
                        ? null
                        : Border.all(
                            color: t.accent.withValues(alpha: opacity),
                            width: EditorDragTokens.swapStroke / _paintScale,
                          ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );

  Widget _overviewParagraph(ParagraphBlock paragraph, int number, AppTokens t) {
    final style = editorParagraphStyle(
      paragraph.type,
      EditorTokens.body.copyWith(color: t.text),
    );
    final children = <InlineSpan>[];
    if (paragraph.type.isList) {
      children.add(TextSpan(text: number == 0 ? '•  ' : '$number.  '));
    }
    var offset = 0;
    for (final span in paragraph.styles) {
      if (span.start > offset) {
        children.add(
          TextSpan(text: paragraph.text.substring(offset, span.start)),
        );
      }
      children.add(
        TextSpan(
          text: paragraph.text.substring(span.start, span.end),
          style: editorInlineTextStyle(span.style, style, t),
        ),
      );
      offset = span.end;
    }
    children.add(TextSpan(text: paragraph.text.substring(offset)));
    final quote = paragraph.type == ParagraphType.quote;
    return Padding(
      padding: EdgeInsets.only(bottom: editorParagraphBottom(paragraph.type)),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: quote ? t.fill : null,
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: Padding(
          padding: quote ? editorQuoteInsets : EdgeInsets.zero,
          child: Text.rich(
            TextSpan(children: children),
            style: style,
            textAlign: paragraph.alignment == ParagraphAlignment.center
                ? TextAlign.center
                : TextAlign.start,
          ),
        ),
      ),
    );
  }
}

class _MergeOutline extends CustomPainter {
  const _MergeOutline(this.color, this.width);

  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(width / 2),
        const Radius.circular(EditorObjectTokens.radius),
      ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
  }

  @override
  bool shouldRepaint(covariant _MergeOutline oldDelegate) =>
      color != oldDelegate.color || width != oldDelegate.width;
}
