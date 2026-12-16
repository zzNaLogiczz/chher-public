/// Shared reply and comment editor, including draft and submission state.
library;

import 'dart:async';
import '../data/smiley_store.dart';
import '../design/composer_tokens.dart';
import '../design/motion.dart';
import '../design/sheet_tokens.dart';
import '../editor/editor_camera_page.dart' show EditorGifEncoder;
import '../editor/editor_camera_source.dart';
import '../editor/editor_document.dart';
import '../editor/editor_draft.dart';
import '../editor/formatting_tutorial.dart';
import '../editor/rich_editor_host.dart';
import '../ui/sheet_scaffold.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:smooth_sheets/smooth_sheets.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/tokens.dart';
import 'package:flutter/services.dart';
import '../ui/quote.dart';
import '../ui/app_button.dart';
import '../models/models.dart';
import '../attachments/attachment_controller.dart';
import '../pages/web_post_page.dart';
import 'attachment_bar.dart';
import 'composer/composer_dictation_binding.dart';
import 'composer/composer_editor.dart';
import 'composer/composer_panel.dart';
import 'composer/composer_tool_strip.dart';
import 'composer/composer_emoji_input.dart';
import 'composer/smiley_editing_controller.dart';

Future<PostResult?> showExpressiveComposerRoute(
  BuildContext context, {
  required WidgetBuilder builder,
  bool docked = false,
}) {
  final t = AppTokens.of(context);
  return Navigator.of(context).push(
    AppSheetRoute<PostResult>(
      builder: builder,
      barrierColor: t.scrim,
      barrierLabel: '关闭编辑',
      reduced: MediaQuery.disableAnimationsOf(context),
      holdViewInsetsOnExit: true,
      docked: docked,
    ),
  );
}

enum _ComposePhase { idle, sending, success, failure }

enum _FormattingIme { inactive, restoring, shown }

class RichComposerReply {
  const RichComposerReply({
    required this.draft,
    required this.onChanged,
    required this.onSubmit,
    required this.onSent,
    this.createCamera,
    this.encodeCameraGif,
    this.tutorial,
  });

  final EditorDraft draft;
  final ValueChanged<EditorDocument> onChanged;
  final Future<PostResult> Function(String, List<String>) onSubmit;
  final Future<void> Function() onSent;
  final EditorCameraSource Function()? createCamera;
  final EditorGifEncoder? encodeCameraGif;
  final FormattingTutorial? tutorial;
}

class ExpressiveComposer extends StatefulWidget {
  final String title;
  final String hintText;
  final String initialText;
  final bool expandableQuote;
  final String? contextLine;
  final bool showReplyIcon;
  final bool emojiAvailable;
  final SmileyStore? smilies;
  final String unknownActionLabel;
  final Future<PostResult> Function(String)? onSubmit;
  final ValueChanged<String>? onDraftChanged;
  final Future<void> Function()? onLogin;

  /// 可上传图片时提供;为 null 时不显示图片栏
  final AttachmentController? attachments;
  final RichComposerReply? richReply;

  const ExpressiveComposer({
    super.key,
    required this.title,
    required this.hintText,
    this.onSubmit,
    this.initialText = '',
    this.expandableQuote = false,
    this.contextLine,
    this.showReplyIcon = false,
    this.emojiAvailable = true,
    this.smilies,
    this.unknownActionLabel = '返回阅读确认',
    this.onDraftChanged,
    this.onLogin,
    this.attachments,
    this.richReply,
  }) : assert((onSubmit == null) != (richReply == null));

  @override
  State<ExpressiveComposer> createState() => _ExpressiveComposerState();
}

