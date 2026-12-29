/// 我的页：身份、快捷入口和工具卡。
library;

import 'dart:async';

import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart' show SolarIconsOutline;
import '../models/models.dart';
import '../data/space_repository.dart';
import '../core/chh_urls.dart';
import '../parser/header_parser.dart';
import '../di.dart';
import '../widgets/large_title_scaffold.dart';
import '../widgets/museum_me_card.dart';
import '../widgets/lacquer_tab_scaffold.dart';
import '../widgets/account_widgets.dart';
import '../widgets/account_switcher_sheet.dart';
import '../widgets/level_badge.dart';
import '../design/level_tokens.dart';
import '../design/brand.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/surfaces.dart';
import '../design/icons.dart';
import '../design/shapes.dart';
import '../ui/grouped.dart';
import '../ui/chrome_button.dart';
import '../ui/press.dart';
import '../update/update_controller.dart';
import 'favorites_page.dart';
import 'follow_block_page.dart';
import 'history_page.dart';
import 'medals_page.dart';
import 'my_threads_page.dart';
import 'credit_log_page.dart';
import 'login_page.dart';
import 'support_page.dart';
import 'user_page.dart';

class MePage extends StatelessWidget {
  const MePage({super.key, this.repository});
  final SpaceRepository? repository;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
    key: const PageStorageKey('me-tab-scroll'),
    child: _ProfileMe(repository: repository ?? spaceRepo),
  );
}

/// 推送路由用的纸面版本(二级页不上漆)
class MeFallbackPage extends StatelessWidget {
  const MeFallbackPage({super.key, this.repository});
  final SpaceRepository? repository;
  @override
  Widget build(BuildContext context) => LargeTitleScaffold(
    title: '我的',
    surface: AppSurface.grouped,
    body: MeBody(withIdentity: true, repository: repository),
  );
}

/// A session change invalidates pending reads before a different account can be painted.
class _ProfileMe extends StatefulWidget {
  const _ProfileMe({required this.repository, this.fallback = false});
  final SpaceRepository repository;
  final bool fallback;
  @override
  State<_ProfileMe> createState() => _ProfileMeState();
}

class _ProfileMeState extends State<_ProfileMe> {
  static const _profileFreshness = Duration(seconds: 60);

  UserProfile? _profile;
  String? _uid;
  int _auth = -1;
  int _request = 0;
  bool _logged = false;
  bool _loading = false;
  bool? _active;
  DateTime? _lastProfileSuccess;
  VoidCallback? _cancelReentry;

  @override
  void initState() {
    super.initState();
    chhSession.addListener(_sessionChanged);
    widget.repository.meCache.addListener(_cacheLoaded);
    _syncSession(initial: true);
  }

  void _cacheLoaded() {
    if (!mounted || _profile != null || _uid == null) return;
    final cached = widget.repository.meCache.forUser(_uid!);
    if (cached != null) setState(() => _profile = cached);
  }

  bool get _profileRefreshDue {
    final lastSuccess = _lastProfileSuccess;
    return lastSuccess == null ||
        widget.repository.client.now().difference(lastSuccess) >=
            _profileFreshness;
  }

  UserProfile? _newSnapshot(String uid) {
    final cached = widget.repository.meCache.forUser(uid);
    // The cache copies profiles and keeps only the fields this page displays.
    Object fields(UserProfile p) =>
        (p.name, p.group, p.groupId, p.credits, p.threads, p.replies);
    final displayed = _profile;
    if (cached == null ||
        (displayed != null && fields(cached) == fields(displayed))) {
      return null;
    }
    return cached;
  }

