import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/display_time.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import 'thread_search.dart';

enum ThreadSearchSheetHeight { input, half, mini }

/// The real IME inset. The thread reader strips viewInsets so its list stays
/// anchored while a keyboard opens; the search sheet still needs the height.
class SearchKeyboardInset extends InheritedWidget {
  final double bottom;

  const SearchKeyboardInset({
    super.key,
    required this.bottom,
    required super.child,
  });

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SearchKeyboardInset>()
          ?.bottom ??
      MediaQuery.viewInsetsOf(context).bottom;

  @override
  bool updateShouldNotify(SearchKeyboardInset oldWidget) =>
      oldWidget.bottom != bottom;
}

/// Spec 3B「半屏抽屉」: numbers are for an 844pt-high screen and scale with it.
abstract final class ThreadSearchSheetMetrics {
  static const designHeight = 844.0;
  static const inputHeight = 560.0;
  static const halfHeight = 430.0;
  static const handle = 22.0;
  static const stepper = 52.0;
  static const field = 50.0; // 2 + 42 + 6
  static const header = 40.0;
  static const overshoot = 48.0;

  static double full(double screen) => screen * inputHeight / designHeight;
  static double half(double screen) => screen * halfHeight / designHeight;
  static double mini(double safeBottom) =>
      handle + stepper + math.max(safeBottom, 16) + 20;
}

class ThreadSearchSheet extends StatefulWidget {
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final VoidCallback onDismiss;
  final ThreadSearchProgress progress;
  final List<ThreadSearchHit> hits;
  final int selected;
  final int? positionFloor;
  final ValueChanged<int> onSelect;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onRetry;
  final ThreadSearchSheetHeight height;
  final ValueChanged<ThreadSearchSheetHeight>? onHeightChanged;

  /// False slides the sheet away; [onClosed] fires once it is out of sight.
  final bool open;
  final VoidCallback? onClosed;

  /// Highest floor already read, for「已搜完全部 N 楼」.
  final int? lastFloor;

  /// Floors on a full page, for「正在搜 a–b 楼」; 0 when unknown.
  final int floorsPerPage;

  const ThreadSearchSheet({
    super.key,
    required this.query,
    required this.onChanged,
    required this.onSubmit,
    required this.onDismiss,
    required this.progress,
    required this.hits,
    required this.selected,
    required this.height,
    this.onHeightChanged,
    this.positionFloor,
    required this.onSelect,
    required this.onPrevious,
    required this.onNext,
    required this.onRetry,
    this.open = true,
    this.onClosed,
    this.lastFloor,
    this.floorsPerPage = 0,
  });

  bool get hasFloorJump =>
      hits.isNotEmpty && hits.first.kind == ThreadSearchHitKind.floorJump;
  int get textHitCount => hits.length - (hasFloorJump ? 1 : 0);
  bool get canSelect =>
      selected >= 0 &&
      selected < hits.length &&
      hits[selected].kind != ThreadSearchHitKind.floorJump;
  bool get hasPreviousSelected =>
      canSelect && selected > (hasFloorJump ? 1 : 0);
  bool get hasNextSelected => canSelect && selected < hits.length - 1;

  @override
  State<ThreadSearchSheet> createState() => _ThreadSearchSheetState();
}

typedef _Entry = ({String key, int hit, bool marker});

