import 'package:flutter/material.dart';

import '../models/models.dart';
import 'thread_search.dart';

class SearchHighlight {
  final List<String> terms;
  final String? currentSource;
  final double opacity;
  const SearchHighlight({
    required this.terms,
    this.currentSource,
    this.opacity = 1,
  });
}

class SearchHighlightScope extends InheritedWidget {
  final SearchHighlight highlight;
  const SearchHighlightScope({
    super.key,
    required this.highlight,
    required super.child,
  });
  static SearchHighlight? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SearchHighlightScope>()
      ?.highlight;
  @override
  bool updateShouldNotify(SearchHighlightScope oldWidget) =>
      !identical(highlight, oldWidget.highlight);
}

TextSpan highlightedTextSpan(
  String text,
  TextStyle style,
  SearchHighlight? highlight, {
  TextStyle? highlightStyle,
  TextStyle? currentStyle,
}) {
  if (highlight == null || highlight.terms.isEmpty) {
    return TextSpan(text: text, style: style);
  }
  final normalized = normalizeSearchText(text);
  final ranges = <(int, int)>[];
  for (final term in highlight.terms) {
    var start = normalized.indexOf(term);
    while (start >= 0) {
      ranges.add((start, start + term.length));
      start = normalized.indexOf(term, start + term.length);
    }
  }
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  final merged = <(int, int)>[];
  for (final range in ranges) {
    if (merged.isEmpty || range.$1 > merged.last.$2) merged.add(range);
  }
  if (merged.isEmpty) return TextSpan(text: text, style: style);
  final current = highlight.currentSource == text;
  TextStyle adjust(TextStyle value) {
    final background = value.backgroundColor;
    return value.copyWith(
      backgroundColor: background?.withValues(
        alpha: background.a * highlight.opacity,
      ),
    );
  }

  return TextSpan(
    style: style,
    children: [
      for (final (index, range) in merged.indexed) ...[
        if (range.$1 > (index == 0 ? 0 : merged[index - 1].$2))
          TextSpan(
            text: text.substring(
              index == 0 ? 0 : merged[index - 1].$2,
              range.$1,
            ),
          ),
        TextSpan(
          text: text.substring(range.$1, range.$2),
          style: adjust(
            current
                ? currentStyle ?? highlightStyle ?? style
                : highlightStyle ?? style,
          ),
        ),
      ],
      if (merged.last.$2 < text.length)
        TextSpan(text: text.substring(merged.last.$2)),
    ],
  );
}

TextSpan highlightTextBlock(
  TextBlock block,
  TextStyle style,
  SearchHighlight? highlight, {
  TextStyle? highlightStyle,
  TextStyle? currentStyle,
}) {
  if (!block.hasInline) {
    return highlightedTextSpan(
      block.text,
      style,
      highlight,
      highlightStyle: highlightStyle,
      currentStyle: currentStyle,
    );
  }
  return TextSpan(
    style: style,
    children: [
      for (final node in block.nodes)
        switch (node) {
          final InlineText text => highlightedTextSpan(
            text.text,
            style,
            highlight,
            highlightStyle: highlightStyle,
            currentStyle: currentStyle,
          ),
          _ => const TextSpan(text: ''),
        },
    ],
  );
}
