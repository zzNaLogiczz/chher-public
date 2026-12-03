/// 主题编辑：独立标题/正文层级，失败与未知结果均保留草稿。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../attachments/attachment_controller.dart';
import '../data/post_repository.dart';
import '../design/display_text.dart';
import '../design/editor_tokens.dart';
import '../design/shapes.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../editor/editor_camera_page.dart';
import '../editor/editor_camera_source.dart';
import '../editor/editor_document.dart';
import '../editor/editor_draft.dart';
import '../editor/rich_editor_host.dart';
import '../editor/formatting_tutorial.dart';
import '../editor/thread_draft_store.dart';
import '../models/models.dart' hide DividerBlock, ImageBlock;
import '../ui/app_button.dart';
import '../ui/editor_touch.dart';
import '../ui/picker.dart';
import '../widgets/chhers_loading_transition.dart';
import '../widgets/compact_scaffold.dart';
import '../widgets/composer_sheet.dart';
import '../widgets/expressive_controls.dart';
import '../widgets/state_view.dart';
import 'web_post_page.dart';

class NewThreadPage extends StatefulWidget {
  final int fid;
  final String forumName;
  final Future<PostForm?> Function()? loadForm;
  final AttachmentController Function()? createAttachments;
  final EditorCameraSource Function()? createCamera;
  final EditorGifEncoder? encodeCameraGif;
  final FormattingTutorial? formattingTutorial;
  final ThreadDraftStore? draftStore;
  final String? Function()? currentUid;
  final PostRepository? repository;
  final Future<PostResult> Function(
    String subject,
    String message,
    int? typeid,
  )?
  onSubmit;

  const NewThreadPage({
    super.key,
    required this.fid,
    required this.forumName,
    this.loadForm,
    this.createAttachments,
    this.createCamera,
    this.encodeCameraGif,
    this.formattingTutorial,
    this.draftStore,
    this.currentUid,
    this.repository,
    this.onSubmit,
  });

  static final _drafts = Expando<Map<(String, int), EditorDraft>>();

  @override
  State<NewThreadPage> createState() => _NewThreadPageState();
}

