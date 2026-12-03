/// 论坛回复使用统一的贴边写作面板，草稿按目标隔离。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/smiley_store.dart';
import '../di.dart' show currentPostUid;
import '../editor/editor_bbcode.dart';
import '../editor/editor_camera_page.dart' show EditorGifEncoder;
import '../editor/editor_camera_source.dart';
import '../editor/editor_document.dart';
import '../editor/editor_draft.dart';
import '../editor/formatting_tutorial.dart';
import '../editor/thread_draft_store.dart';
import '../ui/feedback.dart';
import '../models/models.dart' show PostResult, PostResultKind;
import '../attachments/attachment_controller.dart';
import 'expressive_composer.dart';

typedef RichReplySubmitter =
    Future<PostResult> Function(String message, List<String> images);

class ComposerSheet extends StatefulWidget {
  final String? quoteOf;
  final String? quoteText;
  final String? threadTitle;
  final String hintText;
  final RichReplySubmitter onSubmit;
  final String initialText;
  final String? draftKey;
  final ValueChanged<String>? onDraftChanged;
  final AttachmentController? attachments;
  final AttachmentController Function()? createAttachments;
  final EditorCameraSource Function()? createCamera;
  final EditorGifEncoder? encodeCameraGif;
  final FormattingTutorial? formattingTutorial;
  final SmileyStore? smilies;
  final ThreadDraftStore? draftStore;
  final String? Function() currentUid;
  final String? uid;

  const ComposerSheet._({
    super.key,
    required this.onSubmit,
    required this.hintText,
    required this.initialText,
    required this.currentUid,
    required this.uid,
    this.quoteOf,
    this.quoteText,
    this.threadTitle,
    this.draftKey,
    this.onDraftChanged,
    this.attachments,
    this.createAttachments,
    this.createCamera,
    this.encodeCameraGif,
    this.formattingTutorial,
    this.smilies,
    this.draftStore,
  });

  static final _drafts = Expando<Map<(String, String), EditorDraft>>();

  static Future<PostResult?> show(
    BuildContext context, {
    Future<PostResult> Function(String message)? onSubmit,
    RichReplySubmitter? onRichSubmit,
    String? quoteOf,
    String? quoteText,
    String? threadTitle,
    String hintText = '回复内容',
    String initialText = '',
    String? draftKey,
    ValueChanged<String>? onDraftChanged,
    AttachmentController? attachments,
    AttachmentController Function()? createAttachments,
    EditorCameraSource Function()? createCamera,
    EditorGifEncoder? encodeCameraGif,
    FormattingTutorial? formattingTutorial,
    SmileyStore? smilies,
    ThreadDraftStore? draftStore,
    String? Function()? currentUid,
  }) async {
    assert((onSubmit == null) != (onRichSubmit == null));
    final getUid = currentUid ?? currentPostUid;
    final uid = getUid();
    final key = GlobalKey<_ComposerSheetState>();
    final result = await showExpressiveComposerRoute(
      context,
      docked: true,
      builder: (_) => ComposerSheet._(
        key: key,
        onSubmit: onRichSubmit ?? (message, _) => onSubmit!(message),
        quoteOf: quoteOf,
        quoteText: quoteText,
        threadTitle: threadTitle,
        hintText: hintText,
        initialText: initialText,
        draftKey: draftKey,
        onDraftChanged: onDraftChanged,
        attachments: attachments,
        createAttachments: createAttachments,
        createCamera: createCamera,
        encodeCameraGif: encodeCameraGif,
        formattingTutorial: formattingTutorial,
        smilies: smilies,
        draftStore: draftStore,
        currentUid: getUid,
        uid: uid,
      ),
    );
    await key.currentState?._save();
    return result;
  }

  @override
  State<ComposerSheet> createState() => _ComposerSheetState();
}

class _ComposerSheetState extends State<ComposerSheet> {
  static const _codec = EditorBbcode();
  late final _store = widget.draftStore ?? ThreadDraftStore.shared;
  late final _memory = ComposerSheet._drafts[_store] ??= {};
  String? get _uid => widget.uid;
  late final _draftKey = switch ((_uid, widget.draftKey)) {
    (final uid?, final target?) => (uid, target),
    _ => null,
  };
  late final _ownsImages = widget.attachments == null;
  late final _draft =
      _memory[_draftKey] ??
      EditorDraft(
        widget.draftKey ?? Object(),
        _store,
        widget.attachments ??
            widget.createAttachments?.call() ??
            AttachmentController(
              currentUid: widget.currentUid,
              loadContext: () async => null,
              upload: (_, _) => throw StateError('No reply upload configured'),
              limit: 0,
            ),
        document: _codec.decode(widget.initialText),
        uid: _uid,
      );
  late final Future<void> _loaded;
  bool _ready = false;
  bool _sent = false;

  @override
  void initState() {
    super.initState();
    final target = widget.draftKey;
    _loaded = target != null && ThreadDraftStore.supportsReplyKey(target)
        ? _draft.load()
        : Future<void>.value();
    unawaited(
      _loaded.then((_) {
        if (mounted) setState(() => _ready = true);
      }),
    );
  }

  void _changed(EditorDocument document) {
    _draft.document = document;
    _draft.changed();
    if (_draftKey case final key? when !_draft.persistent) {
      if (document.blocks.every(
        (block) => block is ParagraphBlock && block.text.isEmpty,
      )) {
        _memory.remove(key);
      } else {
        _memory[key] = _draft;
      }
    }
    widget.onDraftChanged?.call(_codec.encode(document));
  }

  Future<void> _save() => _ready ? _draft.flush() : Future.value();

  Future<void> _clear() async {
    _sent = true;
    _memory.remove(_draftKey);
    widget.onDraftChanged?.call('');
    // The editor still uses this controller during the success animation.
    await _draft.clear(disposeImages: false);
  }

  @override
  void dispose() {
    final draft = _draft;
    if (_sent) {
      if (_ownsImages) draft.images.dispose();
    } else if (!identical(_memory[_draftKey], draft)) {
      unawaited(_loaded.then((_) => draft.release(disposeImages: _ownsImages)));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    return ExpressiveComposer(
      title: widget.quoteOf == null ? '写回复' : '回复 ${widget.quoteOf}',
      showReplyIcon: true,
      hintText: widget.hintText,
      contextLine: widget.quoteText ?? widget.threadTitle,
      smilies: widget.smilies,
      richReply: RichComposerReply(
        draft: _draft,
        onChanged: _changed,
        onSubmit: (message, images) async {
          if (widget.currentUid() != _uid) {
            return const PostResult(PostResultKind.failed, '账号已切换，请重新打开回复');
          }
          return widget.onSubmit(message, images);
        },
        onSent: _clear,
        createCamera: widget.createCamera,
        encodeCameraGif: widget.encodeCameraGif,
        tutorial: widget.formattingTutorial,
      ),
    );
  }
}

void showPostResult(BuildContext context, PostResult result) {
  final text = switch (result.kind) {
    PostResultKind.success =>
      result.unboundAttachmentCount == 0 ? '已发布' : result.message,
    PostResultKind.needCaptcha => result.message,
    PostResultKind.loginRequired => '需登录',
    PostResultKind.permissionDenied => '没有发布权限',
    PostResultKind.selfRating ||
    PostResultKind.ratingQuotaExhausted ||
    PostResultKind.throttled => result.message,
    PostResultKind.failed => result.message,
    PostResultKind.unknown => '提交状态未知，请刷新确认',
  };
  AppToast.show(context, text);
}