  void _activityChanged(
    bool active,
    ModalRoute<dynamic>? route,
    Duration exitDelay,
  ) {
    final wasActive = _active;
    _active = active;
    _cancelScheduledReentry();
    final uid = _uid;
    if (!active || wasActive == null || uid == null) return;
    if (!_profileRefreshDue && _newSnapshot(uid) == null) return;

    final exit = route?.secondaryAnimation;
    var cancelled = false;
    Timer? delay;
    void finish() {
      // Recheck after the frame has applied any re-cover or tab change.
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        if (cancelled || !mounted) return;
        _cancelScheduledReentry();
        if (route?.isCurrent == false) return;
        final cached = _newSnapshot(uid);
        if (cached != null) setState(() => _profile = cached);
        if (!_loading && _profileRefreshDue) {
          unawaited(_load(refresh: true, background: true));
        }
      });
      binding.ensureVisualUpdate();
    }

    void onExitStatus(AnimationStatus status) {
      if (status == AnimationStatus.dismissed) finish();
    }

    _cancelReentry = () {
      cancelled = true;
      delay?.cancel();
      exit?.removeStatusListener(onExitStatus);
    };
    if (exit != null && !exit.isDismissed) {
      exit.addStatusListener(onExitStatus);
    } else if (exitDelay > Duration.zero) {
      delay = Timer(exitDelay, finish);
    } else {
      finish();
    }
  }

  void _cancelScheduledReentry() {
    _cancelReentry?.call();
    _cancelReentry = null;
  }

  void _syncSession({bool initial = false}) {
    final logged = chhSession.loggedIn;
    final auth = chhSession.authenticationRevision;
    final uid = logged
        ? chhSession.badges.uid ?? (auth == _auth ? _uid : null)
        : null;
    if (logged == _logged && uid == _uid && auth == _auth) return;
    final sameAccount = logged && _logged && uid != null && uid == _uid;
    _cancelScheduledReentry();
    _lastProfileSuccess = null;
    _logged = logged;
    _uid = uid;
    _auth = auth;
    _request++;
    if (!logged || uid != null) widget.repository.meCache.select(uid);
    _profile = sameAccount
        ? _profile
        : (uid == null ? null : widget.repository.meCache.forUser(uid));
    _loading = false;
    if (uid != null) {
      unawaited(_load(refresh: !initial || _profile != null, background: true));
    }
  }

  void _sessionChanged() {
    _syncSession();
    if (mounted) setState(() {});
  }

  Future<void> _load({required bool refresh, bool background = false}) async {
    final uid = _uid;
    if (uid == null) return;
    final auth = _auth;
    final repository = widget.repository;
    final generation = repository.client.cacheGeneration;
    final request = ++_request;
    _loading = true;
    try {
      final profile = await repository.profile(uid, refresh: refresh);
      if (request != _request ||
          generation != repository.client.cacheGeneration ||
          auth != chhSession.authenticationRevision ||
          !chhSession.loggedIn ||
          (chhSession.badges.uid != null && chhSession.badges.uid != uid)) {
        return;
      }
      if (profile.uid != uid) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      repository.meCache.put(profile);
      if (!mounted) return;
      _lastProfileSuccess = repository.client.now();
      setState(() {
        if (!background || _profile == null) _profile = profile;
        _loading = false;
      });
    } catch (_) {
      // A failed background read leaves the displayed snapshot unchanged.
    } finally {
      if (mounted && request == _request && _loading) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _refresh() async {
    // Header hydration still goes through the existing session observer.
    // Even if it fails, give profile data its own refresh attempt.
    try {
      await chhClient.getHtml(ChhUrls.forumIndex(), refresh: true);
    } finally {
      if (mounted) {
        final pending = _load(refresh: true);
        setState(() {});
        await pending;
      }
    }
  }

  @override
  void dispose() {
    _cancelScheduledReentry();
    widget.repository.meCache.removeListener(_cacheLoaded);
    chhSession.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      _buildBody(context),
      Positioned(
        top: 0,
        left: 0,
        child: _MeActivityProbe(onChanged: _activityChanged),
      ),
    ],
  );

  Widget _buildBody(BuildContext context) {
    final header = chhSession.badges;
    final me = _logged && _uid != null
        ? HeaderBadges(
            notices: header.notices,
            messages: header.messages,
            uid: _uid,
            userName: header.userName ?? _profile?.name,
          )
        : header;

    final identity = _Identity(
      me: me,
      logged: _logged,
      profile: _profile,
      loading: _loading,
    );
    final cards = <Widget>[
      identity,
      const SizedBox(height: MeTokens.cardGap),
      const MuseumMeCard(),
      if (_logged) ...[
        const _Entries(),
        const SizedBox(height: MeTokens.cardGap),
      ],
      const _Tools(),
    ];
    if (widget.fallback) {
      return ListView(
        padding: const EdgeInsets.all(AppSpace.groupInset),
        children: [...cards, const _Colophon()],
      );
    }
    return LacquerTabScaffold(
      mistyCompact: true,
      mistyContentGap: MeTokens.cardGap,
      headerBody: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.groupInset,
          MeTokens.identityTitleGap,
          AppSpace.groupInset,
          0,
        ),
        child: identity,
      ),
      title: '我的',
      compactTitle: SlidingCompactTitle(
        paper: true,
        title: _logged ? (me.userName ?? '已登录') : '未登录',
        discussion: false,
      ),
      compactLeading: _logged
          ? AccountAvatar(
              name: me.userName ?? '已登录',
              url: me.avatarUrl,
              size: MeTokens.compactAvatar,
            )
          : null,
      onRefresh: _refresh,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.groupInset),
          sliver: SliverList.list(
            children: [
              const MuseumMeCard(),
              if (_logged) ...[
                const _Entries(),
                const SizedBox(height: MeTokens.cardGap),
              ],
              const _Tools(),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: _Colophon()),
      ],
    );
  }
}

