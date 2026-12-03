part of 'block_editor.dart';

class BlockEditorController extends ChangeNotifier {
  BlockEditorController(EditorDocument document) {
    for (final block in document.blocks) {
      _entries.add(switch (block) {
        ParagraphBlock() => _paragraph(block),
        DividerBlock() => _ReadOnlyBlock(DividerBlock()),
        _ => _ReadOnlyBlock(block),
      });
    }
    if (_entries.isEmpty || _entries.last is! BlockEditorParagraph) {
      _entries.add(_paragraph(const ParagraphBlock()));
    }
    _active = _entries.whereType<BlockEditorParagraph>().first;
    _refreshDocument();
  }

  final _entries = <_EditorEntry>[];
  final _removed = <BlockEditorParagraph>{};
  late BlockEditorParagraph _active;
  late EditorDocument _document;
  SmileyCatalog? _catalog;
  Timer? _undoTimer;
  _FormatUndo? _undo;

  EditorDocument get document => _document;
  BlockEditorParagraph get activeParagraph => _active;
  bool get canUndoFormat => _undo != null;

  set catalog(SmileyCatalog? value) {
    if (identical(_catalog, value)) return;
    _catalog = value;
    for (final entry in _entries.whereType<BlockEditorParagraph>()) {
      entry.editingController.catalog = value;
    }
    notifyListeners();
  }

  void restoreKeyboard() {
    final editable = _active.editable;
    if (editable == null) {
      _active.focusNode.requestFocus();
    } else {
      editable.requestKeyboard();
    }
  }

  void setParagraphType(ParagraphType type) {
    if (_active.block.type == type) return;
    _active._block = _active.block.copyWith(type: type);
    _clearUndo();
    _publish();
  }

  void setAlignment(ParagraphAlignment alignment) {
    if (_active.block.alignment == alignment) return;
    _active._block = _active.block.copyWith(alignment: alignment);
    _publish();
  }

  int get activeBlockIndex => _entries.indexOf(_active);

  List<ImageBlock> insertPhotosAfter(
    int index,
    Iterable<EditorPhoto> photos, {
    required bool Function(EditorPhoto) isGif,
  }) {
    final images = <ImageBlock>[];
    for (final photo in photos) {
      if (isGif(photo) || images.isEmpty || isGif(images.last.photos.last)) {
        images.add(ImageBlock(photos: [photo]));
      } else {
        final previous = images.removeLast();
        images.add(previous.copyWith(photos: [...previous.photos, photo]));
      }
    }
    if (images.isNotEmpty) {
      _entries.insertAll(index + 1, images.map(_ReadOnlyBlock.new));
      _publishObjectEdit();
    }
    return images;
  }

  void replaceImage(ImageBlock original, ImageBlock replacement) {
    final index = _indexOf(original);
    if (index < 0) return;
    (_entries[index] as _ReadOnlyBlock).block = replacement;
    _publishObjectEdit();
  }

  /// The gap is measured before the object is removed.
  EditorBlock? moveObject(EditorBlock block, int gap) {
    final index = _indexOf(block);
    if (block is ParagraphBlock || index < 0) return null;
    gap = gap.clamp(0, _entries.length);
    if (gap == index || gap == index + 1) return null;
    final entry = _entries.removeAt(index);
    _entries.insert(gap > index ? gap - 1 : gap, entry);
    _publishObjectEdit();
    return block;
  }

  ImageBlock? splitImage(ImageBlock group) {
    final index = _indexOf(group);
    if (index < 0 || group.photos.length < 2) return null;
    final singles = [
      for (final (index, photo) in group.photos.indexed)
        ImageBlock(
          photos: [photo],
          caption: index == group.photos.length - 1 ? group.caption : null,
        ),
    ];
    _entries.replaceRange(index, index + 1, singles.map(_ReadOnlyBlock.new));
    _publishObjectEdit();
    return singles.first;
  }

  ImageBlock? detachImageMember(
    ImageBlock group,
    EditorPhoto member,
    int gap, {
    EditorPhoto? replacement,
  }) {
    final index = _indexOf(group);
    final remaining = _withoutMember(group, member);
    if (index < 0 || remaining == null) return null;
    (_entries[index] as _ReadOnlyBlock).block = remaining;
    final single = ImageBlock(photos: [replacement ?? member]);
    _entries.insert(gap.clamp(0, _entries.length), _ReadOnlyBlock(single));
    _publishObjectEdit();
    return single;
  }