class _ThreadSearchSheetState extends State<ThreadSearchSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query,
  );
  final _focusNode = FocusNode();
  final _listScroll = ScrollController();
  final _afterKey = GlobalKey();
  final _rowKeys = <String, GlobalKey>{};
  String? _anchorKey;
  String _anchorTerms = '';

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_focusChanged);
    if (widget.open && widget.height == .input) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.open) _focusNode.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(ThreadSearchSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text && oldWidget.query != widget.query) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
    if (!widget.open) {
      _focusNode.unfocus();
    } else if (widget.height != oldWidget.height || !oldWidget.open) {
      if (widget.height == .input) {
        _focusNode.requestFocus();
      } else {
        _focusNode.unfocus();
      }
    }
    if (widget.selected != oldWidget.selected && widget.selected >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelected());
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_focusChanged)
      ..dispose();
    _controller.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (_focusNode.hasFocus && widget.open && widget.height != .input) {
      widget.onHeightChanged?.call(.input);
    }
  }

  void _setHeight(ThreadSearchSheetHeight height) {
    if (!widget.canSelect && height == .mini) height = .half;
    if (height != widget.height) widget.onHeightChanged?.call(height);
  }

  void _handleTap() => _setHeight(
    widget.height == .mini
        ? .half
        : widget.canSelect
        ? .mini
        : .half,
  );

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -200) {
      _setHeight(widget.height == .mini ? .half : .input);
    } else if (velocity > 200) {
      switch (widget.height) {
        case .input:
          _setHeight(.half);
        case .half:
          if (widget.canSelect) {
            _setHeight(.mini);
          } else {
            widget.onDismiss();
          }
        case .mini:
          break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final screen = MediaQuery.sizeOf(context).height;
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final keyboard = SearchKeyboardInset.of(context);
    final full = ThreadSearchSheetMetrics.full(screen);
    final half = ThreadSearchSheetMetrics.half(screen);
    final mini = ThreadSearchSheetMetrics.mini(safeBottom);
    final compact = widget.height == .mini;
    final visible = switch (widget.height) {
      .input => full,
      .half => half,
      .mini => mini,
    };
    final target = widget.open ? full - visible : full * 1.04;
    final chrome =
        ThreadSearchSheetMetrics.handle +
        (widget.canSelect ? ThreadSearchSheetMetrics.stepper : 0) +
        ThreadSearchSheetMetrics.field;
    final covered = widget.height == .input
        ? math.max(keyboard, safeBottom)
        : safeBottom;
    final listHeight = math.max(0.0, visible - chrome - covered);
    final sheet = RepaintBoundary(
      child: SizedBox(
        height: full + ThreadSearchSheetMetrics.overshoot,
        child: DecoratedBox(
          key: const ValueKey('thread-search-surface'),
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                offset: Offset(0, -12),
                blurRadius: 40,
                spreadRadius: -20,
              ),
              BoxShadow(color: Color(0x08000000), offset: Offset(0, -1)),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _handle(t),
                if (widget.canSelect) _stepper(t),
                _Fade(visible: !compact, reduced: reduced, child: _field(t)),
                _Fade(
                  visible: !compact,
                  reduced: reduced,
                  child: SizedBox(height: listHeight, child: _results(t)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return IgnorePointer(
      ignoring: !widget.open,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: reduced ? target : full * 1.04, end: target),
        duration: reduced ? Duration.zero : AppMotion.sheetDuration,
        curve: AppMotion.sheetCurve,
        onEnd: () {
          if (widget.open) return;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !widget.open) widget.onClosed?.call();
          });
        },
        child: sheet,
        builder: (context, dy, child) => Transform.translate(
          offset: Offset(0, dy + ThreadSearchSheetMetrics.overshoot),
          child: child,
        ),
      ),
    );
  }

  Widget _handle(AppTokens t) => GestureDetector(
    key: const ValueKey('thread-search-handle'),
    behavior: HitTestBehavior.opaque,
    onTap: _handleTap,
    onVerticalDragEnd: _handleDragEnd,
    child: SizedBox(
      height: ThreadSearchSheetMetrics.handle,
      child: Center(
        child: Container(
          width: 36,
          height: 5,
          decoration: BoxDecoration(
            color: t.fill2,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      ),
    ),
  );

  Widget _stepper(AppTokens t) {
    final hit = widget.hits[widget.selected];
    final ordinal = widget.selected - (widget.hasFloorJump ? 1 : 0) + 1;
    const figures = [FontFeature.tabularFigures()];
    return SizedBox(
      key: const ValueKey('thread-search-stepper'),
      height: ThreadSearchSheetMetrics.stepper,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 10, 0),
        child: Row(
          children: [
            Text(
              '$ordinal / ${widget.textHitCount}',
              style: AppType.subhead.copyWith(
                color: t.text,
                fontWeight: FontWeight.w600,
                height: 1.2,
                fontFeatures: figures,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              hit.floor == 1 ? '主楼' : '#${hit.floor}',
              style: AppType.subhead.copyWith(
                color: t.text3,
                height: 1.2,
                fontFeatures: figures,
              ),
            ),
            const Spacer(),
            _round(
              t,
              AppIcons.up,
              '上一处',
              widget.hasPreviousSelected,
              widget.onPrevious,
            ),
            const SizedBox(width: 8),
            _round(
              t,
              AppIcons.down,
              '下一处',
              widget.hasNextSelected,
              widget.onNext,
            ),
          ],
        ),
      ),
    );
  }

  Widget _round(
    AppTokens t,
    IconData icon,
    String label,
    bool enabled,
    VoidCallback action,
  ) => Semantics(
    button: true,
    enabled: enabled,
    label: label,
    child: Opacity(
      opacity: enabled ? 1 : .38,
      child: Material(
        color: t.fill3,
        shape: const CircleBorder(),
        child: InkWell(
          key: ValueKey(
            'thread-search-${label == '上一处' ? 'previous' : 'next'}',
          ),
          customBorder: const CircleBorder(),
          onTap: enabled ? action : null,
          child: SizedBox.square(
            dimension: 44,
            child: Icon(icon, size: 20, color: t.text),
          ),
        ),
      ),
    ),
  );

  Widget _field(AppTokens t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 8, 6),
    child: Row(
      children: [
        Expanded(
          child: Container(
            key: const ValueKey('thread-search-field'),
            height: 42,
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
            decoration: BoxDecoration(
              color: t.fill3,
              borderRadius: BorderRadius.circular(21),
            ),
            child: Row(
              children: [
                Icon(AppIcons.search, size: 18, color: t.text3),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    onChanged: widget.onChanged,
                    onSubmitted: (_) {
                      _focusNode.unfocus();
                      _setHeight(.half);
                      widget.onSubmit();
                    },
                    textInputAction: TextInputAction.search,
                    cursorColor: t.accent,
                    style: AppType.callout.copyWith(color: t.text, height: 1.3),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: '搜索本帖',
                      hintStyle: AppType.callout.copyWith(
                        color: t.text3,
                        height: 1.3,
                      ),
                    ),
                  ),
                ),
                if (widget.query.isNotEmpty)
                  Semantics(
                    button: true,
                    label: '清除',
                    child: GestureDetector(
                      key: const ValueKey('thread-search-clear'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _controller.clear();
                        widget.onChanged('');
                        _focusNode.requestFocus();
                      },
                      child: SizedBox.square(
                        dimension: 30,
                        child: Icon(AppIcons.close, size: 18, color: t.text3),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Semantics(
          button: true,
          child: GestureDetector(
            key: const ValueKey('thread-search-cancel'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onDismiss,
            child: SizedBox(
              height: 42,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Center(
                  child: Text(
                    '取消',
                    style: AppType.callout.copyWith(color: t.text, height: 1.2),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  List<String> get _terms => searchTerms(widget.query);

  Widget _results(AppTokens t) {
    final terms = _terms;
    if (terms.isEmpty && !widget.hasFloorJump) return const SizedBox.shrink();
    final scanning = widget.progress.state == ThreadSearchScanState.scanning;
    final textHits = widget.textHitCount;
    final left = textHits > 0
        ? '找到 $textHits 处'
        : widget.hasFloorJump
        ? ''
        : scanning
        ? '还没找到'
        : '没有找到';
    final header = Container(
      height: ThreadSearchSheetMetrics.header,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      color: t.surface,
      child: Row(
        children: [
          Text(
            left,
            style: AppType.filter.copyWith(
              color: t.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: _status(t)),
        ],
      ),
    );
    final entries = _entries();
    final Widget body;
    if (entries.isEmpty) {
      body = _empty(t, scanning);
    } else {
      final anchor = _anchorIndex(entries, terms.join(' '));
      body = NotificationListener<ScrollStartNotification>(
        onNotification: (notification) {
          if (notification.dragDetails != null) {
            _focusNode.unfocus();
            _setHeight(.half);
          }
          return false;
        },
        child: CustomScrollView(
          controller: _listScroll,
          center: _afterKey,
          slivers: [
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => _entry(t, entries[anchor - 1 - index]),
                childCount: anchor,
              ),
            ),
            SliverPadding(
              key: _afterKey,
              padding: const EdgeInsets.only(bottom: 12),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _entry(t, entries[anchor + index]),
                  childCount: entries.length - anchor,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(child: ClipRect(child: body)),
      ],
    );
  }

  Widget _status(AppTokens t) {
    final progress = widget.progress;
    final style = AppType.footnote.copyWith(
      color: t.text3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    String? range(int? page) {
      final per = widget.floorsPerPage;
      if (page == null || per <= 0) return null;
      return '${(page - 1) * per + 1}–${page * per}';
    }

    switch (progress.state) {
      case ThreadSearchScanState.scanning:
        final floors = range(progress.currentPage ?? progress.nextPage);
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: t.text3,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                floors == null ? '正在往后找' : '正在搜 $floors 楼',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        );
      case ThreadSearchScanState.failed:
        final floors = range(progress.failedPage);
        return GestureDetector(
          key: const ValueKey('thread-search-retry'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onRetry,
          child: Text(
            floors == null
                ? (progress.statusLabel ?? '没读到 · 点此重试')
                : '第 $floors 楼没读到 · 点此重试',
            textAlign: TextAlign.end,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: t.accent),
          ),
        );
      case ThreadSearchScanState.complete:
      case ThreadSearchScanState.idle:
        final last = math.max(progress.lastFloor ?? 0, widget.lastFloor ?? 0);
        return Text(
          last > 0 ? '已搜完全部 $last 楼' : '已搜完全部楼层',
          textAlign: TextAlign.end,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
    }
  }

  Widget _empty(AppTokens t, bool scanning) {
    final query = widget.query.trim();
    final word = TextSpan(
      text: query,
      style: TextStyle(color: t.text2, fontWeight: FontWeight.w600),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 36, 24, 10),
      child: Text.rich(
        TextSpan(
          children: scanning
              ? [
                  const TextSpan(text: '已搜过的楼里没有「'),
                  word,
                  const TextSpan(text: '」\n正在往后找'),
                ]
              : [
                  const TextSpan(text: '整帖都没有「'),
                  word,
                  const TextSpan(text: '」'),
                ],
        ),
        textAlign: TextAlign.center,
        style: AppType.filter.copyWith(
          color: t.text3,
          fontWeight: FontWeight.w400,
          height: 1.7,
        ),
      ),
    );
  }

  /// Floor jump first, then hits in floor order with「当前位置」before the
  /// first hit past the reader's position (or after the last hit).
  List<_Entry> _entries() {
    final hits = widget.hits;
    final out = <_Entry>[];
    var start = 0;
    if (widget.hasFloorJump) {
      out.add((key: 'jump-${hits.first.pid}', hit: 0, marker: false));
      start = 1;
    }
    if (hits.length == start) return out;
    final position = widget.positionFloor;
    var marked = position == null;
    final seen = <String, int>{};
    for (var i = start; i < hits.length; i++) {
      if (!marked && hits[i].floor > position!) {
        out.add((key: 'marker', hit: -1, marker: true));
        marked = true;
      }
      final base = _hitKey(hits[i]);
      final repeat = seen.update(base, (count) => count + 1, ifAbsent: () => 0);
      out.add((
        key: repeat == 0 ? base : '$base#$repeat',
        hit: i,
        marker: false,
      ));
    }
    if (!marked) out.add((key: 'marker', hit: -1, marker: true));
    return out;
  }

  String _hitKey(ThreadSearchHit hit) =>
      '${hit.kind.name}-${hit.pid}-${hit.commentIndex}';

  /// The row that lands right under the header when results first show:
  /// the hit just above「当前位置」. It stays the scroll anchor while the
  /// scan adds rows, so the list never jumps under the reader's finger.
  int _anchorIndex(List<_Entry> entries, String terms) {
    int fresh() {
      if (widget.hasFloorJump) return 0;
      final marker = entries.indexWhere((entry) => entry.marker);
      if (marker < 0) return 0;
      return marker > 0 && !entries[marker - 1].marker ? marker - 1 : marker;
    }

    if (terms != _anchorTerms || _anchorKey == null) {
      final index = fresh();
      _anchorTerms = terms;
      _anchorKey = entries[index].key;
      WidgetsBinding.instance.addPostFrameCallback((_) => _settleAnchor());
      return index;
    }
    final kept = entries.indexWhere((entry) => entry.key == _anchorKey);
    if (kept >= 0) return kept;
    final index = fresh();
    _anchorKey = entries[index].key;
    return index;
  }

  /// Like a browser clamping scrollTop: when the rows from the anchor down
  /// don't fill the list, pull earlier rows in instead of leaving a gap.
  void _settleAnchor() {
    if (!mounted || !_listScroll.hasClients) return;
    final position = _listScroll.position;
    final after =
        (_afterKey.currentContext?.findRenderObject() as RenderSliver?)
            ?.geometry
            ?.scrollExtent;
    var target = 0.0;
    if (after != null) {
      target = math.max(
        position.minScrollExtent,
        math.min(0.0, after - position.viewportDimension),
      );
    }
    // One jump only: a second one in the same callback would ask semantics
    // about a viewport the first jump already marked for layout.
    if (position.pixels != target) position.jumpTo(target);
  }

  void _revealSelected() {
    if (!mounted ||
        widget.selected < 0 ||
        widget.selected >= widget.hits.length) {
      return;
    }
    final key = _rowKeys[_hitKey(widget.hits[widget.selected])];
    final box = key?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_listScroll.hasClients) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final top = viewport.getOffsetToReveal(box, 0).offset;
    final bottom = viewport.getOffsetToReveal(box, 1).offset;
    final pixels = _listScroll.position.pixels;
    final target = pixels > top
        ? top
        : pixels < bottom
        ? bottom
        : null;
    if (target == null) return;
    _listScroll.animateTo(
      target.clamp(
        _listScroll.position.minScrollExtent,
        _listScroll.position.maxScrollExtent,
      ),
      duration: MediaQuery.disableAnimationsOf(context)
          ? const Duration(milliseconds: 1)
          : AppMotion.revealDuration,
      curve: AppMotion.revealCurve,
    );
  }

  Widget _entry(AppTokens t, _Entry entry) {
    if (entry.marker) return _marker(t);
    final hit = widget.hits[entry.hit];
    final key = _rowKeys.putIfAbsent(entry.key, GlobalKey.new);
    return KeyedSubtree(
      key: key,
      child: hit.kind == ThreadSearchHitKind.floorJump
          ? _floorRow(t, hit, entry.hit)
          : _hitRow(t, hit, entry.hit),
    );
  }

  Widget _marker(AppTokens t) {
    final dash = Text('—', style: AppType.caption.copyWith(color: t.fill2));
    final floor = widget.positionFloor ?? 1;
    return SizedBox(
      key: const ValueKey('thread-search-position'),
      height: 34,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          dash,
          const SizedBox(width: 10),
          Text(
            floor == 1 ? '当前位置 主楼' : '当前位置 #$floor',
            style: AppType.caption.copyWith(
              color: t.text3,
              fontWeight: FontWeight.w400,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 10),
          dash,
        ],
      ),
    );
  }

  Widget _row(AppTokens t, int index, List<Widget> children) => Material(
    color: index == widget.selected ? t.fill3 : t.surface,
    child: InkWell(
      onTap: () => widget.onSelect(index),
      highlightColor: t.fill3,
      splashFactory: NoSplash.splashFactory,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    ),
  );

  Widget _meta(AppTokens t, List<InlineSpan> lead, ThreadSearchHit hit) {
    final meta = AppType.footnote.copyWith(
      color: t.text3,
      height: 1.3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final time = hit.timeRaw == null ? '' : formatDisplayTime(raw: hit.timeRaw);
    return SizedBox(
      height: 20,
      child: Row(
        children: [
          Text.rich(TextSpan(children: lead), style: meta),
          const SizedBox(width: 8),
          Flexible(
            child: Text.rich(
              _highlight(hit.author, _terms, t),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: meta.copyWith(color: t.text2),
            ),
          ),
          if (time.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(time, style: meta),
          ],
        ],
      ),
    );
  }

  Widget _hitRow(AppTokens t, ThreadSearchHit hit, int index) =>
      _row(t, index, [
        _meta(t, [
          TextSpan(
            text: hit.floor == 1 ? '主楼' : '#${hit.floor}',
            style: TextStyle(color: t.text2, fontWeight: FontWeight.w600),
          ),
          if (hit.kind == ThreadSearchHitKind.comment)
            const TextSpan(text: ' 点评'),
        ], hit),
        const SizedBox(height: 3),
        Text.rich(
          _snippet(hit.previewText, _terms, t),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppType.subhead.copyWith(color: t.text, height: 1.6),
        ),
      ]);

  Widget _floorRow(AppTokens t, ThreadSearchHit hit, int index) {
    final firstLine = hit.previewText
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return _row(t, index, [
      _meta(t, [
        TextSpan(
          text: hit.floor == 1 ? '跳到 主楼' : '跳到 #${hit.floor}',
          style: TextStyle(color: t.accent, fontWeight: FontWeight.w600),
        ),
      ], hit),
      if (firstLine.isNotEmpty) ...[
        const SizedBox(height: 3),
        Text(
          firstLine,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppType.subhead.copyWith(color: t.text, height: 1.6),
        ),
      ],
    ]);
  }

  /// Starts about 14 characters before the first match, like the global
  /// search results; earlier text collapses into「…」.
  TextSpan _snippet(String text, List<String> terms, AppTokens t) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final normalized = normalizeSearchText(flat);
    if (normalized.length != flat.length || terms.isEmpty) {
      return _highlight(flat, terms, t);
    }
    var first = -1;
    for (final term in terms) {
      final at = normalized.indexOf(term);
      if (at >= 0 && (first < 0 || at < first)) first = at;
    }
    final start = first > 14 ? first - 14 : 0;
    final span = _highlight(flat.substring(start), terms, t);
    return start > 0
        ? TextSpan(
            children: [
              const TextSpan(text: '…'),
              span,
            ],
          )
        : span;
  }

  TextSpan _highlight(String text, List<String> terms, AppTokens t) {
    final normalized = normalizeSearchText(text);
    if (terms.isEmpty || normalized.length != text.length) {
      return TextSpan(text: text);
    }
    final ranges = <(int, int)>[];
    for (final term in terms) {
      var at = normalized.indexOf(term);
      while (at >= 0) {
        ranges.add((at, at + term.length));
        at = normalized.indexOf(term, at + term.length);
      }
    }
    if (ranges.isEmpty) return TextSpan(text: text);
    ranges.sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final (start, end) in ranges) {
      if (start < cursor) continue;
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: TextStyle(color: t.accent),
        ),
      );
      cursor = end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return TextSpan(children: spans);
  }
}

class _Fade extends StatelessWidget {
  final bool visible;
  final bool reduced;
  final Widget child;

  const _Fade({
    required this.visible,
    required this.reduced,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
      child: child,
    ),
  );
}
