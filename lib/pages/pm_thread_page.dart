/// Private conversations keep drafts on failed or uncertain sends.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import '../core/display_time.dart';
import '../data/smiley_store.dart';
import '../widgets/chhers_loading_transition.dart';
import '../widgets/chhers_refresh_indicator.dart';
import '../widgets/compact_scaffold.dart';
import '../design/composer_tokens.dart';
import '../widgets/composer/composer_dictation_binding.dart';
import '../widgets/composer/composer_editor.dart';
import '../widgets/composer/composer_emoji_input.dart';
import '../widgets/composer/composer_panel.dart';
import '../widgets/composer/composer_tool_strip.dart';
import '../widgets/composer/smiley_editing_controller.dart';
import '../ui/app_button.dart';
import '../design/chat_tokens.dart';
import '../design/surfaces.dart';
import '../widgets/chhers_loader.dart';
import '../widgets/avatar_image.dart';
import '../design/motion.dart';
import '../design/typography.dart';
import '../ui/feedback.dart';
import '../ui/chat.dart';

import '../data/message_repository.dart';
import '../di.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../models/models.dart';
import '../widgets/state_view.dart';

class PmThreadPage extends StatefulWidget {
  final PmConversation conversation;
  final MessageRepository? repository;
  final SmileyStore? smilies;

  const PmThreadPage({
    super.key,
    required this.conversation,
    this.repository,
    this.smilies,
  });
  @override
  State<PmThreadPage> createState() => _PmThreadPageState();
}

class _PmThreadPageState extends State<PmThreadPage> {
  static const _latestSliver = ValueKey('pm-latest-messages');
  final _input = SmileyEditingController();
  final _focus = FocusNode();
  ComposerEmojiInput? _emoji;
  ComposerDictationBinding? _dictation;
  final _scroll = ScrollController();
  final _composerKey = GlobalKey();
  List<PmMessage> _messages = const [];
  List<PmMessage> _serverMessages = const [];
  final _localReplies = <_LocalReply>[];
  // Preserve the bubble's state when a server ID replaces a local receipt.
  final _receiptKeys = <Object, _LocalReply>{};
  final _receipts = <PmMessage, _LocalReply>{};
  bool _loading = false;
  bool _loadingOlder = false;
  bool _olderScheduled = false;
  bool _pullingToRefresh = false;
  Future<void>? _historyLoad;
  String? _olderUrl;
  String? _latestOlderUrl;
  Object? _olderBefore;
  Object? _latestFirst;
  Object? _firstOpened;
  int _historyCount = 0;
  bool _sending = false;
  bool _loaded = false;
  Object? _loadError;
  bool _failedOlder = false;
  bool _scrollWhenReady = false;
  int _endScrollRevision = 0;
  bool get _hasUnconfirmedReply => _localReplies.any(
    (reply) => reply.result?.kind == PostResultKind.unknown,
  );
  MessageRepository get _repository => widget.repository ?? messageRepo;
  bool get _announcement =>
      Uri.tryParse(widget.conversation.viewUrl)?.queryParameters['subop'] ==
      'viewg';

  @override
  void initState() {
    super.initState();
    if (!_announcement) {
      _emoji = ComposerEmojiInput(
        input: _input,
        focus: _focus,
        store: widget.smilies ?? smileyStore,
        onChanged: _emojiChanged,
      );
    }
    _load(scrollToEnd: true);
  }

