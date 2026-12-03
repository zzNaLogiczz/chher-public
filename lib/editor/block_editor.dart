import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/touch_sampling.dart';
import '../data/smiley_store.dart';
import '../design/content_element_tokens.dart';
import '../design/editor_tokens.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../ui/app_button.dart';
import '../ui/editor_touch.dart';
import '../widgets/composer/composer_dictation_text.dart';
import '../widgets/composer/dictation_controller.dart';
import '../widgets/composer/smiley_editing_controller.dart';
import 'editor_document.dart';
import 'editor_image_layout.dart';
import 'editor_text_style.dart';

part 'block_editor_controller.dart';

typedef EditorImageBuilder =
    Widget Function(BuildContext context, ImageBlock block, int index);
typedef EditorDividerBuilder =
    Widget Function(BuildContext context, DividerBlock block, int index);

/// A lazy editor sliver for use in a CustomScrollView.
class BlockEditor extends StatefulWidget {
  const BlockEditor({
    super.key,
    required this.controller,
    this.enabled = true,
    this.readOnly = false,
    this.hintText = '从这里开始分享',
    this.style = EditorTokens.body,
    this.minHeight = 0,
    this.canvasKey,
    this.dictation,
    this.onTap,
    this.onChanged,
    this.showFormatUndo = true,
    this.imageBuilder,
    this.dividerBuilder,
  });

  final BlockEditorController controller;
  final bool enabled;
  final bool readOnly;
  final String hintText;
  final TextStyle style;
  final double minHeight;
  final Key? canvasKey;
  final DictationController? dictation;
  final VoidCallback? onTap;
  final ValueChanged<EditorDocument>? onChanged;
  final bool showFormatUndo;
  final EditorImageBuilder? imageBuilder;
  final EditorDividerBuilder? dividerBuilder;

  @override
  State<BlockEditor> createState() => _BlockEditorState();
}