class _MeActivityProbe extends StatefulWidget {
  const _MeActivityProbe({required this.onChanged});

  final void Function(
    bool active,
    ModalRoute<dynamic>? route,
    Duration exitDelay,
  )
  onChanged;

  @override
  State<_MeActivityProbe> createState() => _MeActivityProbeState();
}

class _MeActivityProbeState extends State<_MeActivityProbe> {
  bool? _active;
  bool? _current;
  Stopwatch? _sinceUncovered;

  @override
  Widget build(BuildContext context) {
    final enabled = TickerMode.valuesOf(context).enabled;
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && _current == false) {
      // A popup can start exiting while this tab is still hidden, without
      // driving the underlying secondary animation.
      (_sinceUncovered ??= GestureBinding.instance.samplingClock.stopwatch())
        ..reset()
        ..start();
    }
    _current = current;
    final active = enabled && current;
    if (active != _active) {
      _active = active;
      final sinceUncovered = _sinceUncovered;
      final exitDelay = sinceUncovered == null
          ? Duration.zero
          : AppMotion.sheetDuration - sinceUncovered.elapsed;
      widget.onChanged(active, ModalRoute.of(context), exitDelay);
    }
    return const SizedBox.shrink();
  }
}

class _Identity extends StatelessWidget {
  const _Identity({
    required this.me,
    required this.logged,
    required this.profile,
    required this.loading,
  });
  final HeaderBadges me;
  final bool logged;
  final UserProfile? profile;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final name = logged ? (me.userName ?? '已登录') : '未登录';
    final nameStyle = MeTokens.identityName.copyWith(color: t.text);
    final canOpen = logged && me.uid != null;
    final expired = logged && chhSession.currentExpired;
    final group = profile?.group?.trim();
    final complete =
        profile?.credits != null &&
        profile?.threads != null &&
        profile?.replies != null;
    final large = MediaQuery.textScalerOf(context).scale(1) >= 1.5;
    final action = !logged || expired
        ? _MeLoginButton(me: me, expired: expired)
        : canOpen
        ? const _MeHomeLabel()
        : const SizedBox.shrink();
    const metadataHeight = LevelTokens.height;
    final content = DecoratedBox(
      key: const ValueKey('me-identity-card'),
      decoration: AppFaces.sheet(t),
      child: Padding(
        padding: EdgeInsets.only(top: logged && !large ? 12 : 18, bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                key: const ValueKey('me-identity-row'),
                children: [
                  KeyedSubtree(
                    key: const ValueKey('me-identity-avatar'),
                    child: AccountAvatar(
                      name: name,
                      url: logged ? me.avatarUrl : null,
                      size: MeTokens.identityAvatar,
                    ),
                  ),
                  const SizedBox(width: MeTokens.identityGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (logged)
                          _MeAccountName(
                            name: name,
                            uid: me.uid,
                            style: nameStyle,
                          )
                        else
                          Text(name, style: nameStyle),
                        if (logged) ...[
                          const SizedBox(height: MeTokens.labelGap),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: metadataHeight,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              heightFactor: 1,
                              child: Wrap(
                                spacing: MeTokens.metadataGap,
                                runSpacing: MeTokens.labelGap,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (me.uid != null)
                                    Text(
                                      'UID ${me.uid}',
                                      style: MeTokens.identityMeta.copyWith(
                                        color: t.text3,
                                      ),
                                    ),
                                  if (expired)
                                    Text(
                                      '登录已失效',
                                      style: MeTokens.identityMeta.copyWith(
                                        color: t.warn,
                                      ),
                                    ),
                                  if (group != null && group.isNotEmpty)
                                    if (LevelDefinition.lookup(
                                          profile?.groupId,
                                        ) !=
                                        null)
                                      LevelBadge(gid: profile!.groupId)
                                    else
                                      Text(
                                        group,
                                        style: MeTokens.groupLabel.copyWith(
                                          color: t.text2,
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (large)
                          Align(alignment: Alignment.centerLeft, child: action),
                      ],
                    ),
                  ),
                  if (!large) ...[
                    const SizedBox(width: MeTokens.metadataGap),
                    logged && !expired
                        ? Transform.translate(
                            offset: const Offset(0, -12),
                            child: action,
                          )
                        : action,
                  ],
                ],
              ),
            ),
            if (logged && (loading || complete)) ...[
              const SizedBox(height: MeTokens.statsGap),
              if (!complete)
                SizedBox(
                  key: const ValueKey('me-stats-placeholder'),
                  height:
                      MeTokens.statsHeight *
                      MediaQuery.textScalerOf(context).scale(1),
                )
              else
                ConstrainedBox(
                  key: const ValueKey('me-stats'),
                  constraints: BoxConstraints(
                    minHeight:
                        MeTokens.statsHeight *
                        MediaQuery.textScalerOf(context).scale(1),
                  ),
                  child: AccountStats([
                    ('积分', profile!.credits!),
                    ('主题', profile!.threads!),
                    ('回帖', profile!.replies!),
                  ]),
                ),
            ],
          ],
        ),
      ),
    );
    return canOpen
        ? PressScale(
            onTap: () => _push(context, UserPage(uid: me.uid!)),
            semanticLabel: '主页',
            scale: AppPressScale.card,
            child: content,
          )
        : content;
  }
}

