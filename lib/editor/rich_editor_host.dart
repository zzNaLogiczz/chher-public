import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImmutableBuffer;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        OverflowBoxFit,
        RenderSliverOffstage,
        SliverConstraints,
        SliverGeometry;
import 'package:flutter/scheduler.dart';

import '../attachments/attachment_controller.dart';
import '../attachments/camera_gif_encoder.dart';
import '../attachments/image_pipeline.dart';
import '../core/touch_sampling.dart';
import '../data/smiley_store.dart';
import '../design/composer_tokens.dart';
import '../design/editor_tokens.dart';
import '../design/motion.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import '../models/models.dart' show UploadContext;
import '../ui/editor_touch.dart';
import '../ui/feedback.dart';
import '../ui/press.dart';
import '../widgets/composer/composer_dictation_binding.dart';
import '../widgets/composer/composer_emoji_input.dart';
import '../widgets/composer/composer_tool_strip.dart';
import 'block_editor.dart';
import 'editor_camera_page.dart';
import 'editor_camera_source.dart';
import 'editor_document.dart';
import 'editor_draft.dart';
import 'editor_image_block.dart';
import 'editor_image_drag.dart';
import 'editor_image_layout.dart';
import 'editor_image_tools.dart';
import 'editor_object_gesture.dart';
import 'formatting_panel.dart';
import 'formatting_session.dart';
import 'formatting_surface.dart';
import 'formatting_tutorial.dart';
import 'paragraph_type_tool.dart';

