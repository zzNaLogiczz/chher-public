/// Real forum forms for per-post comments and ratings; no synthetic limits.
library;

import 'dart:async';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

import '../data/post_interaction_repository.dart';
import '../data/post_interaction_drafts.dart';
import '../design/loading_tokens.dart';
import '../design/motion.dart';
import '../design/rating_tokens.dart';
import '../ui/sheet_scaffold.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../models/models.dart';
import '../models/post_interaction.dart';
import '../ui/app_button.dart';
import '../ui/editor_touch.dart';
import '../ui/press.dart';
import 'avatar_image.dart';
import 'composer/composer_dictation_binding.dart';
import 'composer/composer_editor.dart';
import 'composer/composer_tool_strip.dart';
import 'composer/smiley_editing_controller.dart';
import 'expressive_composer.dart';
import 'chhers_loader.dart';
import 'rating_scale.dart';

Future<PostResult?> showPostInteractionSheet(
  BuildContext context, {
  required PostInteractionKind kind,
  required int tid,
  required Post post,
  required PostInteractionRepository repository,
  required String? Function() sessionIdentity,
  int Function()? sessionRevision,
  Listenable? sessionChanges,
  Future<void> Function()? onCheckResult,
  PostInteractionDraftStore? drafts,
  Uri? pageUrl,
  PostRateForm? initialRatingForm,
  PostComment? replyTo,
}) => showExpressiveComposerRoute(
  context,
  builder: (_) => PostInteractionSheet(
    kind: kind,
    tid: tid,
    post: post,
    repository: repository,
    sessionIdentity: sessionIdentity,
    sessionRevision: sessionRevision,
    sessionChanges: sessionChanges,
    onCheckResult: onCheckResult,
    drafts: drafts,
    pageUrl: pageUrl,
    initialRatingForm: initialRatingForm,
    replyTo: replyTo,
  ),
);

class PostInteractionSheet extends StatefulWidget {
  final PostInteractionKind kind;
  final int tid;
  final Post post;
  final PostInteractionRepository repository;
  final String? Function() sessionIdentity;
  final int Function()? sessionRevision;
  final Listenable? sessionChanges;
  final Future<void> Function()? onCheckResult;
  final PostInteractionDraftStore? drafts;
  final Uri? pageUrl;
  final PostRateForm? initialRatingForm;
  final PostComment? replyTo;

  /// Shown under the target line; the test build's rating preview uses it.
  final Widget? notice;
  const PostInteractionSheet({
    super.key,
    required this.kind,
    required this.tid,
    required this.post,
    required this.repository,
    required this.sessionIdentity,
    this.sessionRevision,
    this.sessionChanges,
    this.onCheckResult,
    this.drafts,
    this.pageUrl,
    this.initialRatingForm,
    this.replyTo,
    this.notice,
  });
  @override
  State<PostInteractionSheet> createState() => _PostInteractionSheetState();
}