  ImageBlock? swapImageMembers(
    ImageBlock group,
    EditorPhoto source,
    EditorPhoto target,
  ) {
    final index = _indexOf(group);
    final from = group.photos.indexOf(source);
    final to = group.photos.indexOf(target);
    if (index < 0 || from < 0 || to < 0 || from == to) return null;
    final photos = [...group.photos];
    photos[from] = target;
    photos[to] = source;
    final updated = group.copyWith(photos: photos);
    (_entries[index] as _ReadOnlyBlock).block = updated;
    _publishObjectEdit();
    return updated;
  }

  ImageBlock? mergeImages(
    ImageBlock source,
    ImageBlock target, {
    EditorPhoto? member,
  }) {
    final sourceIndex = _indexOf(source);
    final targetIndex = _indexOf(target);
    if (sourceIndex < 0 || targetIndex < 0 || sourceIndex == targetIndex) {
      return null;
    }
    final remaining = member == null ? null : _withoutMember(source, member);
    if (member != null && remaining == null) return null;
    final group =
        _withPhotos(target, [
          ...target.photos,
          if (member == null) ...source.photos else member,
        ]).copyWith(
          caption: [target.caption, if (member == null) source.caption]
              .whereType<String>()
              .where((caption) => caption.isNotEmpty)
              .join('\n'),
        );
    (_entries[targetIndex] as _ReadOnlyBlock).block = group;
    if (remaining == null) {
      _entries.removeAt(sourceIndex);
    } else {
      (_entries[sourceIndex] as _ReadOnlyBlock).block = remaining;
    }
    _publishObjectEdit();
    return group;
  }

  /// Returns an undo that restores only the deleted object or photo.
  VoidCallback? deleteObject(
    EditorBlock block, {
    EditorPhoto? member,
    bool Function(ImageBlock)? canRestoreMemberTo,
  }) {
    final index = _indexOf(block);
    if (block is ParagraphBlock || index < 0) return null;
    final entry = _entries[index] as _ReadOnlyBlock;
    final before = index == 0 ? null : _entries[index - 1];
    final after = index + 1 < _entries.length ? _entries[index + 1] : null;
    final previous = block is ImageBlock ? block : null;
    final remaining = member == null || previous == null
        ? null
        : _withoutMember(previous, member);
    if (member != null && remaining == null) return null;
    if (remaining == null) {
      _entries.removeAt(index);
    } else {
      entry.block = remaining;
    }
    _publishObjectEdit();
    var restored = false;
    return () {
      if (restored) return;
      restored = true;
      final current = entry.block;
      if (member != null &&
          current is ImageBlock &&
          _entries.contains(entry) &&
          canRestoreMemberTo?.call(current) != false) {
        final photos = [...current.photos];
        final memberIndex = previous!.photos.indexOf(member);
        photos.insert(memberIndex.clamp(0, photos.length), member);
        final layout = current.layout == remaining!.layout
            ? previous.layout
            : current.layout;
        entry.block = _withPhotos(current.copyWith(layout: layout), photos);
      } else {
        final preceding = before == null ? -1 : _entries.indexOf(before);
        final following = after == null ? -1 : _entries.indexOf(after);
        final retained = _entries.indexOf(entry);
        final gap = retained >= 0
            ? retained + 1
            : following >= 0
            ? following
            : preceding >= 0
            ? preceding + 1
            : index.clamp(0, _entries.length);
        _entries.insert(
          gap,
          member == null ? entry : _ReadOnlyBlock(ImageBlock(photos: [member])),
        );
      }
      _publishObjectEdit();
    };
  }

  int _indexOf(EditorBlock block) =>
      _entries.indexWhere((entry) => identical(entry.block, block));

  ImageBlock? _withoutMember(ImageBlock group, EditorPhoto member) =>
      group.photos.length < 2 || !group.photos.contains(member)
      ? null
      : _withPhotos(group, group.photos.where((p) => p != member).toList());

  ImageBlock _withPhotos(ImageBlock image, List<EditorPhoto> photos) =>
      image.copyWith(
        photos: photos,
        layout: imageLayoutsFor(photos.length).contains(image.layout)
            ? image.layout
            : ImageLayout.sequential,
      );

  void _publishObjectEdit() {
    if (_entries.last is! BlockEditorParagraph) {
      _entries.add(_paragraph(const ParagraphBlock()));
    }
    _clearUndo();
    _publish();
  }