/// Shared rich editing behavior for the forum's topic and reply hosts.
mixin RichEditorHost<T extends StatefulWidget> on State<T> {
  static const _deleteUndoWindow = EditorObjectTokens.undoWindow;
  late final BlockEditorController _body;
  late final ComposerDictationBinding _dictation;
  late final ComposerEmojiInput _emoji;

  AttachmentController get richAttachments;
  AttachmentController get _images => richAttachments;
  bool get richReadOnly;
  bool get _sending => richReadOnly;
  bool get compactRichEditor => false;
  bool get richUsingRestoredFormattingIme => false;
  bool get richImagesEnabled => true;
  EditorCameraSource Function()? get richCreateCamera => null;
  EditorGifEncoder? get richEncodeCameraGif => null;
  UploadContext? get richUploadContext => null;
  SmileyStore get richSmilies => smileyStore;
  FormattingTutorial get richTutorial => FormattingTutorial.shared;
  FormattingTutorial get _formattingTutorial => richTutorial;
  void unfocusEditorHeader() {}
  void onRichFocusChanged() {}
  void onRichFormattingClosed({required bool restoreKeyboard}) {}
  void onRichDocumentChanged(EditorDocument document);

  EditorDocument get richDocument => _body.document;
  FocusNode get richFocus => _body.activeParagraph.focusNode;
  ComposerEmojiInput get richEmoji => _emoji;
  ComposerDictationBinding get richDictation => _dictation;
  bool get richFormatting => _formatting != null;
  bool get richWriting => !richFormatting;
  ValueListenable<double?> get richOutgoingDockHeight => _outgoingDockHeight;
  bool get richReservesOutgoingIme =>
      _outgoingDockHeight.value != null && !_outgoingDockUsesViewportInset;
  bool get richDragging => _draggingObject;
  bool get richPicking => _pickingImages;
  bool get richEditingCaption => _editingCaption;
  double get richKeyboardInset => _keyboardInset.value;
  bool get richToolsEnabled =>
      !_sending && !_dictation.active && !_draggingObject;
  bool get richVoiceEnabled => !_sending && !_draggingObject;
  bool get richInputDocked =>
      _selectedObject != null || richFormatting || _emoji.reservesSpace;
  LayerLink get richDragStatusLink => _dragStatusLink;
  bool get richHasContent => _hasContent;
  final _scroll = ScrollController(keepScrollOffset: false);
  late final _writingFocus = FocusNode(
    debugLabel: 'rich editor writing',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _rememberedFormats = <FormatTool, FormatChoice>{};
  FormattingSession? _formatting;
  Widget? _writingSliver;
  final _formattingPanelBox = GlobalKey();
  final _formattingPanelReady = ValueNotifier(true);
  FormattingPanel? _formattingTools;
  final _keyboardInset = ValueNotifier<double>(0);
  FormattingSession? _outgoingFormatting;
  final _outgoingDockHeight = ValueNotifier<double?>(null);
  bool _outgoingDockUsesViewportInset = false;
  Timer? _formattingKeyboardTimeout;
  double? _writingScrollOffset;
  bool _formattingHadKeyboard = false;
  bool _mergeFormattingWithIme = false;
  bool _pickingImages = false;
  final _freshGroups = <ImageBlock>{};
  final _imageSizes = <String, Size?>{};
  final _pendingDeletedIds = <int>{};
  Timer? _pendingDeletionTimer;
  VoidCallback? _dismissDeletionToast;
  EditorBlock? _selectedObject;
  final _dragStatusLink = LayerLink();
  bool _draggingObject = false;
  ImageBlock? get _selectedImage => switch (_selectedObject) {
    final ImageBlock image => image,
    _ => null,
  };
  EditorPhoto? _selectedPhoto;
  final _writingRevealKey = GlobalKey();
  final _formattingRevealKey = GlobalKey();
  GlobalKey get _activeRevealKey =>
      richFormatting ? _formattingRevealKey : _writingRevealKey;
  EditorBlock? _objectToReveal;
  ImageBlock? _captionImage;
  bool get _editingCaption => _captionImage != null;
  EditorDocument? _savedDocument;

  void _setEdgeBackEnabled(bool enabled) {
    if (ModalRoute.of(context)
        case final AppEdgeGesturePageRoute<dynamic> route) {
      route.setEdgeBackEnabled(enabled);
    }
  }

  void _openFormatting() {
    if (_formatting != null || _sending || _dictation.active) return;
    _mergeFormattingWithIme = richUsingRestoredFormattingIme;
    _endFormattingKeyboardHandoff();
    _clearImageSelection();
    _finishCaption();
    final scroll = _scroll.positions.lastOrNull;
    _writingScrollOffset = scroll?.pixels;
    _formattingHadKeyboard =
        _keyboardInset.value > 0 || _mergeFormattingWithIme;
    if (scroll is ScrollPositionWithSingleContext) scroll.goIdle();
    // While the IME still covers the dock, give the new document surface its
    // own layout frame. Reserve the dock's final height from the start.
    _formattingPanelReady.value =
        _keyboardInset.value < FormattingPanel.height ||
        MediaQuery.disableAnimationsOf(context);
    unfocusEditorHeader();
    _body.activeParagraph.focusNode.unfocus();
    _writingFocus.descendantsAreFocusable = false;
    _emoji.dismiss();
    _dictation.controller.dismissReview();
    _setEdgeBackEnabled(false);
    setState(() {
      _formatting = FormattingSession(
        document: _body.document,
        activeIndex: _body.activeBlockIndex,
        caretOffset: _body.caretOffset,
        caretAffinity: _body.caretAffinity,
        tutorial: _formattingTutorial,
        onCommit: (index, block, {required insertDivider}) {
          final document = _body.commitFormatting(
            index,
            block,
            insertDivider: insertDivider,
          );
          if (insertDivider) _selectObject(document.blocks[index + 1]);
          return document;
        },
      );
    });
    if (!_formattingPanelReady.value) {
      final session = _formatting;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_formatting, session)) return;
        SchedulerBinding.instance.scheduleFrameCallback((_) {
          if (mounted && identical(_formatting, session)) {
            _formattingPanelReady.value = true;
          }
        });
      });
    }
  }

  void closeRichFormatting({bool keyboard = true, bool keepScroll = false}) {
    final session = _formatting;
    if (session == null) return;
    final panelHeight = _formattingPanelBox.currentContext?.size?.height ?? 0;
    final restoreKeyboard = keyboard && !_sending && !_editingCaption;
    final holdPanel =
        restoreKeyboard &&
        (!compactRichEditor || _formattingHadKeyboard) &&
        panelHeight > _keyboardInset.value;
    _setEdgeBackEnabled(true);
    final caret = session.caret;
    final moved =
        (caret.index, caret.offset, session.caretAffinity) !=
        (_body.activeBlockIndex, _body.caretOffset, _body.caretAffinity);
    final scroll = _scroll.positions.lastOrNull;
    if (scroll is ScrollPositionWithSingleContext) {
      scroll.goIdle();
      final offset = _writingScrollOffset;
      if (!moved && !keepScroll && offset != null) {
        // The writing sliver will clamp this against its own extent in layout.
        scroll.correctPixels(offset);
      }
    }
    if (moved) {
      _body.placeCaret(
        caret.index,
        TextPosition(offset: caret.offset, affinity: session.caretAffinity),
      );
    }
    setState(() {
      _selectedObject = null;
      _selectedPhoto = null;
      _objectToReveal = null;
      _formatting = null;
      onRichFormattingClosed(restoreKeyboard: restoreKeyboard);
      if (holdPanel) {
        _outgoingFormatting = session;
        // A restored scroll offset can be beyond the writing extent. Keep
        // the viewport's inset-driven dimension updates and bounce in that
        // case, including the frame on which the scroll position corrects.
        _outgoingDockUsesViewportInset =
            compactRichEditor || (scroll?.pixels ?? 0) != 0;
        _outgoingDockHeight.value = panelHeight;
      }
    });
    if (holdPanel) _waitForFormattingKeyboard();
    _writingFocus.descendantsAreFocusable = true;
    if (restoreKeyboard) richRestoreKeyboard();
    if (!holdPanel) {
      _formattingTools = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => session.dispose());
    }
  }

  void _waitForFormattingKeyboard() {
    _formattingKeyboardTimeout?.cancel();
    _formattingKeyboardTimeout = Timer(
      ComposerTokens.emojiKeyboardHandoff,
      _endFormattingKeyboardHandoff,
    );
  }

  void _endFormattingKeyboardHandoff() {
    _formattingKeyboardTimeout?.cancel();
    _formattingKeyboardTimeout = null;
    final outgoing = _outgoingFormatting;
    if (outgoing == null) return;
    _formattingTools = null;
    _outgoingFormatting = null;
    _outgoingDockHeight.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => outgoing.dispose());
  }

  void _updateKeyboardInset(double inset) {
    if (_keyboardInset.value == inset) return;
    _keyboardInset.value = inset;
    final outgoing = _outgoingFormatting;
    final height = _outgoingDockHeight.value;
    if (outgoing == null || height == null) return;
    if (inset >= height) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_outgoingFormatting, outgoing)) {
          _endFormattingKeyboardHandoff();
        }
      });
    } else {
      _waitForFormattingKeyboard();
    }
  }

  void richRestoreKeyboard() {
    final focus = _body.activeParagraph.focusNode;
    _body.restoreKeyboard();
    if (focus.context?.mounted == true) {
      EditorTouch.notifyFromUserFocus(context, focus);
    } else {
      // A jump to a different paragraph is laid out on the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _formatting == null &&
            identical(focus, _body.activeParagraph.focusNode)) {
          EditorTouch.notifyFromUserFocus(context, focus);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void initializeRichEditor(EditorDocument document) {
    _body = BlockEditorController(document);
    final paragraph = _body.activeParagraph;
    _dictation = ComposerDictationBinding(
      editor: paragraph.editingController,
      onChanged: _refresh,
    );
    _emoji = ComposerEmojiInput(
      input: paragraph.editingController,
      focus: paragraph.focusNode,
      store: richSmilies,
      onOpen: () {
        _endFormattingKeyboardHandoff();
        unfocusEditorHeader();
      },
      onChanged: () {
        _body.catalog = _emoji.input.catalog;
        _refresh();
      },
    );
    _savedDocument = _body.document;
    _body.addListener(_syncTools);
    _images.addListener(_refresh);
    richFocus.addListener(onRichFocusChanged);
  }

  void _syncTools() {
    final document = _body.document;
    if (!identical(document, _savedDocument)) {
      _savedDocument = document;
      onRichDocumentChanged(document);
      _refresh();
    }
    final paragraph = _body.activeParagraph;
    if (identical(_dictation.controller.editor, paragraph.editingController)) {
      return;
    }
    _emoji.focus.removeListener(onRichFocusChanged);
    _dictation.retarget(paragraph.editingController);
    _emoji.retarget(paragraph.editingController, paragraph.focusNode);
    richFocus.addListener(onRichFocusChanged);
    onRichFocusChanged();
    _refresh();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  bool get _hasBody => _body.document.blocks.any(
    (block) => block is! ParagraphBlock || block.text.trim().isNotEmpty,
  );

  bool get _hasContent =>
      !_images.busy &&
      !_images.hasFailed &&
      (_hasBody || _images.aids.isNotEmpty);

  Future<void> _pickImages() async {
    if (!_canAddImages) return;
    setState(() => _pickingImages = true);
    final before = _images.items.map((item) => item.id).toSet();
    final anchorIndex = _formatting?.activeIndex ?? _body.activeBlockIndex;
    try {
      await _images.pick();
      if (!mounted) return;
      final inserted = [
        for (final item in _images.items)
          if (!before.contains(item.id)) EditorPhoto(item.id),
      ];
      _insertPhotos(anchorIndex, inserted);
    } on ImagePrepException catch (error) {
      if (mounted) AppToast.show(context, error.message);
    } catch (_) {
      if (mounted) AppToast.show(context, '无法打开相册，请重试');
    } finally {
      _pickingImages = false;
      _refresh();
    }
  }

  Future<void> _openCamera() async {
    if (!_canAddImages) return;
    setState(() => _pickingImages = true);
    final attachments = _images;
    final before = attachments.items.map((item) => item.id).toSet();
    final anchorIndex = _formatting?.activeIndex ?? _body.activeBlockIndex;
    _dismissEditorInput();
    try {
      final options = await attachments.cameraUploadOptions(
        preferredContext: richUploadContext,
      );
      if (!mounted) return;
      final sources = await showEditorCamera(
        context,
        source: richCreateCamera?.call() ?? DeviceEditorCameraSource(),
        encodeGif: richEncodeCameraGif ?? const CameraGifEncoder().encode,
        limit: options.limit,
        targetBytes: options.gifBytes,
        allowsGif: options.context.allows('gif'),
      );
      if (sources == null) return;
      if (!mounted || attachments.currentUid() != options.context.uid) {
        for (final uri in sources) {
          attachments.discardSource(uri);
        }
        return;
      }
      attachments.add(sources);
      _insertPhotos(anchorIndex, [
        for (final item in attachments.items)
          if (!before.contains(item.id)) EditorPhoto(item.id),
      ]);
    } on ImagePrepException catch (error) {
      if (mounted) AppToast.show(context, error.message);
    } catch (_) {
      if (mounted) AppToast.show(context, '无法打开相机，请重试');
    } finally {
      _pickingImages = false;
      _refresh();
    }
  }

  void _insertPhotos(int anchorIndex, List<EditorPhoto> photos) {
    if (photos.isEmpty) return;
    _clearImageSelection();
    final blocks = _body.document.blocks;
    final index =
        anchorIndex < blocks.length && blocks[anchorIndex] is ParagraphBlock
        ? anchorIndex
        : _body.activeBlockIndex;
    _changeImages(() {
      final inserted = _body.insertPhotosAfter(index, photos, isGif: _isGif);
      _freshGroups.addAll(inserted.where((block) => block.photos.length > 1));
    });
  }

  R _changeImages<R>(R Function() edit) {
    final result = edit();
    final document = _body.document;
    _freshGroups.removeWhere((group) => !document.blocks.contains(group));
    _images.deferSources({
      ..._pendingDeletedIds,
      ...deferredEditorPhotos(document),
    });
    _formatting?.updateImages(document, _body.activeBlockIndex);
    _refresh();
    return result;
  }

  ComposeImage? _item(EditorPhoto photo) =>
      _images.items.where((item) => item.id == photo.id).firstOrNull;

  bool _isGif(EditorPhoto photo) => _isGifUri(_item(photo)?.uri ?? '');

  bool _isGifUri(String uri) {
    final source = Uri.tryParse(uri);
    final path = source == null
        ? uri
        : source.path.isEmpty
        ? source.host
        : source.path;
    return path.toLowerCase().endsWith('.gif');
  }

  ImageProvider? _imageSource(EditorPhoto photo) {
    final path = _imagePath(photo);
    if (path == null) return null;
    const maxSide = 1440;
    final file = FileImage(File(path));
    final size = _imageSizes[path];
    // ResizeImage rounds the shorter side down. Keep extreme panoramas
    // decodable when fitting them would produce an empty image.
    if (size != null && size.longestSide > size.shortestSide * maxSide) {
      return file;
    }
    return ResizeImage(
      file,
      width: maxSide,
      height: maxSide,
      policy: ResizeImagePolicy.fit,
    );
  }

  String? _imagePath(EditorPhoto photo) {
    final item = _item(photo);
    if (item == null) return null;
    final uri = Uri.tryParse(item.uri);
    return uri?.scheme == 'file' ? uri!.toFilePath() : item.path;
  }

  Size? _intrinsicImageSize(EditorPhoto photo) {
    final path = _imagePath(photo);
    if (path == null) return null;
    return _imageSizes.putIfAbsent(path, () {
      unawaited(_loadImageSize(path));
      return null;
    });
  }

  Future<void> _loadImageSize(String path) async {
    try {
      final size = await editorEncodedImageSize(
        await ImmutableBuffer.fromFilePath(path),
      );
      if (mounted) setState(() => _imageSizes[path] = size);
    } on Exception {
      // Keep the placeholder geometry if the original cannot be read.
    }
  }

  void _dismissEditorInput() {
    _endFormattingKeyboardHandoff();
    FocusManager.instance.primaryFocus?.unfocus();
    _emoji.dismiss();
    _finishCaption();
  }

  void _selectObject(EditorBlock block, [EditorPhoto? member]) {
    _dismissEditorInput();
    _formatting?.deselectText();
    setState(() {
      if (_objectToReveal != block) _objectToReveal = null;
      _selectedObject = block;
      _selectedPhoto = member;
    });
  }

  void _clearImageSelection() {
    if (_selectedObject == null) return;
    setState(() {
      _selectedObject = null;
      _selectedPhoto = null;
      _objectToReveal = null;
    });
  }

  void _closeObjectPanel() {
    if (_draggingObject) return;
    if (_formatting == null) {
      _clearImageSelection();
    } else {
      closeRichFormatting(keyboard: false, keepScroll: true);
    }
  }

  void _bodyTapped() {
    _clearImageSelection();
    _finishCaption();
    _emoji.showKeyboard(requestFocus: false);
  }

  void _openCaption(ImageBlock block) {
    _dismissEditorInput();
    _clearImageSelection();
    closeRichFormatting(keyboard: false, keepScroll: true);
    setState(() => _captionImage = block);
  }

  void _finishCaption() {
    if (_captionImage == null) return;
    setState(() => _captionImage = null);
  }

  void _setCaption(String caption) {
    final image = _captionImage;
    if (image == null) return;
    final updated = image.copyWith(caption: caption);
    _captionImage = updated;
    _body.replaceImage(image, updated);
  }

  void _editSelectedImage(
    ImageBlock previous,
    ImageBlock updated, {
    EditorPhoto? photo,
  }) {
    if (!_body.document.blocks.contains(previous)) return;
    if (_selectedImage == previous) {
      _selectedObject = updated;
      if (_selectedPhoto != null && photo != null) _selectedPhoto = photo;
    }
    if (_captionImage == previous) _captionImage = updated;
    if (_freshGroups.remove(previous)) _freshGroups.add(updated);
    _changeImages(() => _body.replaceImage(previous, updated));
  }

  Future<void> _cropImage(ImageBlock block, EditorPhoto photo) async {
    final image = _imageSource(photo);
    if (image == null) return;
    final crop = await showEditorImageCrop(
      context,
      image: image,
      initialCrop: photo.crop ?? const Rect.fromLTWH(0, 0, 1, 1),
    );
    if (!mounted || crop == null || _selectedImage != block) return;
    final next = EditorPhoto(
      photo.id,
      crop: crop == const Rect.fromLTWH(0, 0, 1, 1) ? null : crop,
    );
    _editSelectedImage(
      block,
      block.copyWith(
        photos: [for (final p in block.photos) p == photo ? next : p],
      ),
      photo: next,
    );
  }

  Future<void> _replacePhoto(ImageBlock block, EditorPhoto photo) async {
    if (_pickingImages) return;
    _pickingImages = true;
    try {
      final uris = await _images.pickSources(1);
      if (uris.isEmpty) return;
      final uri = uris.first;
      if (!mounted || _selectedImage != block) {
        _images.discardSource(uri);
        return;
      }
      final isGif = _isGifUri(uri);
      final item = _images.replace(
        photo.id,
        uri,
        deferred: !isGif && block.layout != ImageLayout.sequential,
      );
      if (item == null) return;
      final replacement = EditorPhoto(item.id);
      if (block.photos.length > 1 && isGif) {
        _replaceMemberWithGif(block, photo, replacement);
        return;
      }
      _editSelectedImage(
        block,
        block.copyWith(
          photos: [for (final p in block.photos) p == photo ? replacement : p],
        ),
        photo: replacement,
      );
    } on ImagePrepException catch (error) {
      if (mounted) AppToast.show(context, error.message);
    } catch (_) {
      if (mounted) AppToast.show(context, '无法替换图片，请重试');
    } finally {
      _pickingImages = false;
    }
  }

  void _splitImage(ImageBlock group, {EditorPhoto? member}) {
    if (_sending) return;
    final index = _body.document.blocks.indexOf(group);
    if (index < 0) return;
    final single = _changeImages(
      () => member == null
          ? _body.splitImage(group)
          : _body.detachImageMember(group, member, index + 1),
    );
    if (single != null) _selectObject(single);
  }

  void _replaceMemberWithGif(
    ImageBlock group,
    EditorPhoto member,
    EditorPhoto gif,
  ) {
    final index = _body.document.blocks.indexOf(group);
    if (index < 0) return;
    final single = _changeImages(
      () => _body.detachImageMember(group, member, index + 1, replacement: gif),
    );
    if (single != null) _selectObject(single);
  }

  void _onObjectDrop(
    EditorBlock source,
    EditorPhoto? member,
    EditorImageDrop drop,
    double? revealOffset,
  ) {
    if (_sending || !_body.document.blocks.contains(source)) return;
    if (drop.delete) {
      _deleteObject(source, member);
      return;
    }
    final target = drop.group;
    final gap = drop.gap;
    final swap = drop.swap;
    final result = _changeImages(
      () => switch (source) {
        ImageBlock() when swap != null && member != null =>
          _body.swapImageMembers(source, member, swap),
        ImageBlock()
            when target != null &&
                !(member == null ? source.photos : [member]).any(_isGif) &&
                !target.photos.any(_isGif) =>
          _body.mergeImages(source, target, member: member),
        ImageBlock() when gap != null && member != null =>
          _body.detachImageMember(source, member, gap),
        _ when gap != null => _body.moveObject(source, gap),
        _ => null,
      },
    );
    if (result != null) {
      _objectToReveal = result;
      _selectObject(result, swap == null ? null : member);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _objectToReveal != result) return;
        if (_ensureObjectVisible()) return;
        final scroll = _scroll.positions.lastOrNull;
        if (scroll == null || revealOffset == null) return;
        // The overview shares block geometry with the editor. Land close
        // enough for its lazy viewport to build the selected row.
        final estimate = revealOffset + EditorTokens.insets.top;
        scroll.jumpTo(
          estimate.clamp(scroll.minScrollExtent, scroll.maxScrollExtent),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _objectToReveal == result) _ensureObjectVisible();
        });
      });
    }
  }

  bool _ensureObjectVisible() {
    final anchor = _activeRevealKey.currentContext;
    if (anchor == null) return false;
    final reduced = MediaQuery.disableAnimationsOf(context);
    unawaited(
      Scrollable.ensureVisible(
        anchor,
        alignment: .14,
        duration: reduced ? Duration.zero : AppMotion.revealDuration,
        curve: AppMotion.revealCurve,
      ),
    );
    return true;
  }

  void _deleteObject(EditorBlock source, EditorPhoto? member) {
    _finishObjectDeletion();
    _closeObjectPanel();
    VoidCallback? undo;
    _changeImages(() {
      undo = _body.deleteObject(
        source,
        member: member,
        canRestoreMemberTo: (image) => !image.photos.any(_isGif),
      );
      if (undo == null || source is! ImageBlock) return;
      final removed = member == null ? source.photos : [member];
      _pendingDeletedIds.addAll(removed.map((photo) => photo.id));
    });
    final restore = undo;
    if (restore == null) return;

    final timer = Timer(_deleteUndoWindow, _finishObjectDeletion);
    _pendingDeletionTimer = timer;
    _dismissDeletionToast = AppToast.show(
      context,
      '已删除',
      duration: _deleteUndoWindow,
      bottom: true,
      actionLabel: '撤销',
      onAction: () {
        if (!mounted || _sending || !timer.isActive) return;
        timer.cancel();
        _pendingDeletionTimer = null;
        _dismissDeletionToast = null;
        _pendingDeletedIds.clear();
        _clearImageSelection();
        _changeImages(restore);
      },
    );
  }

  void _finishObjectDeletion() {
    _pendingDeletionTimer?.cancel();
    _pendingDeletionTimer = null;
    _dismissDeletionToast?.call();
    _dismissDeletionToast = null;
    for (final id in _pendingDeletedIds) {
      _images.remove(id);
    }
    _pendingDeletedIds.clear();
  }

  Widget richDragFade(BuildContext context, Widget child) => AnimatedOpacity(
    opacity: _draggingObject ? 0 : 1,
    duration: MediaQuery.disableAnimationsOf(context)
        ? AppMotion.reducedFade
        : AppMotion.fade,
    curve: AppMotion.contentFadeCurve,
    child: ExcludeFocus(
      excluding: _draggingObject,
      child: ExcludeSemantics(
        excluding: _draggingObject,
        child: IgnorePointer(ignoring: _draggingObject, child: child),
      ),
    ),
  );

  void disposeRichEditor() {
    _images.removeListener(_refresh);
    _finishObjectDeletion();
    richFocus.removeListener(onRichFocusChanged);
    _body.removeListener(_syncTools);
    _emoji.dispose();
    _dictation.dispose();
    _body.dispose();
    _formatting?.dispose();
    _formattingKeyboardTimeout?.cancel();
    _outgoingFormatting?.dispose();
    _outgoingDockHeight.dispose();
    _formattingPanelReady.dispose();
    _keyboardInset.dispose();
    _writingFocus.dispose();
    _scroll.dispose();
  }

  void richUpdateMedia(BuildContext context, {bool deferRefresh = false}) {
    final reserved = _emoji.reservesSpace;
    _emoji.updateMedia(context);
    if (deferRefresh && reserved != _emoji.reservesSpace) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    }
    _updateKeyboardInset(MediaQuery.viewInsetsOf(context).bottom);
  }

  Widget richFormatUndo() =>
      BlockEditorFormatUndo(controller: _body, enabled: richToolsEnabled);

  void richTapHeader() {
    _clearImageSelection();
    _finishCaption();
    _emoji.showKeyboard(requestFocus: false);
  }

  bool get _canAddImages =>
      richToolsEnabled &&
      !_pickingImages &&
      !_images.busy &&
      _images.remaining > 0;

  Widget richToolbar(BuildContext context, {Widget? send}) {
    final toolsEnabled = richToolsEnabled;
    final voiceEnabled = richVoiceEnabled;
    final writing = richWriting;
    final t = AppTokens.of(context);
    return ComposerToolStrip(
      formatting: writing
          ? ParagraphTypeTool(
              type: _body.activeParagraph.block.type,
              enabled: toolsEnabled,
              onTypeSelected: _body.setParagraphType,
              onDrawerOpenedByPress: _formattingTutorial.markPressLearned,
              onTap: _openFormatting,
            )
          : PressHighlight(
              semanticLabel: '回到键盘',
              onTap: toolsEnabled ? () => closeRichFormatting() : null,
              borderRadius: BorderRadius.circular(ComposerTokens.toolRadius),
              child: SizedBox.square(
                dimension: ComposerTokens.tool,
                child: Icon(Icons.keyboard_outlined, size: 22, color: t.accent),
              ),
            ),
      leading: _emoji.tool(enabled: toolsEnabled && writing),
      voice: writing ? _dictation.bar(enabled: voiceEnabled) : null,
      voiceActive: _dictation.barExpanded,
      image: !richImagesEnabled
          ? null
          : ComposerImageTool(
              key: const ValueKey('attachment-add'),
              onPressed: _canAddImages ? _pickImages : null,
              onCamera: _openCamera,
              semanticLabel: _images.remaining > 0
                  ? '添加图片'
                  : '最多 ${_images.limit} 张图片',
            ),
      send: send,
    );
  }

  Widget richDock(BuildContext context) {
    final selected = _selectedObject;
    final formatting = _formatting;
    final toolsEnabled = richToolsEnabled;
    if (selected != null) {
      return richDragFade(
        context,
        SafeArea(top: false, child: _objectPanel(selected, toolsEnabled)),
      );
    }
    if ((formatting ?? _outgoingFormatting) case final session?) {
      final dock = _formattingDock(
        session,
        enabled: toolsEnabled,
        height: _outgoingDockHeight.value,
        // This context is outside the sheet, which consumes bottom padding
        // along with the inset. Keep the dock's fully revealed height.
        mergedBottomPadding: formatting != null && _mergeFormattingWithIme
            ? MediaQuery.viewPaddingOf(context).bottom
            : null,
      );
      return richDragFade(
        context,
        ValueListenableBuilder<double?>(
          valueListenable: _outgoingDockHeight,
          child: dock,
          builder: (context, height, child) =>
              formatting != null || height != null
              ? child!
              : _emojiDock(toolsEnabled),
        ),
      );
    }
    return richDragFade(context, _emojiDock(toolsEnabled));
  }

  Widget _emojiDock(bool enabled) => ValueListenableBuilder<double>(
    valueListenable: _keyboardInset,
    builder: (context, _, _) => _emoji.dock(context, enabled: enabled),
  );

  Widget richDragRegion({required String title, required Widget content}) {
    return EditorImageDragRegion(
      document: _body.document,
      title: title,
      image: _imageSource,
      intrinsicSize: _intrinsicImageSize,
      topStatusLink: _dragStatusLink,
      sourceScrollOffset: () => _scroll.positions.lastOrNull?.pixels ?? 0,
      onDragChanged: (active) {
        if (mounted) setState(() => _draggingObject = active);
      },
      canMerge: (source, member, target) =>
          !(member == null ? source.photos : [member]).any(_isGif) &&
          !target.photos.any(_isGif),
      onLift: _dismissEditorInput,
      onReturn: _selectObject,
      onDrop: (source, photo, drop, revealOffset) {
        _formattingTutorial.markDragLearned();
        _onObjectDrop(source, photo, drop, revealOffset);
      },
      child: content,
    );
  }

  Widget _formattingDock(
    FormattingSession session, {
    required bool enabled,
    double? height,
    required double? mergedBottomPadding,
  }) {
    // Keep the same panel and its painted layer when it becomes outgoing.
    final previous = _formattingTools;
    final tools =
        previous != null &&
            identical(previous.session, session) &&
            previous.enabled == enabled
        ? previous
        : _formattingTools = FormattingPanel(
            session: session,
            enabled: enabled,
            rememberedChoices: _rememberedFormats,
          );
    final outgoing = height != null;
    final mergeWithIme = mergedBottomPadding != null;
    final reservesIme = richReservesOutgoingIme;
    final panel = RepaintBoundary(
      key: _formattingPanelBox,
      child: SafeArea(
        top: false,
        minimum: EdgeInsets.only(bottom: mergedBottomPadding ?? 0),
        child: ValueListenableBuilder<bool>(
          valueListenable: _formattingPanelReady,
          child: tools,
          builder: (context, ready, child) =>
              outgoing ||
                  ready ||
                  (compactRichEditor
                          ? MediaQuery.viewInsetsOf(context).bottom
                          : _keyboardInset.value) <
                      FormattingPanel.height
              ? child!
              : SizedBox(height: FormattingPanel.height),
        ),
      ),
    );
    final dock = OverflowBox(
      alignment: Alignment.topCenter,
      fit: OverflowBoxFit.deferToChild,
      minHeight: height,
      // A compact dock can regain its bottom safe area if a previous
      // keyboard finishes hiding after the handoff starts.
      maxHeight: mergeWithIme || (outgoing && compactRichEditor)
          ? double.infinity
          : height,
      child: ExcludeSemantics(
        excluding: outgoing,
        child: ExcludeFocus(
          excluding: outgoing,
          child: IgnorePointer(ignoring: outgoing, child: panel),
        ),
      ),
    );
    final dockHeight = mergedBottomPadding == null
        ? height
        : FormattingPanel.height + mergedBottomPadding;
    return ValueListenableBuilder<double>(
      valueListenable: _keyboardInset,
      child: mergeWithIme
          ? dock
          : ClipRect(
              clipBehavior: outgoing ? Clip.hardEdge : Clip.none,
              clipper: height != null && reservesIme
                  ? _OutgoingFormattingClipper(_keyboardInset, height)
                  : null,
              child: dock,
            ),
      builder: (context, inset, child) {
        if (dockHeight == null) return SizedBox(child: child);
        // If the viewport already consumes the IME, the dock reserves only
        // its visible part. Otherwise the dock reserves and clips both areas.
        final reserved = reservesIme
            ? math.max(dockHeight, inset)
            : math.max(0.0, dockHeight - inset);
        return SizedBox(
          height: reserved,
          child: mergeWithIme
              ? ClipRect(
                  clipBehavior: inset > 0 ? Clip.hardEdge : Clip.none,
                  child: child,
                )
              : child,
        );
      },
    );
  }

  Widget _objectPanel(EditorBlock block, bool enabled) {
    final image = _selectedImage;
    final member = _selectedPhoto;
    final photo =
        member ?? (image?.photos.length == 1 ? image!.photos.single : null);
    return EditorObjectPanel(
      block: block,
      member: member,
      enabled: enabled,
      tutorial: _formattingTutorial,
      source: _imageSource,
      intrinsicSize: _intrinsicImageSize,
      onClose: _closeObjectPanel,
      onCrop:
          image == null ||
              photo == null ||
              _isGif(photo) ||
              _imageSource(photo) == null
          ? null
          : () => _cropImage(image, photo),
      onLayoutChanged: image == null
          ? null
          : (layout) =>
                _editSelectedImage(image, image.copyWith(layout: layout)),
      onReplace: image == null || photo == null
          ? null
          : () => _replacePhoto(image, photo),
      onSplit: image == null ? null : () => _splitImage(image),
      onRemove: image == null || member == null
          ? null
          : () => _splitImage(image, member: member),
      onDelete: () => _deleteObject(block, member),
    );
  }

  Widget _imageView(ImageBlock block, GlobalKey revealKey) {
    final visible = identical(revealKey, _activeRevealKey);
    final selected = visible && identical(_selectedObject, block);
    final member = selected ? _selectedPhoto : null;
    final reveal = visible && identical(_objectToReveal, block);
    final enabled = visible && !_sending && !_dictation.active;
    return EditorImageView(
      key: reveal && member == null ? revealKey : null,
      block: block,
      source: _imageSource,
      intrinsicSize: _intrinsicImageSize,
      items: {for (final item in _images.items) item.id: item},
      selected: selected,
      selectedPhoto: member?.id,
      memberRevealKey: reveal && member != null ? revealKey : null,
      enabled: enabled,
      bounceLayoutTag: visible && _freshGroups.contains(block),
      onLayoutTagSettled: () => _freshGroups.remove(block),
      onSelect: (member) => _selectObject(block, member),
      onCaption: () => _openCaption(block),
      onLayoutChanged: (layout) =>
          _editSelectedImage(block, block.copyWith(layout: layout)),
      onRetry: _images.retry,
      captionField: visible && identical(_captionImage, block)
          ? EditorImageCaptionField(
              caption: block.caption ?? '',
              onChanged: _setCaption,
              onDone: _finishCaption,
            )
          : null,
    );
  }

  Widget _dividerView(
    BuildContext context,
    DividerBlock block,
    int index,
    GlobalKey revealKey,
  ) {
    final t = AppTokens.of(context);
    final visible = identical(revealKey, _activeRevealKey);
    final selected = visible && identical(_selectedObject, block);
    final radius = BorderRadius.circular(EditorObjectTokens.dividerRadius);
    final enabled = visible && !_sending && !_dictation.active;
    final content = TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: selected ? t.accentFill : Colors.transparent),
      duration: MediaQuery.disableAnimationsOf(context)
          ? AppMotion.reducedFade
          : AppMotion.fade,
      builder: (_, color, child) => DecoratedBox(
        decoration: BoxDecoration(color: color, borderRadius: radius),
        child: child,
      ),
      child: Center(
        child: SizedBox(
          height: 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? t.accent : t.text3.withValues(alpha: .55),
              borderRadius: radius,
            ),
            child: const SizedBox(width: double.infinity),
          ),
        ),
      ),
    );
    return Padding(
      key: visible && identical(_objectToReveal, block) ? revealKey : null,
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        height: 32,
        child: !enabled
            ? content
            : EditorObjectPress(
                selected: selected,
                radius: EditorObjectTokens.dividerRadius,
                outline: false,
                builder: (_, press) => EditorObjectGesture(
                  key: ValueKey('editor-divider-$index'),
                  block: block,
                  press: press,
                  label: '分隔线',
                  selected: selected,
                  onTap: () => _selectObject(block),
                  child: content,
                ),
              ),
      ),
    );
  }

  final _formattingSurfaceKey = GlobalKey<State<FormattingSurface>>();

  void _tapDocumentEnd() {
    final formatting = _formatting;
    if (formatting != null) {
      final blocks = formatting.display.value.blocks;
      formatting.tap(
        blocks.length - 1,
        (blocks.last as ParagraphBlock).text.length,
        affinity: TextAffinity.upstream,
      );
      closeRichFormatting(keepScroll: true);
    } else {
      _body.placeCaretAtEnd();
      richRestoreKeyboard();
      _bodyTapped();
    }
  }

  Widget richEditorScroll(
    BuildContext context, {
    Widget? header,
    Widget? status,
    String hintText = '从这里开始分享',
  }) {
    final t = AppTokens.of(context);
    final formatting = _formatting;
    final insets = compactRichEditor
        ? ComposerTokens.editorPadding
        : EditorTokens.insets.copyWith(bottom: 0);
    final horizontal = insets.copyWith(top: 0, bottom: 0);
    if (formatting == null || _writingSliver == null) {
      _writingSliver = Focus.withExternalFocusNode(
        focusNode: _writingFocus,
        includeSemantics: false,
        child: SliverPadding(
          padding: horizontal,
          sliver: BlockEditor(
            controller: _body,
            enabled: compactRichEditor || !_sending,
            readOnly: compactRichEditor && _sending,
            showFormatUndo: false,
            dictation: _dictation.controller,
            hintText: hintText,
            canvasKey: compactRichEditor
                ? const ValueKey('composer-canvas')
                : null,
            minHeight: compactRichEditor ? ComposerTokens.editorMinHeight : 0,
            onTap: _bodyTapped,
            style: EditorTokens.body.copyWith(color: t.text),
            imageBuilder: (_, block, _) => _imageView(block, _writingRevealKey),
            dividerBuilder: (context, block, index) =>
                _dividerView(context, block, index, _writingRevealKey),
          ),
        ),
      );
    }
    final scrollView = CustomScrollView(
      controller: _scroll,
      shrinkWrap: compactRichEditor,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(
            top: formatting == null || header != null ? insets.top : 0,
            bottom: formatting == null ? insets.bottom : 0,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (header != null)
                SliverPadding(
                  padding: horizontal,
                  sliver: SliverToBoxAdapter(child: header),
                ),
              _WritingSliver(
                offstage: formatting != null,
                sliver: TickerMode(
                  enabled: formatting == null,
                  child: _writingSliver!,
                ),
              ),
              if (formatting != null)
                FormattingSurface(
                  key: _formattingSurfaceKey,
                  session: formatting,
                  enabled: !_sending,
                  horizontalPadding: AppSpace.screen,
                  style: EditorTokens.body.copyWith(color: t.text),
                  imageBuilder: (_, block, _) =>
                      _imageView(block, _formattingRevealKey),
                  dividerBuilder: (context, block, index) =>
                      _dividerView(context, block, index, _formattingRevealKey),
                  hideCaret: _selectedObject != null,
                  onEndTap: _tapDocumentEnd,
                  onParagraphTap: () {
                    if (_selectedObject != null) {
                      closeRichFormatting(keepScroll: true);
                    }
                  },
                ),
              if (status != null)
                SliverPadding(
                  padding: horizontal,
                  sliver: SliverToBoxAdapter(child: status),
                ),
            ],
          ),
        ),
        if (!compactRichEditor)
          SliverFillRemaining(
            hasScrollBody: false,
            child: ImmediateTapTarget(
              enabled: formatting == null && !_sending && !_dictation.active,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: _sending || _dictation.active ? null : _tapDocumentEnd,
                child: SizedBox(height: EditorTokens.insets.bottom),
              ),
            ),
          ),
      ],
    );
    return FormattingSurface.withGripTargets(
      surfaceKey: _formattingSurfaceKey,
      enabled: formatting != null,
      child: !compactRichEditor
          ? scrollView
          : ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: formatting == null
                    ? ComposerTokens.editorMinHeight + insets.vertical
                    : 0,
              ),
              child: scrollView,
            ),
    );
  }
}