class _PostInteractionSheetState extends State<PostInteractionSheet> {
  final _sheet = SheetController();
  final _text = SmileyEditingController();
  final _reason = TextEditingController();
  final _focus = FocusNode();
  ComposerDictationBinding? _dictation;
  PostInteractionDraftStore get _drafts =>
      widget.drafts ?? postInteractionDrafts;
  late final String? _actor;
  late final int? _revision;
  late final String _key = PostInteractionDraftStore.key(
    _actor ?? '',
    widget.tid,
    widget.post.pid,
    widget.kind == PostInteractionKind.comment && widget.replyTo?.id != null
        ? '${widget.kind.name}-${widget.replyTo!.id}'
        : widget.kind.name,
  );
  PostCommentForm? _comment;
  PostSupplementForm? _supplement;
  PostRateForm? _rating;
  bool _loading = true, _busy = false, _uncertain = false, _notify = false;
  bool _checking = false, _ready = false;
  bool _initialRatingUsed = false;
  int _points = 0;
  String? _storageWarning;
  PostResult? _failure;
  int _epoch = 0;
  bool get _isComment => widget.kind == PostInteractionKind.comment;
  bool get _isSupplement => widget.kind == PostInteractionKind.supplement;
  bool get _textAction => _isComment || _isSupplement;
  int? get _textMax =>
      _isSupplement ? _supplement?.maxLength : _comment?.maxLength;
  bool get _formReady => _isSupplement
      ? _supplement != null
      : _isComment
      ? _comment != null
      : _rating != null;
  String get _title => _isSupplement
      ? '补充'
      : _isComment
      ? _isComment && widget.replyTo != null
            ? '回复 ${widget.replyTo!.author}'
            : '点评'
      : '评分';
  bool get _sameActor =>
      _actor != null &&
      widget.sessionIdentity() == _actor &&
      (widget.sessionRevision == null ||
          widget.sessionRevision!() == _revision);
  RateScoreType? get _evil => _rating?.evilScoreType;
  bool get _canSend {
    if (_loading ||
        _busy ||
        _uncertain ||
        !_sameActor ||
        _dictation?.active == true) {
      return false;
    }
    if (_textAction) {
      return _formReady &&
          _text.text.trim().isNotEmpty &&
          (_textMax == null || _text.text.length <= _textMax!);
    }
    return _evil != null && _points != 0 && _evil!.accepts(_points);
  }

  String? get _validation {
    if (_textAction) {
      return _textMax != null && _text.text.length > _textMax!
          ? '$_title不能超过 $_textMax 字'
          : null;
    }
    final e = _evil, v = _points;
    if (e == null || v == 0) return null;
    if (v < e.min || v > e.max) return '分值须在 ${e.min} 至 ${e.max} 之间';
    if (v.abs() > e.remaining) return '超过剩余可用额度 ${e.remaining}';
    return null;
  }

  @override
  void initState() {
    super.initState();
    _actor = widget.sessionIdentity();
    _revision = widget.sessionRevision?.call();
    _focus.addListener(_focusChanged);
    widget.sessionChanges?.addListener(_sessionChanged);
    _text.addListener(_edited);
    if (_textAction) {
      _dictation = ComposerDictationBinding(
        editor: _text,
        onChanged: () => setState(() {}),
      );
    }
    _reason.addListener(_edited);
    _load();
  }

  void _focusChanged() {
    if (!_focus.hasFocus || !_sheet.hasClient || !mounted) return;
    _sheet.animateTo(
      const SheetOffset(1),
      // smooth_sheets requires a positive duration even for reduced motion.
      duration: MediaQuery.disableAnimationsOf(context)
          ? AppMotion.immediateSheet
          : AppMotion.revealDuration,
      curve: AppMotion.revealCurve,
    );
  }

  void _sessionChanged() {
    if (_sameActor || !mounted) return;
    _epoch++;
    if (_dictation case final dictation? when dictation.active) {
      dictation.controller.cancel();
    }
    _focus.unfocus();
    setState(() {
      _busy = false;
      _loading = false;
      _comment = null;
      _supplement = null;
      _rating = null;
      _failure = const PostResult(
        PostResultKind.loginRequired,
        '账号已变化，请关闭后重新打开',
      );
    });
  }