  int get caretOffset {
    final selection = _active.editingController.selection;
    final length = _active.block.text.length;
    return selection.isValid
        ? (selection.extentOffset - 1).clamp(0, length)
        : length;
  }

  TextAffinity get caretAffinity =>
      _active.editingController.selection.affinity;

  void placeCaret(int index, TextPosition position) {
    final entry = _entries[index] as BlockEditorParagraph;
    entry.editingController.selection = TextSelection.collapsed(
      offset: position.offset + 1,
      affinity: position.affinity,
    );
    _activate(entry);
  }

  void placeCaretAtEnd() {
    final index = _entries.length - 1;
    final paragraph = _entries[index] as BlockEditorParagraph;
    placeCaret(index, TextPosition(offset: paragraph.block.text.length));
  }

  /// Applies a model-only formatting change without replacing input clients.
  EditorDocument commitFormatting(
    int index,
    ParagraphBlock block, {
    required bool insertDivider,
  }) {
    final entry = _entries[index] as BlockEditorParagraph;
    assert(entry.block.text == block.text);
    entry._block = block;
    if (insertDivider) {
      _entries.insert(index + 1, _ReadOnlyBlock(DividerBlock()));
      if (index + 2 == _entries.length) {
        _entries.add(_paragraph(const ParagraphBlock()));
      }
    }
    _clearUndo();
    _publish();
    return document;
  }

  void undoFormat() {
    final undo = _undo;
    if (undo == null) return;
    _clearUndo();
    if (undo.divider case final divider?) _entries.remove(divider);
    undo.entry._restorePrefix(undo);
    _publish();
  }

  void _clearUndo() {
    _undoTimer?.cancel();
    _undo = null;
  }

  void _rememberUndo(_FormatUndo undo) {
    _clearUndo();
    _undo = undo;
    _undoTimer = Timer(const Duration(seconds: 3), () {
      _undo = null;
      notifyListeners();
    });
  }

  BlockEditorParagraph _paragraph(ParagraphBlock block) =>
      BlockEditorParagraph._(this, block);