class _NewThreadPageState extends State<NewThreadPage>
    with RichEditorHost<NewThreadPage> {
  late final _store = widget.draftStore ?? ThreadDraftStore.shared;
  PostRepository get _repo => widget.repository ?? postRepo;
  late final _boardDrafts = NewThreadPage._drafts[_store] ??= {};
  String? _currentUid() => (widget.currentUid ?? currentPostUid)();
  late final _uid = _currentUid();
  late final _draftKey = _uid == null ? null : (_uid, widget.fid);
  late final _draft = switch (_draftKey) {
    final key? => _boardDrafts.putIfAbsent(key, _newDraft),
    null => _newDraft(),
  };
  late final _subject = TextEditingController(text: _draft.title);
  final _subjectFocus = FocusNode();
  late Future<PostForm?> _future;
  int? get _typeid => _draft.typeid;
  AttachmentController get _images => _draft.images;
  bool _sending = false;
  bool _ready = false;
  bool _initialized = false;
  PostResult? _failure;
  UploadContext? _upload;
  @override
  AttachmentController get richAttachments => _images;
  @override
  bool get richReadOnly => _sending;
  @override
  EditorCameraSource Function()? get richCreateCamera => widget.createCamera;
  @override
  EditorGifEncoder? get richEncodeCameraGif => widget.encodeCameraGif;
  @override
  UploadContext? get richUploadContext => _upload;
  @override
  FormattingTutorial get richTutorial =>
      widget.formattingTutorial ?? FormattingTutorial.shared;

  @override
  void unfocusEditorHeader() => _subjectFocus.unfocus();

  @override
  void onRichDocumentChanged(EditorDocument document) {
    _draft.document = document;
    _draft.changed();
  }

  EditorDraft _newDraft() {
    final fid = widget.fid;
    final uid = _uid;
    final repo = _repo;
    final getUid = widget.currentUid ?? currentPostUid;
    String? draftOwner() => getUid() == uid ? uid : null;
    return EditorDraft(
      fid,
      _store,
      widget.createAttachments?.call() ??
          AttachmentController(
            currentUid: draftOwner,
            loadContext: () async => (await repo.newThreadForm(fid))?.upload,
            upload: uploaderFor(repo, currentUid: draftOwner),
            longEdgeLimit: repo.imageLongEdgeLimit,
            loadGroupPermissions: loadUploadGroupPermissions,
          ),
      uid: uid,
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(richTutorial.load());
    _future = _load();
  }

  Future<PostForm?> _load() async {
    final form =
        await (widget.loadForm?.call() ?? _repo.newThreadForm(widget.fid));
    if (!mounted || form == null) return form;
    if (!_initialized) {
      await _draft.load();
      if (!mounted) return null;
      initializeRichEditor(_draft.document);
      _subject.addListener(_rememberTitle);
      _initialized = true;
    }
    // 需要人机验证的版块照常编辑,发表时转到站点页面完成验证
    setState(() {
      _upload = form.upload;
      _draft.typeid ??= form.types.where((t) => t.active).firstOrNull?.typeid;
      _ready = true;
    });
    return form;
  }

  void _rememberTitle() {
    if (_subject.text == _draft.title) return;
    _draft.title = _subject.text;
    _draft.changed();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (_initialized) {
      disposeRichEditor();
      if (_draftKey == null) {
        unawaited(_draft.release(disposeImages: true));
      } else {
        unawaited(_draft.flush());
      }
      _subject.dispose();
    }
    _subjectFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (richDragging) return;
    final title = _subject.text.trim();
    if (!_ready ||
        title.isEmpty ||
        !richHasContent ||
        richDictation.active ||
        richPicking ||
        _sending ||
        _failure?.kind == PostResultKind.unknown) {
      return;
    }
    final document = richDocument;
    if (richEditingCaption) FocusManager.instance.primaryFocus?.unfocus();
    richDictation.controller.dismissReview();
    setState(() {
      _sending = true;
      _failure = null;
    });
    try {
      var result = await _draft.imageSubmission.submit(
        document,
        active: () => mounted,
        send: (body, images) async {
          if (_currentUid() != _uid) {
            return const PostResult(PostResultKind.failed, '账号已切换，请重新打开发帖页');
          }
          if (_uid == null && widget.onSubmit == null) {
            return const PostResult(PostResultKind.loginRequired, '请先登录');
          }
          return widget.onSubmit?.call(title, body, _typeid) ??
              _repo.createThread(
                fid: widget.fid,
                subject: title,
                message: body,
                typeid: _typeid,
                images: images,
                imagesInMessage: true,
              );
        },
      );
      if (!mounted) return;
      // 站点要求人机验证:转到站点页面完成,结果照常处理
      result = await completeOnWeb(context, result);
      if (!mounted) return;
      if (result.isSuccess) {
        await _draft.clear();
        _boardDrafts.remove(_draftKey);
        if (!mounted) return;
        showPostResult(context, result);
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _failure = result;
          _sending = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _failure = const PostResult(PostResultKind.unknown, '发表结果未确认，请返回版块核对');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final emojiOpen = _initialized && richEmoji.isOpen;
    final enabled =
        _ready &&
        !_sending &&
        !richDragging &&
        !richDictation.active &&
        _subject.text.trim().isNotEmpty &&
        richHasContent &&
        _failure?.kind != PostResultKind.unknown;
    final scaffold = CompactScaffold(
      title: '发表主题',
      resizeToAvoidBottomInset: richWriting,
      centerTitle: true,
      wrapToolbar: (context, toolbar) => CompositedTransformTarget(
        link: richDragStatusLink,
        child: richDragFade(context, toolbar),
      ),
      leading: AppButton(
        label: '取消',
        variant: AppButtonVariant.quiet,
        onPressed: _sending
            ? null
            : () {
                if (richDragging) return;
                final navigator = Navigator.of(context);
                if ((emojiOpen || _writingImeVisible(richKeyboardInset)) &&
                    navigator.canPop()) {
                  navigator.pop();
                } else {
                  navigator.maybePop();
                }
              },
      ),
      actions: [
        AppButton(
          label: _sending ? '发表中' : '发表',
          small: true,
          state: _sending ? AppButtonState.busy : AppButtonState.idle,
          onPressed: enabled ? _submit : null,
        ),
      ],
      body: FutureBuilder<PostForm?>(
        future: _future,
        builder: (context, snap) => ChhersLoadingTransition(
          child: snap.connectionState != ConnectionState.done
              ? null
              : _loadedBody(context, snap, t),
        ),
      ),
    );
    // Keep the page and editor widgets stable when only IME metrics change.
    return ListenableBuilder(
      listenable: richOutgoingDockHeight,
      builder: (context, _) {
        final inset = MediaQuery.viewInsetsOf(context).bottom;
        if (_initialized) richUpdateMedia(context, deferRefresh: true);
        final writingImeVisible = _writingImeVisible(inset);
        return PopScope(
          canPop:
              !_sending && !richDragging && !emojiOpen && !writingImeVisible,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || _sending || richDragging) return;
            if (emojiOpen) {
              richEmoji.dismiss();
            } else if (writingImeVisible) {
              // Android can forward the same Back to Flutter as it hides the IME.
              unawaited(
                SystemChannels.textInput.invokeMethod<void>('TextInput.hide'),
              );
            }
          },
          child: _editorInsets(context, scaffold),
        );
      },
    );
  }

  Widget _editorInsets(BuildContext context, Widget scaffold) {
    if (richReservesOutgoingIme) {
      // The outgoing dock reserves space for both itself and the rising IME.
      // Expose the same consumed insets the writing body normally receives.
      return MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: scaffold,
      );
    }
    if (richFormatting) {
      // The IME covers the formatting page while it hides. Only safe-area
      // padding changes affect the formatting layout during that animation.
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(viewInsets: media.viewInsets.copyWith(bottom: 0)),
        child: scaffold,
      );
    }
    return MediaQuery(data: MediaQuery.of(context), child: scaffold);
  }

  bool _writingImeVisible(double inset) =>
      defaultTargetPlatform == TargetPlatform.android &&
      richWriting &&
      inset > 0;

  Widget _loadedBody(
    BuildContext context,
    AsyncSnapshot<PostForm?> snap,
    AppTokens t,
  ) {
    final error = snap.error;
    if (error is PageMessage) {
      return StateView.forMessage(
        error,
        onLogin: () => Navigator.of(context).pushNamed('/login'),
      );
    }
    if (error != null) {
      return StateView.error(
        error,
        onRetry: () => setState(() => _future = _load()),
      );
    }
    final form = snap.data;
    if (form == null) {
      return const StateView(icon: AppIcons.forbidden, message: '当前版块无法发表主题');
    }
    final content = richDictation.scope(
      enabled: richVoiceEnabled,
      Column(
        children: [
          if (richWriting) richDragFade(context, richFormatUndo()),
          Expanded(
            child: ExpressivePageReveal(
              active: true,
              animateOnMount: true,
              child: Visibility(
                visible: !richDragging,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: richEditorScroll(
                  context,
                  header: _editorHeader(form, t),
                  status: _submissionStatus(t),
                ),
              ),
            ),
          ),
          richDragFade(
            context,
            richDictation.status(enabled: richVoiceEnabled),
          ),
          richDragFade(
            context,
            ValueListenableBuilder<double?>(
              valueListenable: richOutgoingDockHeight,
              child: TextFieldTapRegion(child: richToolbar(context)),
              builder: (context, height, child) => SafeArea(
                top: false,
                bottom: !richInputDocked && height == null,
                child: child!,
              ),
            ),
          ),
          richDock(context),
        ],
      ),
    );
    return richDragRegion(title: _draft.title, content: content);
  }

  Widget _editorHeader(PostForm form, AppTokens t) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text.rich(
        TextSpan(
          text: '发布到 ',
          children: [
            TextSpan(
              text: formatForumName(widget.forumName),
              style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        style: EditorTokens.destination.copyWith(color: t.text2),
      ),
      const SizedBox(height: EditorTokens.destinationGap),
      if (form.types.isNotEmpty) ...[
        _typePicker(form.types, t),
        const SizedBox(height: 18),
      ],
      EditorTouchGuard(
        focusNode: _subjectFocus,
        enabled: !_sending && richWriting,
        builder: (context, editorFocus, onEditorTap) => TextField(
          focusNode: editorFocus,
          canRequestFocus: richWriting,
          readOnly: richFormatting,
          enableInteractiveSelection: richWriting,
          onTapAlwaysCalled: true,
          onTap: () {
            richTapHeader();
            onEditorTap();
          },
          controller: _subject,
          enabled: !_sending,
          minLines: 1,
          maxLines: 3,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            hintText: '标题',
            hintStyle: EditorTokens.title.copyWith(color: t.text3),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
          style: EditorTokens.title.copyWith(color: t.text),
        ),
      ),
      const SizedBox(height: AppSpace.section),
    ],
  );

  Widget _submissionStatus(AppTokens t) => ExpressiveVisibility(
    visible: _failure != null,
    child: _failure == null
        ? const SizedBox.shrink()
        : Container(
            padding: const EdgeInsets.all(16),
            decoration: ShapeDecoration(
              color: t.warnBg,
              shape: appShape(AppRadii.sm),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _failure!.kind == PostResultKind.unknown
                        ? '发表结果未确认，请返回版块核对'
                        : _failure!.message,
                    style: TextStyle(
                      fontSize: AppType.sizeFootnote,
                      color: t.warn,
                      height: 1.6,
                    ),
                  ),
                ),
                if (_failure!.kind == PostResultKind.unknown)
                  AppButton(
                    label: '返回版块确认',
                    variant: AppButtonVariant.plain,
                    onPressed: () => Navigator.pop(context),
                  ),
              ],
            ),
          ),
  );

  Widget _typePicker(List<ThreadType> types, AppTokens t) => Align(
    alignment: Alignment.centerLeft,
    child: PickerButton<int?>(
      sheetTitle: '选择分类',
      placeholder: '选择分类',
      options: [
        for (final type in types)
          PickerOption(value: type.typeid, label: type.name),
      ],
      value: _typeid,
      onChanged: (value) {
        if (_sending) return;
        setState(() => _draft.typeid = value);
        _draft.changed();
      },
    ),
  );
}