class _BlockEditorState extends State<BlockEditor> {
  late EditorDocument _lastDocument;
  BlockEditorParagraph? _lastActive;
  int? _lastActiveIndex;
  bool get _editable => widget.enabled && !widget.readOnly;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant BlockEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_changed);
    _listen();
  }

  void _listen() {
    _lastDocument = widget.controller.document;
    widget.controller.addListener(_changed);
  }

  void _changed() {
    final document = widget.controller.document;
    if (!identical(document, _lastDocument)) {
      _lastDocument = document;
      widget.onChanged?.call(document);
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final editor = widget.controller;
    final entries = List.of(editor._entries, growable: false);
    final indices = <_EditorEntry, int>{};
    for (final (index, entry) in entries.indexed) {
      indices[entry] = index;
    }
    final numbers = editorListNumbers(editor.document.blocks);
    final showUndo = widget.showFormatUndo && editor.canUndoFormat;
    final undoOffset = showUndo ? 1 : 0;
    final active = editor.activeParagraph;
    final activeIndex = indices[active]! + undoOffset;
    final movedCaretIndex =
        identical(active, _lastActive) &&
            activeIndex != _lastActiveIndex &&
            active.focusNode.hasFocus
        ? activeIndex
        : null;
    _lastActive = active;
    _lastActiveIndex = activeIndex;

    final list = SliverList.builder(
      itemCount: entries.length + undoOffset,
      findChildIndexCallback: (key) {
        if (key == _undoKey) return showUndo ? 0 : null;
        final index = key is ObjectKey ? indices[key.value] : null;
        return index == null ? null : index + undoOffset;
      },
      itemBuilder: (context, index) {
        if (showUndo && index == 0) {
          return BlockEditorFormatUndo(
            key: _undoKey,
            controller: editor,
            enabled: _editable && widget.dictation?.editorLocked != true,
          );
        }
        final blockIndex = index - undoOffset;
        final entry = entries[blockIndex];
        final single = entries.length == 1;
        final child = switch (entry) {
          BlockEditorParagraph() => _paragraph(
            entry,
            t,
            number: numbers[blockIndex],
            hint: single ? widget.hintText : null,
            last: blockIndex == entries.length - 1,
            canvasKey: blockIndex == 0 ? widget.canvasKey : null,
          ),
          _ReadOnlyBlock(:final block) => switch (block) {
            DividerBlock() =>
              widget.dividerBuilder?.call(context, block, blockIndex) ??
                  Divider(height: 32, thickness: .5, color: t.separator),
            ImageBlock(:final caption) =>
              widget.imageBuilder?.call(context, block, blockIndex) ??
                  ListTile(
                    leading: const Icon(AppIcons.image),
                    title: const Text('图片'),
                    subtitle: caption == null ? null : Text(caption),
                  ),
            ParagraphBlock() => throw StateError('Expected a read-only block'),
          },
        };
        final canTapForKeyboard =
            _editable && widget.dictation?.editorLocked != true;
        return _KeepActiveParagraph(
          key: ObjectKey(entry),
          active: identical(entry, editor.activeParagraph),
          child: ImmediateTapTarget(
            enabled: entry is BlockEditorParagraph && canTapForKeyboard,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: single && canTapForKeyboard
                  ? () {
                      editor.placeCaretAtEnd();
                      editor.restoreKeyboard();
                      EditorTouch.notifyFromUserFocus(
                        context,
                        editor.activeParagraph.focusNode,
                      );
                      widget.onTap?.call();
                    }
                  : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: single ? widget.minHeight : 0,
                ),
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  heightFactor: 1,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
    return _CaretLayout(caretIndex: movedCaretIndex, child: list);
  }

  Widget _paragraph(
    BlockEditorParagraph entry,
    AppTokens t, {
    required int number,
    String? hint,
    required bool last,
    Key? canvasKey,
  }) {
    final block = entry.block;
    final style = widget.style.copyWith(color: widget.style.color ?? t.text);
    final paragraphStyle = editorParagraphStyle(block.type, style);
    final alignment = block.alignment == ParagraphAlignment.center
        ? TextAlign.center
        : TextAlign.start;
    final dictation = widget.dictation;
    final presenter = identical(dictation?.editor, entry.editingController)
        ? dictation
        : null;

    Widget field({bool hideHint = false, bool listening = false}) {
      final locked = presenter?.editorLocked == true;
      return EditorTouchGuard(
        focusNode: entry.focusNode,
        enabled: _editable && !locked,
        builder: (context, editorFocus, onEditorTap) => Stack(
          alignment: AlignmentDirectional.topStart,
          children: [
            if (hint != null && block.text.isEmpty && !hideHint)
              Positioned.fill(
                child: Align(
                  alignment: alignment == TextAlign.center
                      ? Alignment.topCenter
                      : AlignmentDirectional.topStart,
                  child: ExcludeSemantics(
                    child: Text(
                      hint,
                      style: paragraphStyle.copyWith(color: t.text3),
                    ),
                  ),
                ),
              ),
            Semantics(
              key: canvasKey,
              label: hint != null ? '正文' : null,
              child: TextField(
                key: entry._fieldKey,
                controller: entry.editingController,
                focusNode: editorFocus,
                enabled: widget.enabled,
                readOnly: widget.readOnly,
                inputFormatters: [
                  entry.editingController.inputFormatter,
                  entry._formatter,
                ],
                showCursor: listening || locked ? false : null,
                onTapAlwaysCalled: true,
                onTap: () {
                  onEditorTap();
                  widget.onTap?.call();
                },
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                textCapitalization: TextCapitalization.sentences,
                minLines: 1,
                maxLines: null,
                textAlign: alignment,
                style: paragraphStyle,
                decoration: null,
              ),
            ),
          ],
        ),
      );
    }

    final quote = block.type == ParagraphType.quote;
    // Changing the style must keep the same EditableText in place.
    return Padding(
      padding: EdgeInsets.only(
        bottom: last ? 0 : editorParagraphBottom(block.type),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: quote ? t.fill : null,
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
                      style: style.copyWith(color: t.text2),
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
              Expanded(
                child: ComposerDictationText(
                  dictation:
                      identical(dictation?.editor, entry.editingController)
                      ? dictation
                      : null,
                  editor: entry.editingController,
                  field: field,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _undoKey = ValueKey('editor-format-undo');

/// Lay out a moved input client before EditableText tries to reveal its caret.
/// Ordinary scrolling still uses the viewport's normal cache.
class _CaretLayout extends SingleChildRenderObjectWidget {
  const _CaretLayout({required this.caretIndex, required super.child});

  final int? caretIndex;

  @override
  _RenderCaretLayout createRenderObject(BuildContext context) =>
      _RenderCaretLayout()..caretIndex = caretIndex;

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCaretLayout renderObject,
  ) {
    renderObject.caretIndex = caretIndex;
  }
}

class _RenderCaretLayout extends RenderProxySliver {
  int? _caretIndex;
  bool _resetScheduled = false;

  set caretIndex(int? index) {
    if (_caretIndex == index) return;
    _caretIndex = index;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final list = child! as RenderSliverList;
    final viewport = constraints;
    var probe = viewport;
    list.layout(probe, parentUsesSize: true);

    final index = _caretIndex;
    if (index != null) {
      var extra = math.max(1.0, viewport.viewportMainAxisExtent);
      while (list.geometry!.scrollOffsetCorrection == null &&
          list.firstChild != null) {
        final firstIndex = list.indexOf(list.firstChild!);
        final lastIndex = list.indexOf(list.lastChild!);
        if (index >= firstIndex && index <= lastIndex) break;

        if (index < firstIndex) {
          final before = math.min(
            extra,
            probe.scrollOffset + probe.cacheOrigin,
          );
          if (before <= 0) break;
          probe = probe.copyWith(
            cacheOrigin: probe.cacheOrigin - before,
            remainingCacheExtent: probe.remainingCacheExtent + before,
          );
        } else {
          probe = probe.copyWith(
            remainingCacheExtent: probe.remainingCacheExtent + extra,
          );
        }
        list.layout(probe, parentUsesSize: true);
        extra *= 2;
      }
      if (probe != viewport) {
        // The viewport may repeat layout in this frame to apply a correction.
        _resetAfterFrame();
      } else if (list.geometry!.scrollOffsetCorrection == null) {
        _caretIndex = null;
      }
    }

    final result = list.geometry!;
    geometry =
        result.scrollOffsetCorrection != null ||
            result.cacheExtent <= viewport.remainingCacheExtent
        ? result
        : result.copyWith(cacheExtent: viewport.remainingCacheExtent);
  }

  void _resetAfterFrame() {
    if (_resetScheduled) return;
    _resetScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resetScheduled = false;
      _caretIndex = null;
      if (attached) markNeedsLayout();
    });
  }
}

class _KeepActiveParagraph extends StatefulWidget {
  const _KeepActiveParagraph({
    required super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  State<_KeepActiveParagraph> createState() => _KeepActiveParagraphState();
}

class _KeepActiveParagraphState extends State<_KeepActiveParagraph>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.active;

  @override
  void didUpdateWidget(covariant _KeepActiveParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class BlockEditorFormatUndo extends StatelessWidget {
  const BlockEditorFormatUndo({
    super.key,
    required this.controller,
    this.enabled = true,
  });

  final BlockEditorController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => controller.canUndoFormat
        ? Align(
            alignment: Alignment.centerRight,
            child: TextFieldTapRegion(
              child: AppButton(
                label: '撤销格式',
                variant: AppButtonVariant.plain,
                onPressed: enabled ? controller.undoFormat : null,
              ),
            ),
          )
        : const SizedBox.shrink(),
  );
}