  void _removeAt(int index) {
    final entry = _entries.removeAt(index);
    if (identical(_undo?.entry, entry) || identical(_undo?.divider, entry)) {
      _clearUndo();
    }
    if (entry is! BlockEditorParagraph) return;
    _removed.add(entry);
    // Let EditableText unmount before releasing its controller and focus node.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_removed.remove(entry)) entry._dispose();
    });
  }

  void _refreshDocument() {
    _document = EditorDocument([for (final entry in _entries) entry.block]);
  }

  void _publish() {
    _refreshDocument();
    notifyListeners();
  }

  void _activate(BlockEditorParagraph entry) {
    if (identical(entry, _active) || !_entries.contains(entry)) return;
    _active = entry;
    notifyListeners();
  }

  TextEditingValue _formatEdit(
    BlockEditorParagraph entry,
    TextEditingValue before,
    TextEditingValue after,
  ) {
    if (!before.composing.isCollapsed && !after.composing.isCollapsed) {
      return after;
    }
    if (before.selection.isCollapsed &&
        before.selection.extentOffset == 1 &&
        after.selection.isCollapsed &&
        after.selection.extentOffset == 0 &&
        after.text == before.text.substring(1) &&
        after.composing.isCollapsed) {
      return _mergeBefore(entry);
    }

    after = _ParagraphEditingController._normalize(after);
    if (!after.composing.isCollapsed || before.text == after.text) {
      return after;
    }
    final raw = after.text.substring(1);
    var block = entry._withEditedText(raw, after.selection.extentOffset - 1);
    final breaks = _lineBreak.allMatches(raw);
    if (breaks.isNotEmpty) {
      return _split(entry, block, breaks, after.selection.extentOffset - 1);
    }

    final marker = _shortcut(raw);
    if (marker != null && _shortcut(entry.block.text) != marker) {
      final undo = _FormatUndo(entry, marker);
      final TextEditingValue next;
      if (marker == '---') {
        final divider = _ReadOnlyBlock(DividerBlock());
        undo.divider = divider;
        _entries.insert(_entries.indexOf(entry), divider);
        block = const ParagraphBlock();
        next = _valueFor(block);
      } else {
        block = block
            .slice(marker.length)
            .copyWith(type: _shortcutTypes[marker]);
        next = _valueFor(
          block,
          offset: (after.selection.extentOffset - 1 - marker.length).clamp(
            0,
            block.text.length,
          ),
        );
      }
      _rememberUndo(undo);
      entry._block = block;
      _publish();
      return next;
    }

    return after;
  }

  TextEditingValue _mergeBefore(BlockEditorParagraph entry) {
    final index = _entries.indexOf(entry);
    if (index <= 0) return entry.editingController.value;
    final previousEntry = _entries[index - 1];
    final previous = previousEntry.block;
    switch (previous) {
      case ImageBlock():
        return entry.editingController.value;
      case DividerBlock():
        _removeAt(index - 1);
        _publish();
        return entry.editingController.value;
      case ParagraphBlock():
        final end = previous.text.length;
        entry._block = previous.copyWith(
          text: previous.text + entry.block.text,
          styles: [
            ...previous.styles,
            for (final range in entry.block.styles) range.shift(end),
          ],
        );
        if (identical(_undo?.entry, entry)) _clearUndo();
        if (identical(_undo?.entry, previousEntry)) _undo!.entry = entry;
        _removeAt(index - 1);
        _publish();
        return _valueFor(entry.block, offset: end);
    }
  }

  TextEditingValue _split(
    BlockEditorParagraph entry,
    ParagraphBlock block,
    Iterable<RegExpMatch> breaks,
    int caret,
  ) {
    final parts = <(int, ParagraphBlock)>[];
    var start = 0;
    for (final separator in breaks) {
      parts.add((start, block.slice(start, separator.start)));
      start = separator.end;
    }
    parts.add((start, block.slice(start)));
    final focusedIndex = parts.lastIndexWhere((part) => part.$1 <= caret);
    final keep = focusedIndex < 0 ? parts.length - 1 : focusedIndex;
    final (offset, focusedPart) = parts[keep];
    // Reuse the focused EditableText and input client for the part with the caret.
    entry._block = focusedPart;
    final index = _entries.indexOf(entry);
    _entries.replaceRange(index, index + 1, [
      for (var i = 0; i < parts.length; i++)
        if (i == keep) entry else _paragraph(parts[i].$2),
    ]);
    if (identical(_undo?.entry, entry)) {
      _undo!.entry = _entries[index] as BlockEditorParagraph;
    }
    _publish();
    return _valueFor(
      focusedPart,
      offset: (caret - offset).clamp(0, focusedPart.text.length),
    );
  }

  @override
  void dispose() {
    _clearUndo();
    for (final entry in [
      ..._entries.whereType<BlockEditorParagraph>(),
      ..._removed,
    ]) {
      entry._dispose();
    }
    _removed.clear();
    super.dispose();
  }
}

const _prefix = '\u200B';
final _lineBreak = RegExp(r'\r\n?|\n');
const _shortcutTypes = <String, ParagraphType>{
  '## ': ParagraphType.smallHeading,
  '# ': ParagraphType.largeHeading,
  '- ': ParagraphType.unorderedList,
  '* ': ParagraphType.unorderedList,
  '1. ': ParagraphType.orderedList,
  '> ': ParagraphType.quote,
};

String? _shortcut(String text) {
  if (text == '---') return text;
  for (final marker in _shortcutTypes.keys) {
    if (text.startsWith(marker)) return marker;
  }
  return null;
}

TextEditingValue _valueFor(ParagraphBlock block, {int? offset}) =>
    TextEditingValue(
      text: _prefix + block.text,
      selection: TextSelection.collapsed(
        offset: (offset ?? block.text.length) + 1,
      ),
    );

sealed class _EditorEntry {
  EditorBlock get block;
}

class _ReadOnlyBlock implements _EditorEntry {
  _ReadOnlyBlock(this.block);
  @override
  EditorBlock block;
}

class _FormatUndo {
  _FormatUndo(this.entry, this.marker)
    : type = entry.block.type,
      alignment = entry.block.alignment;

  BlockEditorParagraph entry;
  final String marker;
  final ParagraphType type;
  final ParagraphAlignment alignment;
  _ReadOnlyBlock? divider;
}

class BlockEditorParagraph implements _EditorEntry {
  BlockEditorParagraph._(this._owner, this._block) {
    _editor = _ParagraphEditingController(this)..catalog = _owner._catalog;
    _editor.addListener(_handleText);
    focusNode.addListener(_handleFocus);
  }