class _ExpressiveComposerState extends State<ExpressiveComposer>
    with SingleTickerProviderStateMixin, RichEditorHost<ExpressiveComposer> {
  late final _plainFocus = FocusNode();
  final _hasText = ValueNotifier<bool>(false);
  late final _input = SmileyEditingController(text: widget.initialText);
  ComposerEmojiInput? _plainEmoji;
  late final ComposerDictationBinding _plainDictation;
  RichComposerReply? get _rich => widget.richReply;
  bool get _isRich => _rich != null;
  FocusNode get _focus => _isRich ? richFocus : _plainFocus;
  ComposerEmojiInput? get _emoji => _isRich ? richEmoji : _plainEmoji;
  ComposerDictationBinding get _dictation =>
      _isRich ? richDictation : _plainDictation;

  @override
  AttachmentController get richAttachments => _rich!.draft.images;
  @override
  bool get richReadOnly => _busy;
  @override
  bool get compactRichEditor => true;
  // Insets can keep rising after the outgoing dock has been released.
  @override
  bool get richUsingRestoredFormattingIme =>
      _formattingIme != _FormattingIme.inactive;
  @override
  bool get richImagesEnabled => richAttachments.limit > 0;
  @override
  EditorCameraSource Function()? get richCreateCamera => _rich?.createCamera;
  @override
  EditorGifEncoder? get richEncodeCameraGif => _rich?.encodeCameraGif;
  @override
  UploadContext? get richUploadContext => richAttachments.uploadContext;
  @override
  SmileyStore get richSmilies => widget.smilies ?? super.richSmilies;
  @override
  FormattingTutorial get richTutorial => _rich?.tutorial ?? super.richTutorial;
  @override
  void onRichDocumentChanged(EditorDocument document) =>
      _rich!.onChanged(document);
  @override
  void onRichFocusChanged() {
    _syncCurrentNativeBack();
    if (richFormatting ||
        _formattingIme == _FormattingIme.inactive ||
        richFocus.hasFocus) {
      return;
    }
    // Retargeting the caret can switch focus between editor paragraphs.
    scheduleMicrotask(() {
      if (mounted &&
          _formattingIme != _FormattingIme.inactive &&
          richFocus.parent != null &&
          !richFocus.hasFocus) {
        setState(() {
          _formattingIme = _keyboardVisible
              ? _FormattingIme.shown
              : _FormattingIme.inactive;
        });
      }
    });
  }

  @override
  void onRichFormattingClosed({required bool restoreKeyboard}) {
    _formattingIme = restoreKeyboard
        ? _FormattingIme.restoring
        : _FormattingIme.inactive;
  }

  late String _lastText = widget.initialText;
  _ComposePhase _phase = _ComposePhase.idle;
  PostResult? _failure;
  static const _backChannel = MethodChannel('chh/composer_back');
  // Outgoing sheets remain mounted during their exit animation. Only the
  // current owner may release the platform callback.
  static _ExpressiveComposerState? _nativeBackOwner;
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  double _keyboardInset = 0;
  bool get _keyboardVisible => _keyboardInset > 0;
  _FormattingIme _formattingIme = _FormattingIme.inactive;

  /// 成功后对勾的停留:用动画计时而不是裸定时器,停留期间按帧推进
  late final AnimationController _successHold;

  bool get _busy =>
      _phase == _ComposePhase.sending || _phase == _ComposePhase.success;
  bool get _uncertain => _failure?.kind == PostResultKind.unknown;

  /// 有字或有已上传的图都可以发;图片还在处理或有失败未处理时先不发
  bool get _canSend {
    if (_isRich) return !richPicking && !richDragging && richHasContent;
    final images = widget.attachments;
    if (images != null && (images.busy || images.hasFailed)) return false;
    return _hasText.value || (images?.aids.isNotEmpty ?? false);
  }

  @override
  void initState() {
    super.initState();
    // 在 initState 创建:若留到 dispose 才惰性创建,会在已失效的元素上找 TickerMode
    _successHold = AnimationController(vsync: this);
    if (_rich case final reply?) {
      initializeRichEditor(reply.draft.document);
      unawaited(richTutorial.load());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) != false) {
          richRestoreKeyboard();
        }
      });
      return;
    }
    _hasText.value = _input.text.trim().isNotEmpty;
    _input.addListener(_textChanged);
    _plainDictation = ComposerDictationBinding(
      editor: _input,
      onChanged: () => setState(() {}),
    );
    _focus.addListener(_syncCurrentNativeBack);
    if (widget.emojiAvailable) {
      _plainEmoji = ComposerEmojiInput(
        input: _input,
        focus: _focus,
        store: widget.smilies ?? smileyStore,
        onChanged: _emojiChanged,
      );
    }
  }

  void _emojiChanged() => setState(() {});

  void _updateKeyboardMedia(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    // If Aa was closed mid-hide, a zero from the previous keyboard can arrive
    // before the restored keyboard begins to rise.
    if (_formattingIme == _FormattingIme.restoring && inset > _keyboardInset) {
      _formattingIme = _FormattingIme.shown;
    } else if (_formattingIme == _FormattingIme.shown && inset == 0) {
      _formattingIme = _FormattingIme.inactive;
    }
    _keyboardInset = inset;
    if (_isRich) {
      richUpdateMedia(context);
    } else {
      _emoji?.updateMedia(context);
    }
  }

  void _syncCurrentNativeBack() {
    _syncNativeBack(
      (_focus.hasFocus || _keyboardVisible || _emoji?.isOpen == true) &&
          ModalRoute.isCurrentOf(context) == true,
    );
  }

  void _syncNativeBack(bool enabled) {
    if (!_android) return;
    if (enabled) {
      if (identical(_nativeBackOwner, this)) return;
      _nativeBackOwner = this;
      _backChannel.setMethodCallHandler((call) async {
        if (call.method == 'back' &&
            mounted &&
            identical(_nativeBackOwner, this) &&
            ModalRoute.of(context)?.isCurrent == true &&
            !_busy) {
          if (_emoji?.isOpen == true) {
            _emoji!.dismiss();
          } else {
            await Navigator.of(context).maybePop();
          }
        }
      });
    } else {
      if (!identical(_nativeBackOwner, this)) return;
      _nativeBackOwner = null;
      _backChannel.setMethodCallHandler(null);
    }
    unawaited(
      _backChannel
          .invokeMethod<void>('setEnabled', enabled)
          .catchError(
            (
              Object _,
            ) {}, // Other platforms and old hosts retain normal route back.
          ),
    );
  }

  void _textChanged() {
    if (_lastText == _input.text) return;
    _lastText = _input.text;
    widget.onDraftChanged?.call(_input.text);
    final filled = _input.text.trim().isNotEmpty;
    if (_hasText.value != filled) _hasText.value = filled;
  }

  void _close([PostResult? result]) {
    if (_busy || richDragging || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    Navigator.of(context).pop(result);
  }

  Future<void> _send() async {
    if (_busy || _dictation.active || _uncertain || !_canSend) return;
    _dictation.controller.dismissReview();
    setState(() {
      _phase = _ComposePhase.sending;
      _failure = null;
    });
    try {
      var result = await _submitBody();
      if (!mounted) return;
      // 站点要求人机验证:转到站点页面完成,结果照常处理
      result = await completeOnWeb(context, result);
      if (!mounted) return;
      if (result.isSuccess) {
        // This state is entered only after a confirmed response from onSubmit.
        if (_rich case final reply?) {
          await reply.onSent();
          if (!mounted) return;
        } else {
          widget.onDraftChanged?.call('');
        }
        HapticFeedback.lightImpact();
        setState(() => _phase = _ComposePhase.success);
        // 对勾停留片刻再收起,让"已发送"被看见(规格 §6.3)
        final delay = MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.successHold;
        _successHold
          ..duration = delay
          ..forward(from: 0).whenComplete(() {
            if (mounted) Navigator.of(context).pop(result);
          });
      } else {
        setState(() {
          _phase = _ComposePhase.failure;
          _failure = result;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _ComposePhase.failure;
        _failure = const PostResult(
          PostResultKind.unknown,
          '暂时无法确认发送结果，内容已保留。请先返回阅读确认。',
        );
      });
    }
  }

  Future<PostResult> _submitBody() async {
    final reply = _rich;
    if (reply == null) return widget.onSubmit!(_input.text.trim());
    if (richEditingCaption) FocusManager.instance.primaryFocus?.unfocus();
    return reply.draft.imageSubmission.submit(
      richDocument,
      active: () => mounted,
      send: reply.onSubmit,
    );
  }

  String _failureMessage(PostResult result) => switch (result.kind) {
    PostResultKind.loginRequired => '请先登录，内容已保留',
    PostResultKind.permissionDenied => '没有发布权限，内容已保留',
    PostResultKind.unknown => '提交状态未知，内容已保留。请先返回确认。',
    _ => result.message.isEmpty ? '暂时无法发送，内容已保留' : result.message,
  };

  @override
  void dispose() {
    _syncNativeBack(false);
    _successHold.dispose();
    if (_isRich) {
      disposeRichEditor();
    } else {
      _focus.removeListener(_syncCurrentNativeBack);
      _emoji?.dispose();
      _dictation.dispose();
      _input.dispose();
      _focus.dispose();
    }
    _hasText.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasViewport =
        context.findAncestorWidgetOfExactType<SheetViewport>() != null;
    (bool, bool)? previous;
    Widget? content;
    return Builder(
      builder: (mediaContext) {
        _updateKeyboardMedia(mediaContext);
        _syncCurrentNativeBack();
        final writingImeVisible =
            _android &&
            _keyboardVisible &&
            (_isRich ? richWriting : _focus.hasFocus);
        final state = (
          _isRich ? richInputDocked : _emoji?.reservesSpace ?? false,
          _formattingIme != _FormattingIme.inactive && !richFormatting,
        );
        // Pixel-by-pixel inset updates belong to the viewport and dock.
        // Keep the panel widgets stable while their interaction state is stable.
        if (!_isRich || state != previous) {
          previous = state;
          content = _buildSheet(context);
        }
        final sheet = _withBackHandling(content!, writingImeVisible);
        if (hasViewport) return sheet;
        return SheetViewport(
          padding: EdgeInsets.only(
            top:
                MediaQuery.viewPaddingOf(mediaContext).top +
                AppSheetTokens.composerTop,
            bottom: MediaQuery.viewInsetsOf(mediaContext).bottom,
          ),
          child: sheet,
        );
      },
    );
  }

  Widget _buildSheet(BuildContext context) {
    final t = AppTokens.of(context);
    final emoji = _emoji;
    final rich = _isRich;
    final panel = ComposerPanel(
      title: widget.title,
      showReplyIcon: widget.showReplyIcon,
      contextLine: widget.contextLine,
      onOpenContext: !_busy && widget.expandableQuote ? _openContext : null,
      onClose: _busy || richDragging ? null : _close,
      inputDocked: rich ? richInputDocked : emoji?.reservesSpace ?? false,
      forceFullHeight: rich && (richFormatting || richDragging),
      keepExpandedForKeyboard:
          _formattingIme != _FormattingIme.inactive && !richFormatting,
      draggingObject: richDragging,
      wrapHeader: !rich
          ? null
          : (header) => CompositedTransformTarget(
              link: richDragStatusLink,
              child: richDragFade(context, header),
            ),
      editor: rich
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (richWriting) richDragFade(context, richFormatUndo()),
                Flexible(
                  child: Visibility(
                    visible: !richDragging,
                    maintainState: true,
                    maintainAnimation: true,
                    maintainSize: true,
                    child: richEditorScroll(context, hintText: widget.hintText),
                  ),
                ),
              ],
            )
          : ComposerEditor(
              fieldKey: const ValueKey('composer-canvas'),
              controller: _input,
              dictation: _dictation.controller,
              focusNode: _focus,
              hintText: widget.hintText,
              notifyOnUserEntry: true,
              autofocus: true,
              readOnly: _busy,
              onTap: _dictation.active ? null : emoji?.showKeyboard,
              textCapitalization: TextCapitalization.sentences,
            ),
      attachments: widget.attachments == null
          ? null
          : AttachmentBar(
              controller: widget.attachments!,
              enabled: !_busy && !_dictation.active,
              showAdd: false,
            ),
      status: rich && richDragging ? null : _footer(t),
      voiceStatus: rich
          ? richDragFade(context, _dictation.status(enabled: richVoiceEnabled))
          : _dictation.status(enabled: !_busy),
      dictation: _dictation.controller,
      toolbar: rich
          ? richDragFade(
              context,
              TextFieldTapRegion(
                child: richToolbar(context, send: _sendButton()),
              ),
            )
          : _toolStrip(),
      editorDock: rich ? richDock(context) : null,
      outgoingDockHeight: rich ? richOutgoingDockHeight : null,
    );
    return Sheet(
      dragConfiguration: SheetDragConfiguration.disabled,
      child: _dictation.scope(
        enabled: !_busy,
        rich
            ? richDragRegion(title: '', content: panel)
            : emoji == null
            ? panel
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: panel),
                  emoji.dock(context, enabled: !_busy && !_dictation.active),
                ],
              ),
      ),
    );
  }

  Widget _withBackHandling(Widget sheet, bool writingImeVisible) {
    final emoji = _emoji;
    final canDismiss =
        !_busy && !richDragging && !richFormatting && emoji?.isOpen != true;
    if (ModalRoute.of(context) case final AppSheetRoute<PostResult> route) {
      // The scrim is an explicit dismissal, like the Cancel button.
      route.onBarrierDismiss = canDismiss && writingImeVisible ? _close : null;
    }
    return PopScope<PostResult>(
      canPop: canDismiss && !writingImeVisible,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _syncNativeBack(false);
        } else if (!_busy && emoji?.isOpen == true) {
          emoji!.dismiss();
        } else if (!_busy && richFormatting && !richDragging) {
          closeRichFormatting(keyboard: false);
        } else if (canDismiss && writingImeVisible) {
          if (_formattingIme == _FormattingIme.restoring) {
            _formattingIme = _FormattingIme.shown;
          }
          // Android can forward Back to Flutter as it hides the IME.
          unawaited(
            SystemChannels.textInput.invokeMethod<void>('TextInput.hide'),
          );
        }
      },
      child: sheet,
    );
  }

  void _openContext() {
    showAppSheet<void>(
      context,
      builder: (_) => SheetScaffold(
        title: '引用评论',
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: ComposerTokens.editorInset,
          ),
          child: QuoteView(author: widget.title, text: widget.contextLine!),
        ),
      ),
    );
  }

  Widget _toolStrip() => ListenableBuilder(
    listenable: Listenable.merge([_hasText, ?widget.attachments]),
    builder: (context, _) {
      final images = widget.attachments;
      return ComposerToolStrip(
        leading: _emoji?.tool(enabled: !_busy && !_dictation.active),
        voice: _dictation.bar(enabled: !_busy),
        voiceActive: _dictation.barExpanded,
        image: images == null
            ? null
            : ComposerImageTool(
                key: const ValueKey('attachment-add'),
                onPressed: !_busy && !_dictation.active && images.remaining > 0
                    ? images.pick
                    : null,
                semanticLabel: images.remaining > 0
                    ? '添加图片'
                    : '最多 ${images.limit} 张图片',
              ),
        send: _sendButton(),
      );
    },
  );

  Widget _sendButton() => AppButton(
    key: const ValueKey('composer-send'),
    // 文字随状态变化,忙碌与成功时在同一个胶囊里变形
    label: switch (_phase) {
      _ComposePhase.success => '已发送',
      _ComposePhase.sending => '发送中',
      _ComposePhase.failure when !_uncertain => '重试发送',
      _ => '发送',
    },
    variant: AppButtonVariant.composerSend,
    state: switch (_phase) {
      _ComposePhase.sending => AppButtonState.busy,
      _ComposePhase.success => AppButtonState.success,
      _ => AppButtonState.idle,
    },
    onPressed: _busy || _dictation.active || _uncertain || !_canSend
        ? null
        : _send,
  );

  /// 底部只在失败、需要登录或结果未知时出现,说明状态与下一步;草稿保留
  Widget? _footer(AppTokens t) {
    final failure = _failure;
    if (failure == null) return null;
    return Padding(
      padding: ComposerTokens.statusPadding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                SolarIconsBold.dangerTriangle,
                color: t.red,
                size: ComposerTokens.statusIcon,
              ),
              const SizedBox(width: ComposerTokens.statusIconGap),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _failureMessage(failure),
                    style: ComposerTokens.statusText.copyWith(color: t.red),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: ComposerTokens.statusActionGap),
          if (failure.kind == PostResultKind.loginRequired &&
              widget.onLogin != null)
            AppButton(
              label: '登录',
              variant: AppButtonVariant.plain,
              onPressed: widget.onLogin,
            ),
          if (_uncertain)
            AppButton(
              label: widget.unknownActionLabel,
              variant: AppButtonVariant.plain,
              onPressed: () => _close(failure),
            ),
        ],
      ),
    );
  }
}