  PostInteractionDraft _snapshot({bool? uncertain}) => PostInteractionDraft(
    text: _text.text,
    scores: {if (_evil != null) _evil!.fieldName: _points},
    reason: _reason.text,
    notify: _notify,
    uncertain: uncertain ?? _uncertain,
  );
  void _edited() {
    if (!_ready || !mounted || _busy || _checking) return;
    unawaited(
      _drafts.put(_key, _snapshot()).then((ok) {
        if (!ok && mounted && _storageWarning == null) {
          setState(() => _storageWarning = '草稿暂未保存到本机');
        }
      }),
    );
    setState(() {});
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _comment = null;
      _supplement = null;
      _rating = null;
    });
    try {
      await _drafts.load();
      if (!mounted || epoch != _epoch) return;
      if (!_sameActor) {
        _sessionChanged();
        return;
      }
      final saved = _drafts.get(_key);
      if (!_ready) {
        _text.text = saved?.text ?? '';
        _reason.text = saved?.reason ?? '';
        _notify = saved?.notify ?? false;
        _uncertain = saved?.uncertain ?? false;
      }
      if (_isSupplement) {
        _supplement = await widget.repository.supplementForm(
          tid: widget.tid,
          pid: widget.post.pid,
          pageUrl: widget.pageUrl,
        );
      } else if (_isComment) {
        _comment = await widget.repository.commentForm(
          tid: widget.tid,
          pid: widget.post.pid,
          pageUrl: widget.pageUrl,
          rpid: widget.replyTo?.id == null
              ? null
              : int.tryParse(widget.replyTo!.id!),
        );
      } else {
        final initial = !_initialRatingUsed ? widget.initialRatingForm : null;
        _initialRatingUsed = true;
        final form =
            initial != null &&
                initial.tid == widget.tid &&
                initial.pid == widget.post.pid &&
                initial.sessionIdentity == _actor &&
                initial.sessionRevision == _revision
            ? initial
            : await widget.repository.rateForm(
                tid: widget.tid,
                pid: widget.post.pid,
                pageUrl: widget.pageUrl,
              );
        if (!mounted || epoch != _epoch || !_sameActor) return;
        _rating = form;
        if (!_ready) {
          _points = saved?.scores[form.evilScoreType?.fieldName] ?? 0;
        }
      }
      if (!mounted || epoch != _epoch) return;
      if (!_sameActor) {
        _sessionChanged();
        return;
      }
      setState(() {
        _loading = false;
        _ready = true;
        _failure = null;
      });
    } on PostInteractionException catch (e) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _loading = false;
          _failure = e.result;
        });
      }
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _loading = false;
          _failure = const PostResult(PostResultKind.failed, '读取表单失败，请重试');
        });
      }
    }
  }

  Future<void> _send() async {
    if (!_canSend) return;
    _dictation?.controller.dismissReview();
    final epoch = _epoch;
    _focus.unfocus();
    setState(() => _busy = true);
    // Persist uncertainty before a request can reach the forum. A killed process
    // must not reopen an apparently unsent draft and encourage a duplicate POST.
    final persisted = await _drafts.put(_key, _snapshot(uncertain: true));
    if (!mounted || epoch != _epoch || !_sameActor) return;
    if (!persisted) {
      setState(() {
        _busy = false;
        _failure = const PostResult(PostResultKind.failed, '无法保存提交状态，请稍后重试');
      });
      return;
    }
    PostResult result;
    try {
      result = _isSupplement
          ? await widget.repository.submitSupplement(
              form: _supplement!,
              message: _text.text.trim(),
            )
          : _isComment
          ? await widget.repository.submitComment(
              form: _comment!,
              message: _text.text.trim(),
              rpid: widget.replyTo?.id == null
                  ? null
                  : int.tryParse(widget.replyTo!.id!),
            )
          : await widget.repository.submitRating(
              form: _rating!,
              scores: {..._rating!.initialScores, _evil!.fieldName: _points},
              reason: _reason.text,
              notify: _notify,
            );
    } catch (_) {
      result = const PostResult(PostResultKind.unknown, '暂时无法确认提交结果，请先核对');
    }
    if (!mounted || epoch != _epoch || !_sameActor) return;
    if (result.isSuccess) {
      await _drafts.remove(_key);
      if (mounted) Navigator.of(context).pop(result);
      return;
    }
    _uncertain = result.kind == PostResultKind.unknown;
    await _drafts.put(_key, _snapshot());
    if (mounted) {
      setState(() {
        _busy = false;
        _failure = result;
      });
    }
  }

  Future<void> _check() async {
    if (_busy || _checking) return;
    setState(() => _checking = true);
    try {
      await widget.onCheckResult?.call();
      if (mounted) {
        Navigator.of(
          context,
        ).pop(const PostResult(PostResultKind.unknown, '已刷新目标内容，请核对是否发表成功'));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _checking = false;
          _failure = const PostResult(PostResultKind.unknown, '暂时无法核对，请稍后重试');
        });
      }
    }
  }

  Future<void> _acknowledgeNotPosted() async {
    if (_busy || _checking || !_sameActor) return;
    setState(() => _checking = true);
    final ok = await _drafts.put(_key, _snapshot(uncertain: false));
    if (!mounted) return;
    if (!ok) {
      await _drafts.put(_key, _snapshot(uncertain: true));
      if (mounted) {
        setState(() {
          _checking = false;
          _storageWarning = '无法保存核对状态，请稍后重试';
        });
      }
      return;
    }
    setState(() {
      _checking = false;
      _uncertain = false;
      _failure = null;
    });
    await _load();
  }

  @override
  void dispose() {
    widget.sessionChanges?.removeListener(_sessionChanged);
    _dictation?.dispose();
    _text.dispose();
    _reason.dispose();
    _focus.dispose();
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final embedded =
        context.findAncestorWidgetOfExactType<SheetViewport>() != null;
    final voiceActive = _dictation?.active == true;
    final voiceEnabled =
        !_loading && _formReady && !_busy && !_uncertain && _sameActor;
    final content = PopScope(
      canPop: !_busy && !_checking,
      child: SheetKeyboardDismissible(
        dismissBehavior: const SheetKeyboardDismissBehavior.onDragDown(
          isContentScrollAware: false,
        ),
        child: Sheet(
          controller: _sheet,
          physics: AppSheetPhysics.of(context, controller: _sheet),
          // Keep the form usable before and after its asynchronous load.
          initialOffset: const SheetOffset(1),
          snapGrid: const SheetSnapGrid.single(snap: SheetOffset(1)),
          dragConfiguration: _busy || _checking || voiceActive
              ? SheetDragConfiguration.disabled
              : const SheetDragConfiguration(),
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          decoration: SheetDecorationBuilder(
            size: SheetSize.stretch,
            builder: (context, child) => AppSheetSurface(child: child),
          ),
          child: SheetContentScaffold(
            backgroundColor: t.surface,
            topBar: _header(t),
            bottomBarVisibility: const BottomBarVisibility.natural(
              ignoreBottomInset: true,
            ),
            bottomBar: _textAction
                ? SafeArea(
                    top: false,
                    bottom: MediaQuery.viewInsetsOf(context).bottom == 0,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_dictation case final dictation?)
                          dictation.status(enabled: voiceEnabled),
                        ComposerToolStrip(
                          voice: _dictation?.bar(enabled: voiceEnabled),
                          voiceActive: _dictation?.barExpanded == true,
                          send: _sendButton(),
                        ),
                      ],
                    ),
                  )
                : null,
            body: SizedBox.expand(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_textAction)
                      _ratingTarget(t)
                    else
                      Text(
                        '${widget.post.author} / ${widget.post.floorIsKnown && widget.post.floor == 1
                            ? '主帖'
                            : widget.post.floorIsKnown
                            ? '#${widget.post.floor}'
                            : '原帖'}',
                        style: AppType.footnote.copyWith(color: t.text2),
                      ),
                    if (widget.notice case final notice?) ...[
                      const SizedBox(height: 12),
                      notice,
                    ],
                    const SizedBox(height: 16),
                    if (_loading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: ChhersSpinner(size: LoadingTokens.standalone),
                        ),
                      )
                    else ...[
                      if (_failure != null) _message(t, _failure!.message),
                      if (_storageWarning != null)
                        _message(t, _storageWarning!),
                      if (_textAction && _formReady) _commentEditor(t),
                      if (!_textAction && _rating != null) _ratingEditor(t),
                      if (_validation != null) _message(t, _validation!),
                      if (_uncertain) ...[
                        _message(t, '提交结果待核对，暂不能再次发送'),
                        AppButton(
                          label: _checking ? '核对中' : '核对结果',
                          onPressed: _checking ? null : _check,
                          variant: AppButtonVariant.tinted,
                        ),
                        AppButton(
                          label: '我已确认未发表，重新编辑',
                          variant: AppButtonVariant.quiet,
                          onPressed: _checking ? null : _acknowledgeNotPosted,
                        ),
                      ] else if (!_formReady ||
                          _failure?.kind == PostResultKind.permissionDenied ||
                          _failure?.kind == PostResultKind.loginRequired)
                        AppButton(
                          label: '重新读取',
                          onPressed: _busy || !_sameActor ? null : _load,
                          variant: AppButtonVariant.tinted,
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (embedded) {
      return _dictation?.scope(content, enabled: voiceEnabled) ?? content;
    }
    return SheetViewport(
      padding: EdgeInsets.only(top: MediaQuery.viewPaddingOf(context).top + 8),
      child: _dictation?.scope(content, enabled: voiceEnabled) ?? content,
    );
  }

  Widget _sendButton() => AppButton(
    key: const ValueKey('interaction-send'),
    label: _busy ? '发送中' : '发送',
    variant: _textAction
        ? AppButtonVariant.composerSend
        : AppButtonVariant.primary,
    small: true,
    state: _busy ? AppButtonState.busy : AppButtonState.idle,
    onPressed: _canSend ? _send : null,
  );

  Widget _header(AppTokens t) {
    final cancel = AppButton(
      label: '取消',
      variant: AppButtonVariant.quiet,
      onPressed: _busy || _checking ? null : () => Navigator.of(context).pop(),
    );
    final title = Text(
      _title,
      textAlign: TextAlign.center,
      style: AppType.headline.copyWith(color: t.text),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 21,
          child: Center(
            child: Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: t.fill2,
                borderRadius: BorderRadius.circular(AppRadii.bar),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 12, 10),
          child: _textAction
              ? SizedBox(
                  height: AppSpace.titleRow,
                  child: NavigationToolbar(leading: cancel, middle: title),
                )
              : Row(
                  children: [
                    cancel,
                    Expanded(child: title),
                    _sendButton(),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _message(AppTokens t, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: AppType.footnote.copyWith(color: t.warn)),
    ),
  );
  Widget _commentEditor(AppTokens t) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_isComment && widget.replyTo != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            widget.replyTo!.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.footnote.copyWith(color: t.text2),
          ),
        ),
      ComposerEditor(
        fieldKey: const ValueKey('interaction-comment'),
        horizontalInset: 0,
        controller: _text,
        dictation: _dictation?.controller,
        focusNode: _focus,
        readOnly: _busy || _uncertain,
        notifyOnUserEntry: true,
        hintText: _isSupplement ? '补充内容' : '写下简短的点评',
      ),
      if (_textMax != null)
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '${_text.text.length} / $_textMax',
            style: AppType.footnote.copyWith(color: t.text2),
          ),
        ),
    ],
  );
  Widget _ratingTarget(AppTokens t) {
    final post = widget.post;
    final floor = post.floorIsKnown && post.floor == 1
        ? '主帖'
        : post.floorIsKnown
        ? '#${post.floor}'
        : '原帖';
    return Row(
      children: [
        AvatarImage(
          url: post.avatarUrl,
          name: post.author,
          size: RatingTokens.avatar,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: '评给 '),
                TextSpan(
                  text: post.author,
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
                ),
                TextSpan(text: ' · $floor'),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.subhead.copyWith(color: t.text2),
          ),
        ),
      ],
    );
  }

  void _setPoints(int value) {
    if (value == _points) return;
    _points = value;
    _edited();
  }

  void _setNotify(bool value) {
    setState(() => _notify = value);
    _edited();
  }

  InlineSpan _budget(AppTokens t, RateScoreType evil) {
    final strong = TextStyle(
      color: t.text2,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final left = evil.remaining, used = _points.abs();
    if (left <= 0) return const TextSpan(text: '今日额度已用完');
    if (used == 0 || used > left) {
      return TextSpan(
        children: [
          const TextSpan(text: '今日还可评 '),
          TextSpan(text: '$left', style: strong),
          const TextSpan(text: ' 分'),
        ],
      );
    }
    return TextSpan(
      children: [
        TextSpan(text: '今日还可评 $left 分，评后剩 '),
        TextSpan(text: '${left - used}', style: strong),
      ],
    );
  }

  Widget _fineStep(
    AppTokens t,
    RatingScalePlan plan,
    int direction,
    bool locked,
  ) {
    final next = plan.clamp(_points + direction);
    final enabled = !locked && next != _points;
    final bar = Container(
      width: RatingTokens.stepBar,
      height: RatingTokens.stepStroke,
      decoration: BoxDecoration(
        color: t.text,
        borderRadius: BorderRadius.circular(RatingTokens.stepBarRadius),
      ),
    );
    return Opacity(
      opacity: enabled ? 1 : RatingTokens.blockedOpacity,
      child: PressScale(
        key: ValueKey(direction < 0 ? 'rating-step-down' : 'rating-step-up'),
        semanticLabel: direction < 0 ? '减 1 分' : '加 1 分',
        onTap: enabled ? () => _setPoints(next) : null,
        child: SizedBox.square(
          dimension: RatingTokens.stepTouch,
          child: Center(
            child: Container(
              width: RatingTokens.stepDot,
              height: RatingTokens.stepDot,
              decoration: BoxDecoration(
                color: t.isDark ? t.surface2 : t.fill3,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: direction < 0
                  ? bar
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        bar,
                        RotatedBox(quarterTurns: 1, child: bar),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _reasonSuggestions(AppTokens t, bool locked) {
    final current = _reason.text.trim();
    const fade = RatingTokens.suggestionFade;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => LinearGradient(
        colors: RatingTokens.fadeMask,
        stops: [
          0,
          rect.width <= fade ? 0 : (rect.width - fade) / rect.width,
          1,
        ],
      ).createShader(rect),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(right: fade - 4),
        child: Row(
          children: [
            for (final (i, reason) in _rating!.reasons.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              _reasonChip(t, reason, reason == current, locked),
            ],
          ],
        ),
      ),
    );
  }

  Widget _reasonChip(AppTokens t, String reason, bool selected, bool locked) =>
      Semantics(
        selected: selected,
        child: PressScale(
          key: ValueKey('rating-reason-$reason'),
          semanticLabel: reason,
          onTap: locked ? null : () => _reason.text = selected ? '' : reason,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : RatingTokens.chipFade,
            constraints: const BoxConstraints(
              minHeight: RatingTokens.chipHeight,
            ),
            padding: RatingTokens.chipPadding,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(RatingTokens.chipRadius),
              border: Border.all(
                color: selected ? t.accent : t.fill,
                width: selected
                    ? RatingTokens.chipSelectedBorder
                    : RatingTokens.chipBorder,
              ),
            ),
            child: Text(
              reason,
              maxLines: 1,
              style: AppType.subhead.copyWith(
                fontSize: RatingTokens.chipSize,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? t.accent : t.text2,
              ),
            ),
          ),
        ),
      );

  Widget _ratingEditor(AppTokens t) {
    final evil = _evil;
    if (evil == null) return _message(t, '当前表单没有可用的邪恶指数评分项');
    final plan = RatingScalePlan.of(evil);
    if (plan.cells.isEmpty) return _message(t, '当前账号不能评${evil.label}');
    final locked = _busy || _uncertain;
    final note = AppType.caption.copyWith(
      fontWeight: FontWeight.w400,
      color: t.text3,
    );
    final reasonFill = t.isDark ? t.surface2 : t.fill3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 2),
        Text(
          evil.label,
          textAlign: TextAlign.center,
          style: AppType.footnote.copyWith(
            fontWeight: FontWeight.w600,
            color: t.text2,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (plan.fine) _fineStep(t, plan, -1, locked),
            if (plan.fine) const SizedBox(width: 4),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: RatingTokens.readingMaxScale,
                  child: Text(
                    formatRatingPoints(_points),
                    key: const ValueKey('rating-points'),
                    maxLines: 1,
                    style: AppType.largeTitle.copyWith(
                      fontSize: RatingTokens.readingSize,
                      height: RatingTokens.readingHeight,
                      letterSpacing: RatingTokens.readingTracking,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: _points == 0
                          ? t.text3
                          : _points < 0
                          ? t.text
                          : t.accent,
                    ),
                  ),
                ),
              ),
            ),
            if (plan.fine) const SizedBox(width: 4),
            if (plan.fine) _fineStep(t, plan, 1, locked),
          ],
        ),
        const SizedBox(height: 6),
        Text.rich(
          _budget(t, evil),
          key: const ValueKey('rating-budget'),
          textAlign: TextAlign.center,
          style: AppType.footnote.copyWith(color: t.text3),
        ),
        const SizedBox(height: 22),
        RatingScale(
          key: const ValueKey('interaction-score'),
          plan: plan,
          value: _points,
          enabled: !locked && plan.usable,
          label: evil.label,
          onChanged: _setPoints,
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(plan.fine ? '拖动可停在任意分值' : '点或在刻度上拖动', style: note),
            ),
            const SizedBox(width: 12),
            Text(
              evil.min < 0
                  ? '单次 ${formatRatingPoints(evil.min)}~${formatRatingPoints(evil.max)} 分'
                  : '单次最多 ${evil.max} 分',
              textAlign: TextAlign.end,
              style: note,
            ),
          ],
        ),
        const SizedBox(height: 26),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '评分理由',
              style: AppType.footnote.copyWith(
                fontWeight: FontWeight.w600,
                color: t.text2,
              ),
            ),
            const SizedBox(width: 6),
            Text('可不填', style: note),
          ],
        ),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: reasonFill,
            borderRadius: BorderRadius.circular(RatingTokens.reasonRadius),
          ),
          child: Padding(
            padding: RatingTokens.reasonPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                EditorTouchGuard(
                  focusNode: _focus,
                  enabled: !locked,
                  builder: (context, focus, onTap) => TextField(
                    key: const ValueKey('interaction-reason'),
                    controller: _reason,
                    focusNode: focus,
                    onTap: onTap,
                    onTapAlwaysCalled: true,
                    readOnly: locked,
                    minLines: 2,
                    maxLines: null,
                    style: AppType.callout.copyWith(height: 1.5, color: t.text),
                    decoration: InputDecoration(
                      hintText: '说点什么',
                      hintStyle: AppType.callout.copyWith(
                        height: 1.5,
                        color: t.text3,
                      ),
                      isCollapsed: true,
                      contentPadding: EdgeInsets.zero,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                    ),
                  ),
                ),
                if (_rating!.reasons.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _reasonSuggestions(t, locked),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        MergeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: locked ? null : () => _setNotify(!_notify),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: RatingTokens.switchRowHeight,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '通知对方评分理由',
                          style: AppType.callout.copyWith(
                            height: 1.3,
                            color: t.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text('对方会在提醒里看到理由', style: note),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  CupertinoSwitch(
                    key: const ValueKey('interaction-notify'),
                    value: _notify,
                    activeTrackColor: t.accent,
                    inactiveTrackColor: t.fill2,
                    onChanged: locked ? null : _setNotify,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