  final BlockEditorController _owner;
  final focusNode = FocusNode(debugLabel: '正文段落');
  final _fieldKey = GlobalKey();
  ParagraphBlock _block;
  late final _ParagraphEditingController _editor;
  late final _formatter = TextInputFormatter.withFunction(
    (before, after) => _owner._formatEdit(this, before, after),
  );

  @override
  ParagraphBlock get block => _block;
  SmileyEditingController get editingController => _editor;

  EditableTextState? get editable {
    EditableTextState? state;
    void visit(Element element) {
      if (element is StatefulElement && element.state is EditableTextState) {
        state = element.state as EditableTextState;
      } else if (state == null) {
        element.visitChildren(visit);
      }
    }

    _fieldKey.currentContext?.visitChildElements(visit);
    return state;
  }

  void _handleText() {
    final raw = _editor.text.substring(1);
    if (block.text == raw) return;
    _block = _withEditedText(raw, _editor.selection.extentOffset - 1);
    _owner._publish();
  }

  void _handleFocus() {
    if (focusNode.hasFocus) _owner._activate(this);
  }

  void _restorePrefix(_FormatUndo undo) {
    final selection = _editor.selection;
    final marker = undo.marker;
    _block = block.copyWith(
      text: marker + block.text,
      type: undo.type,
      alignment: undo.divider == null ? block.alignment : undo.alignment,
      styles: [for (final range in block.styles) range.shift(marker.length)],
    );
    _editor.value = _valueFor(
      block,
      offset: selection.isValid
          ? selection.extentOffset - 1 + marker.length
          : null,
    );
  }

  ParagraphBlock _withEditedText(String raw, int caret) {
    final before = block.text;
    if (before == raw || block.styles.isEmpty) {
      return block.copyWith(text: raw);
    }

    var start = 0;
    var end = before.length;
    var newEnd = raw.length;
    final limit = caret < 0 ? newEnd : caret;
    while (start < end &&
        start < newEnd &&
        start < limit &&
        before.codeUnitAt(start) == raw.codeUnitAt(start)) {
      start++;
    }
    while (end > start &&
        newEnd > start &&
        newEnd > limit &&
        before.codeUnitAt(end - 1) == raw.codeUnitAt(newEnd - 1)) {
      end--;
      newEnd--;
    }

    final inherited = block.styles.where((range) {
      if (start == 0) return range.start == 0;
      return range.start < start && start <= range.end;
    }).firstOrNull;
    return block.copyWith(
      text: raw,
      styles: [
        ...block.slice(0, start).styles,
        if (newEnd > start && inherited != null)
          InlineStyleRange(start, newEnd, inherited.style),
        for (final range in block.slice(end).styles) range.shift(newEnd),
      ],
    );
  }

  void _dispose() {
    focusNode.dispose();
    _editor.dispose();
  }
}

class _ParagraphEditingController extends SmileyEditingController {
  _ParagraphEditingController(this.paragraph) {
    super.value = _valueFor(paragraph.block);
  }

  final BlockEditorParagraph paragraph;

  static TextEditingValue _normalize(TextEditingValue value) {
    final prefixed = value.text.startsWith(_prefix);
    final shift = prefixed ? 0 : 1;
    final selection = value.selection;
    final composing = value.composing;
    return value.copyWith(
      text: prefixed ? value.text : _prefix + value.text,
      selection: selection.isValid
          ? selection.copyWith(
              baseOffset: (selection.baseOffset + shift).clamp(
                1,
                value.text.length + shift,
              ),
              extentOffset: (selection.extentOffset + shift).clamp(
                1,
                value.text.length + shift,
              ),
            )
          : selection,
      composing: !composing.isCollapsed && value.isComposingRangeValid
          ? TextRange(
              start: (composing.start + shift).clamp(
                1,
                value.text.length + shift,
              ),
              end: (composing.end + shift).clamp(1, value.text.length + shift),
            )
          : composing,
    );
  }

  @override
  set value(TextEditingValue next) => super.value = _normalize(next);

  @override
  Iterable<VoiceTextRange> styledRanges(
    BuildContext context,
    TextStyle? base,
  ) sync* {
    if (paragraph.block.styles.isEmpty) return;
    final t = AppTokens.of(context);
    for (final InlineStyleRange(:start, :end, :style)
        in paragraph.block.styles) {
      yield (
        range: TextRange(start: start + 1, end: end + 1),
        style: editorInlineTextStyle(style, base, t),
      );
    }
  }
}