  void _emojiChanged() => setState(() {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _emoji?.updateMedia(context);
  }

  @override
  void dispose() {
    _emoji?.dispose();
    _dictation?.dispose();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({
    bool scrollToEnd = false,
    bool animateScroll = false,
    bool older = false,
  }) async {
    final pending = _historyLoad;
    if (!older && pending != null) {
      await pending;
      if (!mounted) return;
    }
    if (_loading) return;
    final url = older ? _olderUrl : widget.conversation.viewUrl;
    if (url == null) return;
    setState(() {
      _loading = true;
      _loadingOlder = older;
      _loadError = null;
    });
    try {
      final result = await _repository.conversation(url, refresh: true);
      if (!mounted) return;
      setState(() {
        final incoming = _keyedMessages(result.items);
        final first = incoming.keys.firstOrNull;
        final combined = _mergePage(
          incoming,
          before: older ? _olderBefore : null,
        );
        if (older) {
          for (final reply in _localReplies) {
            reply.knownMessages.addAll(incoming.keys);
          }
        }
        if (older ||
            first != _latestFirst ||
            result.olderUrl != _latestOlderUrl) {
          _olderUrl = result.olderUrl;
          if (first != null || !older) _olderBefore = first;
        }
        if (!older) {
          _latestFirst = first;
          _latestOlderUrl = result.olderUrl;
          _firstOpened ??= first;
        }
        final keys = _keyedMessages(combined).keys.toList();
        final firstOpened = _firstOpened;
        _historyCount = firstOpened == null
            ? 0
            : keys.indexOf(firstOpened).clamp(0, keys.length);
        _reconcile(combined);
        _loaded = true;
        if (!_announcement) {
          _dictation ??= ComposerDictationBinding(
            editor: _input,
            onChanged: () => setState(() {}),
          );
        }
      });
      if (scrollToEnd) _scrollToEnd(animate: animateScroll);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e;
          _failedOlder = older;
          if (e is PageMessage &&
              (e.kind == PageMessageKind.loginRequired ||
                  e.kind == PageMessageKind.permissionDenied)) {
            _messages = const [];
            _serverMessages = const [];
            _olderUrl = _latestOlderUrl = null;
            _olderBefore = _latestFirst = _firstOpened = null;
            _historyCount = 0;
            _localReplies.clear();
            _receiptKeys.clear();
            _receipts.clear();
            _loaded = false;
            _dictation?.dispose();
            _dictation = null;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = _loadingOlder = false);
        if (older) _scheduleOlder();
      }
    }
  }

  List<PmMessage> _mergePage(
    Map<Object, PmMessage> incoming, {
    Object? before,
  }) {
    final current = _keyedMessages(_serverMessages).entries.toList();
    final positions = {
      for (final (index, entry) in current.indexed) entry.key: index,
    };
    var insertion = before == null ? current.length : positions[before] ?? 0;
    final additions = <int, List<PmMessage>>{};
    // An overlapping message anchors new rows to their place in the timeline.
    for (final entry in incoming.entries.toList().reversed) {
      if (positions[entry.key] case final index?) {
        insertion = index;
      } else {
        (additions[insertion] ??= []).add(entry.value);
      }
    }
    return [
      for (var i = 0; i <= current.length; i++) ...[
        ...?additions[i]?.reversed,
        if (i < current.length) incoming[current[i].key] ?? current[i].value,
      ],
    ];
  }

  Future<void> _loadOlder() async {
    if (_loading || _olderUrl == null) return;
    final pending = _load(older: true);
    _historyLoad = pending;
    try {
      await pending;
    } finally {
      _historyLoad = null;
    }
  }

  void _scheduleOlder() {
    if (_olderScheduled || _olderUrl == null || _loadError != null) return;
    _olderScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _olderScheduled = false;
      if (mounted &&
          _scroll.hasClients &&
          _scroll.position.extentBefore < 180 &&
          _loadError == null) {
        unawaited(_loadOlder());
      }
    });
    binding.ensureVisualUpdate();
  }

  bool _isMine(PmMessage message) =>
      message.fromSelf ||
      (chhSession.badges.uid != null &&
          message.authorUid == chhSession.badges.uid);

  String _matchingText(String text) =>
      text.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trim();

  List<InlineNode> _smileyNodes(String text) {
    final catalog = _input.catalog;
    if (catalog == null) return const [];
    final nodes = <InlineNode>[];
    var offset = 0;
    for (final match in catalog.codePattern.allMatches(text)) {
      if (offset < match.start) {
        nodes.add(InlineText(text.substring(offset, match.start)));
      }
      nodes.add(InlineSmiley(catalog.byCode[match.group(0)]!.url));
      offset = match.end;
    }
    if (offset == 0) return const [];
    if (offset < text.length) nodes.add(InlineText(text.substring(offset)));
    return nodes;
  }

  String _messageKey(PmMessage message) => _matchingText(
    message.nodes.isEmpty
        ? message.text
        : message.nodes
              .map(
                (node) => switch (node) {
                  InlineText(:final text) || InlineLink(:final text) => text,
                  InlineSmiley(:final url) =>
                    '\uFFFC${Uri.tryParse(url)?.path ?? url}\uFFFC',
                },
              )
              .join(),
  );

  Map<Object, PmMessage> _keyedMessages(List<PmMessage> messages) {
    final occurrences = <Object, int>{};
    final keyed = <Object, PmMessage>{};
    for (final m in messages) {
      final content = (
        m.authorUid,
        m.author,
        _messageKey(m),
        m.timeRaw,
        m.fromSelf,
      );
      final occurrence = occurrences.update(
        content,
        (n) => n + 1,
        ifAbsent: () => 0,
      );
      keyed[m.pmid ?? (content, occurrence)] = m;
    }
    return keyed;
  }

  void _reconcile(List<PmMessage> messages) {
    final incoming = _keyedMessages(messages);
    final matched = <Object>{};
    _localReplies.removeWhere((reply) {
      final expected = _messageKey(reply.message);
      for (final entry in incoming.entries) {
        if (!reply.knownMessages.contains(entry.key) &&
            !matched.contains(entry.key) &&
            _isMine(entry.value) &&
            (entry.value.nodes.isEmpty
                ? _matchingText(entry.value.text) ==
                      _matchingText(reply.message.text)
                : _messageKey(entry.value) == expected)) {
          matched.add(entry.key);
          if (reply.result?.kind == PostResultKind.unknown &&
              _input.text.trim() == reply.message.text) {
            _input.clear();
          }
          reply.observed = true;
          _receiptKeys[entry.key] = reply;
          return true;
        }
      }
      return false;
    });
    // 同一条源站消息只能替代一个本地回显；历史同文消息也不能误匹配。
    for (final reply in _localReplies) {
      reply.knownMessages.addAll(matched);
    }
    _receipts.clear();
    for (final entry in incoming.entries) {
      final receipt = _receiptKeys[entry.key];
      if (receipt != null) _receipts[entry.value] = receipt;
    }
    _serverMessages = messages;
    _messages = [...messages, ..._localReplies.map((r) => r.message)];
  }

  void _scrollToEnd({bool animate = false}) {
    final revision = ++_endScrollRevision;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) async {
      if (!mounted || revision != _endScrollRevision) return;
      if (!_scroll.hasClients) {
        _scrollWhenReady = true;
        return;
      }
      final position = _scroll.position;
      var end = position.maxScrollExtent;
      if (animate && !MediaQuery.disableAnimationsOf(context)) {
        await AppMotion.scrollTo(position, end);
      } else {
        position.jumpTo(end);
      }
      // A lazy list can refine its end after it lays out taller bubbles.
      void settle(Duration _) {
        if (!mounted ||
            revision != _endScrollRevision ||
            !_scroll.hasClients ||
            position.isScrollingNotifier.value ||
            position.maxScrollExtent == end) {
          return;
        }
        end = position.maxScrollExtent;
        position.jumpTo(end);
        binding.addPostFrameCallback(settle);
      }

      binding.addPostFrameCallback(settle);
      binding.ensureVisualUpdate();
    });
  }

  Future<void> _send([_LocalReply? retry]) async {
    final text = retry?.message.text ?? _input.text.trim();
    if (_sending ||
        _dictation?.active == true ||
        !_loaded ||
        _announcement ||
        text.isEmpty ||
        _hasUnconfirmedReply) {
      return;
    }
    if (retry == null) _dictation?.controller.dismissReview();
    final previousFailure = _localReplies
        .where(
          (r) =>
              r.result != null &&
              !r.result!.isSuccess &&
              r.message.text == text,
        )
        .firstOrNull;
    final box = _composerKey.currentContext?.findRenderObject() as RenderBox?;
    final reply =
        retry ??
        previousFailure ??
        _LocalReply(
          PmMessage(
            author: '您',
            fromSelf: true,
            text: text,
            timeRaw: '',
            nodes: _smileyNodes(text),
          ),
          _keyedMessages(_serverMessages).keys.toSet(),
          originY: box?.localToGlobal(Offset.zero).dy,
        );
    setState(() {
      _sending = true;
      reply.result = null;
      if (!_localReplies.contains(reply)) _localReplies.add(reply);
      _reconcile(_serverMessages);
    });
    _scrollToEnd(animate: true);
    PostResult result;
    try {
      result = await _repository.reply(
        viewUrl: widget.conversation.viewUrl,
        message: text,
      );
    } on PageMessage catch (e) {
      result = PostResult(
        e.kind == PageMessageKind.loginRequired
            ? PostResultKind.loginRequired
            : e.kind == PageMessageKind.permissionDenied
            ? PostResultKind.permissionDenied
            : PostResultKind.failed,
        e.text,
      );
    } catch (_) {
      // A transport exception does not establish whether the server accepted it.
      result = const PostResult(PostResultKind.unknown, '发送结果未确认，请刷新会话');
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      reply.result = result;
      _reconcile(_serverMessages);
    });
    if (result.isSuccess || reply.observed) {
      if (_input.text.trim() == text) _input.clear();
      _emoji?.dismiss();
      _focus.unfocus();
      _scrollToEnd(animate: true);
      AppToast.show(context, '已发送');
      unawaited(_load(scrollToEnd: true, animateScroll: true));
    }
  }

  Future<void> _login() async {
    await Navigator.of(context).pushNamed('/login');
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final scaffold = CompactScaffold(
      title: widget.conversation.peer,
      background: t.canvas,
      centerTitle: true,
      titleWidget: Row(
        key: const ValueKey('compact-scaffold-title'),
        mainAxisSize: MainAxisSize.min,
        children: [
          AvatarImage(
            url: widget.conversation.avatarUrl,
            name: widget.conversation.peer,
            size: ChatTokens.headerAvatar,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              widget.conversation.peer,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.headline.copyWith(color: t.text),
            ),
          ),
        ],
      ),
      showBack: Navigator.canPop(context),
      resizeToAvoidBottomInset: true,
      body: Column(
        children: [
          Expanded(
            child: ChhersLoadingTransition(
              child: _loading && !_loaded ? null : _body(t),
              onContentReady: () {
                if (!_scroll.hasClients) return;
                if (_scrollWhenReady) {
                  _scrollWhenReady = false;
                  _scrollToEnd();
                }
                final position = _scroll.position;
                if (position.maxScrollExtent - position.minScrollExtent <= .5) {
                  _scheduleOlder();
                }
              },
            ),
          ),
          if (_announcement) _announcementBar(t) else if (_loaded) _composer(),
          if (_emoji case final emoji? when _loaded)
            emoji.dock(
              context,
              enabled: !_sending && _dictation?.active != true,
            ),
        ],
      ),
    );
    return PopScope(
      canPop: _emoji?.isOpen != true,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _emoji?.dismiss();
      },
      child: scaffold,
    );
  }

  Widget _body(AppTokens t) {
    final error = _loadError;
    if (error != null && !_loaded) {
      if (error is PageMessage) {
        final login = error.kind == PageMessageKind.loginRequired;
        return StateView(
          icon: login ? AppIcons.lock : AppIcons.info,
          message: login ? '登录后查看消息' : error.text,
          actionLabel: login ? '登录' : '重试',
          onAction: login ? _login : () => _load(),
        );
      }
      return StateView.error(error, onRetry: () => _load());
    }
    final padding = ChatTokens.listPadding.resolve(Directionality.of(context));
    final hasHistory = _historyCount > 0;
    final header = _historyStatus(error);
    return ChhersRefreshIndicator(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth != 0) return false;
          if (notification is ScrollStartNotification &&
              notification.dragDetails != null) {
            _endScrollRevision++;
            _pullingToRefresh = notification.metrics.extentBefore == 0;
          } else if (notification is ScrollEndNotification) {
            _pullingToRefresh = false;
          }
          final towardHistory = switch (notification) {
            ScrollUpdateNotification(:final scrollDelta) =>
              (scrollDelta ?? 0) < 0,
            OverscrollNotification(:final overscroll) => overscroll < 0,
            _ => false,
          };
          if (!_pullingToRefresh &&
              towardHistory &&
              notification.metrics.extentBefore < 180) {
            _scheduleOlder();
          }
          return false;
        },
        child: CustomScrollView(
          controller: _scroll,
          center: _latestSliver,
          physics: const _ConversationScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
          ),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (hasHistory)
              SliverPadding(
                padding: padding.copyWith(bottom: 0),
                sliver: SliverList.builder(
                  itemCount: _historyCount + 1,
                  findChildIndexCallback: (key) => _indexOfRow(
                    key,
                    start: 0,
                    end: _historyCount,
                    reverse: true,
                  ),
                  itemBuilder: (_, index) => index == _historyCount
                      ? header
                      : _messageRow(_historyCount - index - 1),
                ),
              )
            else if (_loadingOlder)
              SliverToBoxAdapter(child: header),
            SliverPadding(
              key: _latestSliver,
              padding: hasHistory ? padding.copyWith(top: 0) : padding,
              sliver: SliverList.builder(
                itemCount:
                    _messages.length - _historyCount + (hasHistory ? 0 : 1),
                findChildIndexCallback: (key) => _indexOfRow(
                  key,
                  start: _historyCount,
                  end: _messages.length,
                  leading: hasHistory ? 0 : 1,
                ),
                itemBuilder: (_, index) => !hasHistory && index == 0
                    ? (_loadingOlder ? const SizedBox.shrink() : header)
                    : _messageRow(_historyCount + index - (hasHistory ? 0 : 1)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _historyStatus(Object? error) {
    if (_messages.isEmpty) {
      if (_announcement) {
        return SizedBox(
          height: 280,
          child: StateView(
            icon: AppIcons.info,
            message: '暂时无法显示公共消息',
            actionLabel: '刷新',
            onAction: () => _load(),
          ),
        );
      }
      return const SizedBox(height: 280, child: Center(child: Text('这里还没有消息')));
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: AppButton(
          label: '刷新未完成，轻点重试',
          variant: AppButtonVariant.plain,
          icon: AppIcons.refresh,
          onPressed: _failedOlder ? _loadOlder : () => _load(),
        ),
      );
    }
    return _loadingOlder
        ? const ListFooter(loading: true)
        : const SizedBox.shrink();
  }

  _LocalReply? _receiptFor(PmMessage message) =>
      _localReplies.where((r) => identical(r.message, message)).firstOrNull ??
      _receipts[message];

  Key _rowKey(int index, _LocalReply? local) {
    final message = _messages[index];
    return local != null
        ? ObjectKey(local)
        : ValueKey(message.pmid ?? (message.text, message.timeRaw, index));
  }

  int? _indexOfRow(
    Key key, {
    required int start,
    required int end,
    int leading = 0,
    bool reverse = false,
  }) {
    for (var i = start; i < end; i++) {
      if (_rowKey(i, _receiptFor(_messages[i])) == key) {
        return reverse ? end - i - 1 : i - start + leading;
      }
    }
    return null;
  }

  Widget _messageRow(int i) {
    final message = _messages[i];
    final mine = _isMine(message);
    final stamp = chatShowsTimestamp(message, i > 0 ? _messages[i - 1] : null);
    final previous = i > 0 && !stamp && _isMine(_messages[i - 1]) == mine;
    final sameDay =
        stamp &&
        i > 0 &&
        DateUtils.isSameDay(
          parseSiteTime(message.timeRaw),
          parseSiteTime(_messages[i - 1].timeRaw),
        );
    final local = _receiptFor(message);
    final row = _ConversationMessage(
      key: ValueKey(
        local ?? message.pmid ?? (message.text, message.timeRaw, i),
      ),
      message: message,
      copyText: local?.message.text,
      isMine: mine,
      time: !stamp
          ? null
          : sameDay
          ? messageClock(message.timeRaw)
          : formatDisplayTime(raw: message.timeRaw),
      joinsPrevious: previous,
      avatarUrl: widget.conversation.avatarUrl,
      peer: widget.conversation.peer,
      pending:
          local != null &&
          !local.observed &&
          (local.result == null || !local.result!.isSuccess),
      failure:
          local?.result != null && !local!.observed && !local.result!.isSuccess
          ? local.result
          : null,
      onRetry: _sending ? null : () => _send(local),
      onRefresh: () => _load(),
      onLogin: _login,
    );
    return local == null
        ? row
        : ChatArrival(
            key: ObjectKey(local),
            originY: local.originY,
            animate: !local.arrived,
            onSettled: () {
              local.arrived = true;
              _scrollToEnd(animate: true);
            },
            child: row,
          );
  }

  Widget _composer() {
    final dictation = _dictation!;
    final t = AppTokens.of(context);
    final voice = dictation.bar(enabled: !_sending);
    return SafeArea(
      top: false,
      bottom: _emoji?.reservesSpace != true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
        child: dictation.scope(
          enabled: !_sending,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              dictation.status(chat: true, enabled: !_sending),
              KeyedSubtree(
                key: _composerKey,
                child: DecoratedBox(
                  key: const ValueKey('pm-composer'),
                  decoration: AppFaces.floating(
                    t,
                    radius: ChatTokens.composerRadius,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            ?_emoji?.tool(
                              enabled: !_sending && !dictation.active,
                            ),
                            Expanded(
                              child: ComposerEditor(
                                fieldKey: const ValueKey('pm-input'),
                                controller: _input,
                                dictation: dictation.controller,
                                focusNode: _focus,
                                hintText: '发私信…',
                                enabled: !_sending,
                                onTap: dictation.active
                                    ? null
                                    : _emoji?.showKeyboard,
                                chat: true,
                              ),
                            ),
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _input,
                              builder: (context, value, _) => IconButton(
                                key: const ValueKey('pm-send'),
                                tooltip: _sending ? '发送中' : '发送',
                                constraints: const BoxConstraints.tightFor(
                                  width: 44,
                                  height: 44,
                                ),
                                style: IconButton.styleFrom(
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                iconSize: 22,
                                color: t.text,
                                disabledColor: t.text3,
                                icon: _sending
                                    ? ChhersSpinner(
                                        active: true,
                                        color: t.text2,
                                      )
                                    : const Icon(AppIcons.send),
                                onPressed:
                                    _sending ||
                                        dictation.active ||
                                        value.text.trim().isEmpty ||
                                        _hasUnconfirmedReply
                                    ? null
                                    : _send,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (voice != null)
                        ComposerToolStrip(
                          voice: voice,
                          voiceActive: dictation.barExpanded,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _announcementBar(AppTokens t) => ComposerPanel.docked(
    key: const ValueKey('pm-announcement'),
    editor: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 14, 0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: ComposerTokens.chatInputMinHeight,
        ),
        child: Padding(
          padding: ComposerTokens.chatInputPadding,
          child: Text(
            '公共消息不能回复',
            style: ComposerTokens.chatBody.copyWith(color: t.text3),
          ),
        ),
      ),
    ),
    toolbar: const SizedBox(height: ComposerTokens.strip),
  );
}

/// Keep the latest message above the dock as the input or keyboard resizes it.
class _ConversationScrollPhysics extends ScrollPhysics {
  const _ConversationScrollPhysics({super.parent});

  @override
  _ConversationScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _ConversationScrollPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (!isScrolling &&
        oldPosition.viewportDimension != newPosition.viewportDimension &&
        (oldPosition.pixels - oldPosition.maxScrollExtent).abs() <=
            toleranceFor(oldPosition).distance) {
      return newPosition.maxScrollExtent;
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

class _LocalReply {
  final PmMessage message;
  final Set<Object> knownMessages;
  final double? originY;
  PostResult? result;
  bool observed = false;
  bool arrived = false;
  _LocalReply(this.message, this.knownMessages, {this.originY});
}

class _ConversationMessage extends StatelessWidget {
  final PmMessage message;
  final String? copyText;
  final bool isMine, joinsPrevious, pending;
  final String? time;
  final String? avatarUrl;
  final String peer;
  final PostResult? failure;
  final VoidCallback? onRetry;
  final VoidCallback onRefresh, onLogin;
  const _ConversationMessage({
    super.key,
    required this.message,
    this.copyText,
    required this.isMine,
    required this.time,
    required this.joinsPrevious,
    required this.avatarUrl,
    required this.peer,
    required this.pending,
    required this.failure,
    required this.onRetry,
    required this.onRefresh,
    required this.onLogin,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final unknown = failure?.kind == PostResultKind.unknown;
    final login = failure?.kind == PostResultKind.loginRequired;
    final denied = failure?.kind == PostResultKind.permissionDenied;
    final errorText = unknown
        ? '发送结果未确认，请刷新会话'
        : login || denied
        ? failure!.message
        : '未送达，轻点重试';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (time case final stamp?)
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: Text(
              stamp,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              key: ValueKey('pm-time-${message.timeRaw}'),
              style: AppType.caption.copyWith(
                color: t.text3,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        Padding(
          padding: EdgeInsets.only(top: time == null ? 6 : 0),
          child: Row(
            mainAxisAlignment: isMine
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isMine) ...[
                if (!joinsPrevious)
                  AvatarImage(
                    url: avatarUrl,
                    name: peer,
                    size: ChatTokens.avatar,
                  )
                else
                  const SizedBox(width: ChatTokens.avatar),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: isMine ? 260 : 232),
                  child: ChatBubble(
                    text:
                        copyText ??
                        (message.nodes.isEmpty
                            ? message.text
                            : message.nodes
                                  .map(
                                    (node) => switch (node) {
                                      InlineText(:final text) ||
                                      InlineLink(:final text) => text,
                                      InlineSmiley() => '[表情]',
                                    },
                                  )
                                  .join()),
                    nodes: message.nodes,
                    mine: isMine,
                    pending: pending,
                  ),
                ),
              ),
            ],
          ),
        ),
        // The reveal only lays out this newly introduced failure row.
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppMotion.revealDuration,
          curve: AppMotion.revealCurve,
          alignment: Alignment.topRight,
          child: failure == null
              ? const SizedBox.shrink()
              : Align(
                  alignment: Alignment.centerRight,
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (unknown || login || denied)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              errorText,
                              style: AppType.footnote.copyWith(color: t.warn),
                            ),
                          ),
                        AppButton(
                          label: unknown
                              ? '刷新'
                              : login
                              ? '登录'
                              : denied
                              ? '刷新'
                              : errorText,
                          variant: AppButtonVariant.plain,
                          onPressed: unknown || denied
                              ? onRefresh
                              : login
                              ? onLogin
                              : onRetry,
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
