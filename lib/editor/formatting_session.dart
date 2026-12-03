import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/editor_tokens.dart';
import 'editor_document.dart';
import 'formatting_panel.dart';
import 'formatting_styles.dart';
import 'formatting_tutorial.dart';

enum FormattingEdge { start, end }

typedef FormattingPosition = ({int index, int offset});
typedef FormattingCharacter = ({int index, TextRange range});

typedef FormattingCommit =
    EditorDocument Function(
      int index,
      ParagraphBlock block, {
      required bool insertDivider,
    });

class FormattingSelection {
  const FormattingSelection(this.start, this.end, this.edge);

  final FormattingPosition start;
  final FormattingPosition end;
  final FormattingEdge edge;
  FormattingPosition get moving => edge == FormattingEdge.start ? start : end;
}

class FormattingSession extends ChangeNotifier {
  FormattingSession({
    required EditorDocument document,
    required int activeIndex,
    required int caretOffset,
    this.caretAffinity = TextAffinity.downstream,
    required this.onCommit,
    FormattingTutorial? tutorial,
  }) : _document = document,
       _caret = (
         index: activeIndex,
         offset: caretOffset.clamp(
           0,
           (document.blocks[activeIndex] as ParagraphBlock).text.length,
         ),
       ),
       display = ValueNotifier(document),
       tutorial = tutorial ?? FormattingTutorial.shared {
    this.tutorial.addListener(notifyListeners);
    unawaited(this.tutorial.load());
  }

  final FormattingTutorial tutorial;
  final FormattingCommit onCommit;
  final ValueNotifier<EditorDocument> display;
  EditorDocument _document;
  FormattingPosition _caret;
  FormattingSelection? _selection;
  TextAffinity caretAffinity;
  FormattingPosition? selectionOrigin;
  bool _isDragging = false;
  bool _retracting = false;
  int _demoRevision = 0;
  bool _swipeDemoActive = false;
  Timer? _demoTimer;

  FormattingSelection? get selection => _selection;
  FormattingPosition get caret => _caret;
  int get activeIndex => (_selection?.moving ?? _caret).index;
  int get caretOffset => _caret.offset;
  bool get isDragging => _isDragging;
  bool get retracting => _retracting;
  bool get swipeDemoActive => _swipeDemoActive;
  int get demoRevision => _demoRevision;
  VoidCallback? onTextInteraction;

  void deselectText() {
    stopSwipeDemo();
    if (_selection == null && !_isDragging) return;
    _selection = null;
    selectionOrigin = null;
    _isDragging = _retracting = false;
    notifyListeners();
  }

  void updateImages(EditorDocument document, int fallbackIndex) {
    FormattingPosition remap(FormattingPosition position) {
      final index = document.blocks.indexOf(_document.blocks[position.index]);
      if (index >= 0) return (index: index, offset: position.offset);
      final paragraph = document.blocks[fallbackIndex] as ParagraphBlock;
      return (
        index: fallbackIndex,
        offset: position.offset.clamp(0, paragraph.text.length),
      );
    }

    _caret = remap(_caret);
    if (_selection case final selection?) {
      _selection = FormattingSelection(
        remap(selection.start),
        remap(selection.end),
        selection.edge,
      );
    }
    if (selectionOrigin case final origin?) selectionOrigin = remap(origin);
    _document = document;
    display.value = document;
    notifyListeners();
  }

  ParagraphBlock _blockAt(int index) =>
      _document.blocks[index] as ParagraphBlock;

  TextRange? highlightFor(int index) {
    final selection = _selection;
    if (selection == null ||
        index < selection.start.index ||
        index > selection.end.index ||
        _document.blocks[index] is! ParagraphBlock) {
      return null;
    }
    final start = index == selection.start.index ? selection.start.offset : 0;
    final end = index == selection.end.index
        ? selection.end.offset
        : _blockAt(index).text.length;
    return end <= start ? null : TextRange(start: start, end: end);
  }

  Iterable<int> get _selectedParagraphs sync* {
    final selection = _selection;
    if (selection == null) {
      yield _caret.index;
      return;
    }
    for (var i = selection.start.index; i <= selection.end.index; i++) {
      if (_document.blocks[i] is ParagraphBlock) yield i;
    }
  }

  String? get selectedText {
    if (_selection == null) return null;
    return [
      for (final index in _selectedParagraphs)
        highlightFor(index)?.textInside(_blockAt(index).text) ?? '',
    ].join('\n');
  }

  bool get canClear =>
      _selection != null &&
      _selectedParagraphs.any((index) {
        final range = highlightFor(index);
        return range != null &&
            _blockAt(index).styles.any(
              (style) => style.start < range.end && style.end > range.start,
            );
      });

  void beginTextInteraction() {
    stopSwipeDemo();
    onTextInteraction?.call();
  }

  void tap(
    int index,
    int offset, {
    TextAffinity affinity = TextAffinity.downstream,
  }) {
    beginTextInteraction();
    final point = (index: index, offset: offset);
    if (_caret == point && caretAffinity == affinity && _selection == null) {
      return;
    }
    _caret = point;
    caretAffinity = affinity;
    _selection = null;
    selectionOrigin = null;
    _isDragging = _retracting = false;
    notifyListeners();
  }

  void cancelSelection() {
    final selection = _selection;
    if (selection == null) return;
    _caret = selection.end;
    caretAffinity = TextAffinity.upstream;
    _selection = null;
    _isDragging = false;
    _retracting = true;
    selectionOrigin = null;
    notifyListeners();
  }