/// Keeps the laid-out EditableText available to reconnect during the tap.
/// Formatting owns the viewport while the writing sliver is hidden.
class _WritingSliver extends SliverOffstage {
  const _WritingSliver({required super.offstage, required super.sliver});

  @override
  RenderSliverOffstage createRenderObject(BuildContext context) =>
      _RenderWritingSliver(offstage: offstage);
}

class _RenderWritingSliver extends RenderSliverOffstage {
  _RenderWritingSliver({required super.offstage});

  SliverConstraints? _writingConstraints;

  @override
  void performLayout() {
    if (offstage) {
      // Retain the writing viewport's constraints while formatting owns the
      // available space. Actual editor changes can still invalidate layout.
      child!.layout(_writingConstraints ?? constraints, parentUsesSize: true);
      geometry = SliverGeometry.zero;
    } else {
      _writingConstraints = constraints;
      super.performLayout();
    }
  }
}

class _OutgoingFormattingClipper extends CustomClipper<Rect> {
  _OutgoingFormattingClipper(this.inset, this.height) : super(reclip: inset);

  final ValueListenable<double> inset;
  final double height;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, math.max(0, height - inset.value));

  @override
  bool shouldReclip(_OutgoingFormattingClipper oldClipper) =>
      oldClipper.height != height || oldClipper.inset != inset;
}
