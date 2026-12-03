import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart'
    show RenderSliver, ScrollCacheExtent, SliverConstraints;
import 'package:flutter/widgets.dart';

typedef ReadingViewportLayout = ({
  int? rowCount,
  ScrollCacheExtent? cacheExtent,
});

class AnchoredReadingScrollController extends ScrollController {
  AnchoredReadingScrollController({super.onAttach});

  final _center = GlobalKey();
  bool fitShortEnd = false;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _AnchoredReadingPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    controller: this,
  );
}

class _AnchoredReadingPosition extends ScrollPositionWithSingleContext {
  _AnchoredReadingPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.controller,
  });

  final AnchoredReadingScrollController controller;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (controller.fitShortEnd && minScrollExtent < 0 && maxScrollExtent == 0) {
      // A centered viewport rounds a negative end up to zero even if earlier
      // rows can fill the viewport and keep the actual list end on screen.
      final sliver =
          controller._center.currentContext?.findRenderObject()
              as RenderSliver?;
      if (sliver?.geometry case final geometry?) {
        maxScrollExtent = math.max(
          minScrollExtent,
          geometry.scrollExtent - viewportDimension,
        );
        if (!haveDimensions && pixels > maxScrollExtent) {
          correctPixels(maxScrollExtent);
          return false;
        }
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// The retained row is the viewport origin; prepended rows grow upward without
/// measuring their heights or changing the retained row's screen position.
class AnchoredReadingList extends StatelessWidget {
  final AnchoredReadingScrollController controller;
  final int centerIndex;
  final int itemCount;
  final bool unknownItemCount;
  final ValueListenable<ReadingViewportLayout>? initialLayout;
  final NullableIndexedWidgetBuilder itemBuilder;
  final ChildIndexGetter findChildIndexCallback;
  final ScrollCacheExtent? scrollCacheExtent;

  const AnchoredReadingList({
    super.key,
    required this.controller,
    required this.centerIndex,
    required this.itemCount,
    required this.itemBuilder,
    required this.findChildIndexCallback,
    this.scrollCacheExtent,
    this.unknownItemCount = false,
    this.initialLayout,
  });

  @override
  Widget build(BuildContext context) {
    final layout =
        initialLayout ??
        AlwaysStoppedAnimation<ReadingViewportLayout>((
          rowCount: unknownItemCount ? null : itemCount,
          cacheExtent: scrollCacheExtent,
        ));
    // Only layout changes during the handoff. Retain the visible row widgets
    // as the delegate grows, with a fresh cache on any ordinary reader update.
    final rows = initialLayout == null ? null : <int, Widget>{};
    Widget? buildRow(BuildContext context, int index) {
      final cache = rows!;
      final row = cache[index] ?? itemBuilder(context, index);
      if (row != null) cache[index] = row;
      return row;
    }

    return ValueListenableBuilder(
      valueListenable: layout,
      builder: (context, layout, _) {
        if (rows != null && layout.cacheExtent == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => rows.clear());
        }
        return _viewport(
          rowCount: layout.rowCount,
          cacheExtent: layout.cacheExtent,
          buildRow: rows != null && layout.cacheExtent != null
              ? buildRow
              : (context, index) => rows?[index] ?? itemBuilder(context, index),
        );
      },
    );
  }

  Widget _viewport({
    required int? rowCount,
    required ScrollCacheExtent? cacheExtent,
    required NullableIndexedWidgetBuilder buildRow,
  }) => CustomScrollView(
    controller: controller,
    scrollCacheExtent: cacheExtent,
    center: controller._center,
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [
      if (centerIndex > 0)
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => buildRow(context, centerIndex - index - 1),
            childCount: centerIndex,
            findChildIndexCallback: (key) {
              final index = findChildIndexCallback(key);
              return index == null || index >= centerIndex
                  ? null
                  : centerIndex - index - 1;
            },
          ),
        ),
      _ReadingSliver(
        key: controller._center,
        delegate: SliverChildBuilderDelegate(
          (context, index) => buildRow(context, centerIndex + index),
          childCount: rowCount == null ? null : rowCount - centerIndex,
          findChildIndexCallback: (key) {
            final index = findChildIndexCallback(key);
            return index == null || index < centerIndex
                ? null
                : index - centerIndex;
          },
        ),
      ),
    ],
  );
}

class _ReadingSliver extends SliverList {
  const _ReadingSliver({required super.key, required super.delegate});

  @override
  SliverMultiBoxAdaptorElement createElement() => _ReadingSliverElement(this);
}

class _ReadingSliverElement extends SliverMultiBoxAdaptorElement {
  _ReadingSliverElement(super.widget) : super(replaceMovedChildren: true);

  @override
  double estimateMaxScrollOffset(
    SliverConstraints? constraints, {
    int? firstIndex,
    int? lastIndex,
    double? leadingScrollOffset,
    double? trailingScrollOffset,
  }) {
    // The viewport has a finite extent while its first rows are generated.
    if (estimatedChildCount == null) return trailingScrollOffset!;
    return super.estimateMaxScrollOffset(
      constraints,
      firstIndex: firstIndex,
      lastIndex: lastIndex,
      leadingScrollOffset: leadingScrollOffset,
      trailingScrollOffset: trailingScrollOffset,
    );
  }
}