  void selectAround({required bool paragraph}) {
    stopSwipeDemo();
    final text = _blockAt(_caret.index).text;
    final range = paragraph
        ? TextRange(start: 0, end: text.length)
        : sentenceRange(text, _caret.offset);
    if (range.isCollapsed) return;
    selectionOrigin = _caret;
    _retracting = false;
    _selection = FormattingSelection(
      (index: _caret.index, offset: range.start),
      (index: _caret.index, offset: range.end),
      FormattingEdge.end,
    );
    notifyListeners();
  }

  void track(
    FormattingCharacter anchor,
    FormattingCharacter focus, {
    FormattingEdge? preferredEdge,
    bool haptic = true,
  }) {
    final backward =
        focus.index < anchor.index ||
        (focus.index == anchor.index && focus.range.start < anchor.range.start);
    final first = backward ? focus : anchor;
    final last = backward ? anchor : focus;
    final start = (index: first.index, offset: first.range.start);
    final end = (index: last.index, offset: last.range.end);
    final edge = anchor == focus && preferredEdge != null
        ? preferredEdge
        : backward
        ? FormattingEdge.start
        : FormattingEdge.end;
    final current = _selection;
    if (!_isDragging) {
      selectionOrigin = (index: anchor.index, offset: anchor.range.start);
    }
    final changed = current?.start != start || current?.end != end;
    if (haptic && changed) unawaited(HapticFeedback.selectionClick());
    if (changed || current?.edge != edge || !_isDragging) {
      _isDragging = true;
      _retracting = false;
      _selection = FormattingSelection(start, end, edge);
      notifyListeners();
    }
  }

  void finishDrag({required bool learned}) {
    if (!_isDragging) return;
    _isDragging = false;
    if (learned) tutorial.markSelectionLearned();
    notifyListeners();
  }

  void playSwipeDemo() {
    if (_selection != null || _blockAt(_caret.index).text.isEmpty) return;
    _demoTimer?.cancel();
    _swipeDemoActive = true;
    _demoRevision++;
    _demoTimer = Timer(FormattingTokens.swipeDemoDuration, stopSwipeDemo);
    notifyListeners();
  }

  void stopSwipeDemo() {
    _demoTimer?.cancel();
    if (!_swipeDemoActive) return;
    _swipeDemoActive = false;
    notifyListeners();
  }

  bool isActive(FormatTool tool, FormatChoice choice) {
    if (isInlineFormatting(tool) && _selection == null) return false;
    return _selectedParagraphs.every(
      (index) => formattingIsActive(
        _blockAt(index),
        highlightFor(index),
        tool,
        choice,
      ),
    );
  }

  bool apply(FormatTool tool, FormatChoice choice, {required bool toggle}) {
    if (isInlineFormatting(tool) && _selection == null) return false;
    if (tool == FormatTool.divider) {
      final index = _selectedParagraphs.last;
      _commit(index, _blockAt(index), insertDivider: true);
      _selection = null;
      selectionOrigin = null;
      final next = _document.blocks.indexWhere(
        (block) => block is ParagraphBlock,
        index + 1,
      );
      _caret = (index: next < 0 ? index : next, offset: 0);
      caretAffinity = TextAffinity.downstream;
      _publish();
      return true;
    }
    final reset = toggle && isActive(tool, choice);
    var changed = false;
    for (final index in _selectedParagraphs.toList()) {
      final current = _blockAt(index);
      final next = applyFormatting(
        current,
        highlightFor(index),
        tool,
        choice,
        toggle: reset,
      );
      if (_sameBlock(current, next)) continue;
      _commit(index, next);
      changed = true;
    }
    if (changed) _publish();
    return changed;
  }

  void clear() {
    if (!canClear) return;
    for (final index in _selectedParagraphs.toList()) {
      final range = highlightFor(index);
      if (range == null) continue;
      final block = _blockAt(index);
      final cleared = clearInlineFormatting(block, range);
      if (!_sameBlock(block, cleared)) _commit(index, cleared);
    }
    _publish();
  }

  void _commit(int index, ParagraphBlock block, {bool insertDivider = false}) {
    _document = onCommit(index, block, insertDivider: insertDivider);
  }

  void _publish() {
    stopSwipeDemo();
    display.value = _document;
    notifyListeners();
  }

  @override
  void dispose() {
    _demoTimer?.cancel();
    tutorial.removeListener(notifyListeners);
    display.dispose();
    super.dispose();
  }
}

bool _sameBlock(ParagraphBlock a, ParagraphBlock b) {
  if (a.type != b.type ||
      a.alignment != b.alignment ||
      a.styles.length != b.styles.length) {
    return false;
  }
  for (var i = 0; i < a.styles.length; i++) {
    final x = a.styles[i], y = b.styles[i];
    if (x.start != y.start || x.end != y.end || x.style != y.style) {
      return false;
    }
  }
  return true;
}

final _sentenceStop = RegExp(r'[,.;:!?，。；：！？、…\r\n]');

TextRange sentenceRange(String text, int offset) {
  var start = 0;
  var end = text.length;
  for (final stop in _sentenceStop.allMatches(text)) {
    if (stop.end <= offset) {
      start = stop.end;
    } else {
      end = stop.start;
      break;
    }
  }
  if (start == end && end < text.length) end++;
  final sentence = text.substring(start, end);
  if (sentence.trim().isEmpty) return TextRange.collapsed(start);
  return TextRange(
    start: end - sentence.trimLeft().length,
    end: start + sentence.trimRight().length,
  );
}