class _MeAccountName extends StatelessWidget {
  const _MeAccountName({
    required this.name,
    required this.uid,
    required this.style,
  });

  final String name;
  final String? uid;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: accountStore,
    builder: (context, _) {
      final t = AppTokens.of(context);
      final currentUid = uid ?? accountStore.currentUid;
      final otherUnread =
          currentUid != null &&
          accountStore.accounts.any(
            (account) =>
                account.uid != currentUid &&
                account.notices + account.messages > 0,
          );
      return Semantics(
        container: true,
        child: PressScale(
          key: const ValueKey('me-account-name'),
          semanticLabel: '切换账号，当前 $name${otherUnread ? '，其他账号有新消息' : ''}',
          scale: .9,
          onTap: () => showAccountSwitcher(context),
          surroundScaledChild: (chip) => ConstrainedBox(
            constraints: const BoxConstraints(minHeight: MeTokens.actionTarget),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ExcludeSemantics(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                chip,
              ],
            ),
          ),
          child: SizedBox.square(
            key: const ValueKey('me-account-caret'),
            dimension: 20,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Icon(AppIcons.down, size: 16, color: t.text3),
                ),
                Positioned(
                  top: -2,
                  right: -2,
                  child: DotBadge(visible: otherUnread, ringColor: t.sheet),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _MeLoginButton extends StatelessWidget {
  const _MeLoginButton({required this.me, required this.expired});

  final HeaderBadges me;
  final bool expired;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final label = expired ? '重新登录' : '登录';
    return Semantics(
      container: true,
      child: PressScale(
        semanticLabel: label,
        onTap: expired
            ? () => _openRelogin(context, me)
            : () => Navigator.of(context).pushNamed('/login'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: MeTokens.actionTarget),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(
                minHeight: MeTokens.loginHeight,
              ),
              padding: MeTokens.loginPadding,
              decoration: BoxDecoration(
                color: t.accent,
                borderRadius: BorderRadius.circular(AppRadii.full),
              ),
              child: Text(
                label,
                style: MeTokens.loginLabel.copyWith(color: t.onAccent),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MeHomeLabel extends StatelessWidget {
  const _MeHomeLabel();

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('主页', style: MeTokens.homeLabel.copyWith(color: t.text2)),
          const SizedBox(width: MeTokens.labelGap),
          Icon(AppIcons.forward, size: MeTokens.homeChevron, color: t.text3),
        ],
      ),
    );
  }
}

class _Entries extends StatelessWidget {
  const _Entries();

  @override
  Widget build(BuildContext context) {
    return LacEntryStrip(
      cells: [
        LacEntryCell(
          icon: AppIcons.article,
          label: '我的帖子',
          onTap: () => _push(context, const MyThreadsPage()),
        ),
        LacEntryCell(
          icon: AppIcons.bookmark,
          label: '我的收藏',
          onTap: () => _push(context, const FavoritesPage()),
        ),
        LacEntryCell(
          icon: SolarIconsOutline.history,
          label: '浏览历史',
          onTap: () => _push(context, const HistoryPage()),
        ),
        LacEntryCell(
          icon: AppIcons.credits,
          label: '积分记录',
          onTap: () => _push(context, const CreditLogPage()),
        ),
        LacEntryCell(
          icon: AppIcons.medal,
          label: '勋章',
          onTap: () => _push(context, const MedalsPage()),
        ),
      ],
    );
  }
}

class _Tools extends StatelessWidget {
  const _Tools();

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return DecoratedBox(
      key: const ValueKey('me-tools'),
      decoration: AppFaces.sheet(t),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppClip(
              radius: MeTokens.innerRadius,
              child: GroupedRow(
                title: '关注及黑名单',
                leading: const IconTile(
                  icon: SolarIconsOutline.usersGroupRounded,
                ),
                onTap: () => _push(context, const FollowBlockPage()),
              ),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([appUpdater, appearance]),
              builder: (context, _) => AppClip(
                radius: MeTokens.innerRadius,
                child: GroupedRow(
                  key: const ValueKey('me-settings'),
                  title: '设置',
                  leading: const IconTile(icon: AppIcons.settings),
                  dot: appUpdater.hasUpdate || !appearance.styleDotSeen,
                  onTap: () => Navigator.of(context).pushNamed('/settings'),
                ),
              ),
            ),
            AppClip(
              radius: MeTokens.innerRadius,
              child: GroupedRow(
                title: '支持开发',
                leading: const IconTile(icon: SolarIconsOutline.handHeart),
                onTap: () => _push(context, const SupportPage()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MeBody extends StatelessWidget {
  final bool withIdentity;
  const MeBody({super.key, this.withIdentity = false, this.repository});
  final SpaceRepository? repository;

  @override
  Widget build(BuildContext context) => withIdentity
      ? _ProfileMe(fallback: true, repository: repository ?? spaceRepo)
      : ListView(
          padding: const EdgeInsets.all(AppSpace.groupInset),
          children: const [_Tools(), _Colophon()],
        );
}

class _Colophon extends StatelessWidget {
  const _Colophon();
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Center(
          child: Text(appDisplayName, style: MeTokens.signature(t)),
        ),
      ),
    );
  }
}

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

void _openRelogin(BuildContext context, HeaderBadges me) {
  if (chhSession.accountOperationInProgress) return;
  final uid = me.uid ?? accountStore.currentUid;
  if (uid == null) {
    Navigator.of(context).pushNamed('/login');
    return;
  }
  _push(
    context,
    LoginPage.relogin(uid, me.userName ?? accountStore.find(uid)?.name ?? ''),
  );
}
