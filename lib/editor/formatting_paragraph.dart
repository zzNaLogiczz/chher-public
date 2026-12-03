part of 'formatting_surface.dart';

class _FormattingParagraphState extends State<_FormattingParagraph>
    with TickerProviderStateMixin {
  final text = TextPainter(textDirection: TextDirection.ltr);
  final _paintKey = GlobalKey();
  late final _ParagraphMotion motion;
  List<_TextLine>? _lines;
  ParagraphBlock? _laidOutBlock;
  TextStyle? _laidOutStyle;
  AppTokens? _tokens;
  double? _laidOutWidth;
  bool _hint = false;
  bool _reduced = false;

  FormattingSession get session => widget.surface.session;
  bool get hasText => widget.block.text.isNotEmpty;

  RenderBox? get box {
    final render = _paintKey.currentContext?.findRenderObject();
    if (render is! RenderBox ||
        !render.attached ||
        !render.hasSize ||
        !render.localToGlobal(Offset.zero).isFinite) {
      return null;
    }
    return render;
  }

  @override
  void initState() {
    super.initState();
    motion = _ParagraphMotion(this);
    widget.surface._paragraphs[widget.index] = this;
    session.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    final paragraphs = widget.surface._paragraphs;
    if (paragraphs[widget.index] == this) paragraphs.remove(widget.index);
    widget.surface._scheduleGeometry();
    session.removeListener(_sync);
    motion.dispose();
    text.dispose();
    super.dispose();
  }

  TextSpan _span(AppTokens tokens) {
    final block = widget.block;
    if (_hint) {
      return TextSpan(
        text: '从这里开始分享',
        style: widget.style.copyWith(color: tokens.text3),
      );
    }
    if (block.styles.isEmpty) {
      return TextSpan(text: block.text, style: widget.style);
    }
    var cursor = 0;
    final children = <TextSpan>[];
    for (final range in block.styles) {
      if (cursor < range.start) {
        children.add(TextSpan(text: block.text.substring(cursor, range.start)));
      }
      children.add(
        TextSpan(
          text: block.text.substring(range.start, range.end),
          style: editorInlineTextStyle(range.style, widget.style, tokens),
        ),
      );
      cursor = range.end;
    }
    if (cursor < block.text.length) {
      children.add(TextSpan(text: block.text.substring(cursor)));
    }
    return TextSpan(style: widget.style, children: children);
  }

  _TextLine lineAt(double y) {
    // SliverList may measure many paragraphs en route to a restored offset.
    // Only selection, the caret and hit testing need individual lines.
    final lines = _lines ??= [
      for (final metric in text.computeLineMetrics())
        _TextLine(
          this,
          metric.lineNumber,
          metric.left,
          metric.width,
          metric.baseline - metric.ascent,
          metric.baseline + metric.descent,
        ),
    ];
    if (lines.isEmpty) {
      lines.add(_TextLine(this, 0, _emptyX, 0, 0, text.preferredLineHeight));
    }
    var low = 0, high = lines.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (y <= (lines[mid].bottom + lines[mid + 1].top) / 2) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return lines[low];
  }

  _Boundary boundary(int offset, {required TextAffinity affinity}) {
    final position = TextPosition(offset: offset, affinity: affinity);
    final caret = text.getOffsetForCaret(position, Rect.zero);
    final line = lineAt(caret.dy + .1);
    return _Boundary(line, offset == 0 && !hasText ? _emptyX : caret.dx);
  }

  double get _emptyX =>
      widget.block.alignment == ParagraphAlignment.center ? text.width / 2 : 0;

  Map<int, Rect> bandRects(TextRange range) {
    final rows = <int, Rect>{};
    for (final box in text.getBoxesForSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end),
      boxHeightStyle: ui.BoxHeightStyle.max,
    )) {
      if (box.right <= box.left) continue;
      final line = lineAt((box.top + box.bottom) / 2);
      final rect = Rect.fromLTRB(box.left, line.top, box.right, line.bottom);
      rows.update(
        line.number,
        (previous) => previous.expandToInclude(rect),
        ifAbsent: () => rect,
      );
    }
    return rows;
  }

  void _sync({bool layoutChanged = false}) {
    if (_laidOutWidth == null) return;
    final index = widget.index;
    final selection = session.selection;
    final caret = session.caret;
    final showCaret =
        !widget.surface.widget.hideCaret &&
        selection == null &&
        caret.index == index;
    final origin = session.selectionOrigin;
    final range = session.highlightFor(index);
    motion.sync(
      range: range,
      starts: selection?.start.index == index
          ? boundary(selection!.start.offset, affinity: TextAffinity.downstream)
          : null,
      ends: selection?.end.index == index
          ? boundary(selection!.end.offset, affinity: TextAffinity.upstream)
          : null,
      caret: showCaret
          ? boundary(caret.offset, affinity: session.caretAffinity)
          : null,
      origin: origin?.index == index
          ? boundary(origin!.offset, affinity: TextAffinity.downstream)
          : null,
      originBefore: origin == null || origin.index < index,
      retracting: session.retracting,
      drag: session.isDragging,
      demo: session.swipeDemoActive && showCaret ? session.demoRevision : null,
      reduced: _reduced,
      layoutChanged: layoutChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final hint = !hasText && session.display.value.blocks.length == 1;
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final changed =
        _laidOutBlock != widget.block ||
        _laidOutStyle != widget.style ||
        _tokens != tokens ||
        _hint != hint ||
        text.textDirection != direction ||
        // Use the same equality direction as TextPainter's scaler setter.
        scaler != text.textScaler ||
        text.locale != locale;
    if (changed) {
      _laidOutWidth = null;
      _laidOutBlock = widget.block;
      _laidOutStyle = widget.style;
      _tokens = tokens;
      _hint = hint;
      text
        ..text = _span(tokens)
        ..textDirection = direction
        ..textScaler = scaler
        ..locale = locale
        ..textAlign = widget.block.alignment == ParagraphAlignment.center
            ? TextAlign.center
            : TextAlign.start;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final layoutChanged = _laidOutWidth != width;
        if (layoutChanged) {
          _laidOutWidth = width;
          text.layout(minWidth: width, maxWidth: width);
          _lines = null;
        }
        _sync(layoutChanged: layoutChanged);
        widget.surface._scheduleGeometry();
        return Semantics(
          label: hasText ? widget.block.text : '正文',
          onTap: !widget.surface.widget.enabled
              ? null
              : () {
                  session.tap(widget.index, 0);
                  widget.surface.widget.onParagraphTap?.call();
                },
          child: SizedBox(
            key: _paintKey,
            width: width,
            height: math.max(text.height, text.preferredLineHeight),
            child: Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(painter: _BandPainter(motion, tokens)),
                ),
                RepaintBoundary(
                  child: CustomPaint(
                    key: ValueKey('format-paragraph-${widget.index}'),
                    painter: _TextPainter(text),
                  ),
                ),
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _MarkerPainter(motion, tokens.accent),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TextLine {
  _TextLine(
    this.paragraph,
    this.number,
    this.left,
    this.width,
    this.top,
    this.bottom,
  );

  final _FormattingParagraphState paragraph;
  final int number;
  final double left, width, top, bottom;
  double get center => (top + bottom) / 2;

  _Hit hit(double x) {
    if (!paragraph.hasText) return _Hit(this, 0, null);
    final text = paragraph.text;
    final y = center;
    final direction = text.textDirection ?? TextDirection.ltr;
    final beyond = direction == TextDirection.ltr
        ? x >= left + width
        : x < left;
    final position = text.getPositionForOffset(Offset(x, y));
    if (width <= 0) return _Hit(this, position.offset, null, position.affinity);
    final closest = text.getClosestGlyphForOffset(
      Offset(
        x.clamp(left + .001, math.max(left + .001, left + width - .001)),
        y,
      ),
    );
    if (closest == null) {
      return _Hit(this, position.offset, null, position.affinity);
    }
    final range = closest.graphemeClusterCodeUnitRange;
    final character = (index: paragraph.widget.index, range: range);
    return _Hit(
      this,
      beyond ? range.end : range.start,
      character,
      beyond ? TextAffinity.upstream : TextAffinity.downstream,
    );
  }
}

class _Hit {
  const _Hit(
    this.line,
    this.caret,
    this.character, [
    this.affinity = TextAffinity.downstream,
  ]);
  final _TextLine line;
  final int caret;
  final FormattingCharacter? character;
  final TextAffinity affinity;
}

class _Boundary {
  const _Boundary(this.line, this.x);
  final _TextLine line;
  final double x;
  Offset get localCenter => Offset(x, line.center);
  Offset get globalCenter => line.paragraph.box!.localToGlobal(localCenter);
}
