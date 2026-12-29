/// 依赖入口:一个 ChhClient 负责传输与缓存,仓库按域做解析编排
///
/// 后续复杂化时换 riverpod,当前规模直接用全局实例最直观。
/// 离线开发:flutter run --dart-define=chh_source=file(读 test_data 样本)
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'data/account_levels.dart';
import 'data/follow_index.dart';
import 'data/follow_poller.dart';
import 'data/forum_repository.dart';
import 'data/history_index.dart';
import 'data/link_preview_repository.dart';
import 'data/message_repository.dart';
import 'data/portal_repository.dart';
import 'data/post_repository.dart';
import 'data/rating_repository.dart';
import 'data/poll_repository.dart';
import 'data/post_interaction_repository.dart';
import 'data/user_block_index.dart';
import 'data/space_repository.dart';
import 'core/accounts.dart';
import 'core/app_info.dart';
import 'core/app_log.dart';
import 'core/app_paths.dart';
import 'core/appearance.dart';
import 'core/reading_prefs.dart';
import 'core/log_store.dart';
import 'core/message_notifications.dart';
import 'network/chh_client.dart';
import 'network/chh_session.dart';
import 'data/image_disk_cache.dart';
import 'data/thread_read_index.dart';
import 'data/favorite_repository.dart';
import 'data/user_group_levels.dart';
import 'museum/museum_downloader.dart';
import 'museum/museum_media.dart';
import 'museum/museum_models.dart';
import 'museum/museum_store.dart';
import 'network/cookie_jar.dart';
import 'network/direct_fetcher.dart';
import 'parser/background_parser.dart';
import 'ui/feedback.dart';
import 'widgets/cached_net_image.dart';
import 'widgets/net_image.dart';
import 'update/update_endpoints.dart';
import 'update/update_platform.dart';
import 'voice/audio_capture.dart';
import 'voice/speech_engine.dart';
import 'voice/tencent_asr_engine.dart';
import 'voice/voice_availability.dart';
import 'voice/voice_service_client.dart';

final ChhClient chhClient = ChhClient.createDefault();
final appNavigatorKey = GlobalKey<NavigatorState>();

final MuseumStore museumStore = MuseumStore();
MuseumDownloader museumDownloader = MuseumDownloader(
  store: museumStore,
  client: chhClient,
  loggedIn: () => chhSession.loggedIn && !chhSession.currentExpired,
  images: HttpMuseumImageFetcher(
    headers: chhImageHeaders,
    cookieHeader: _siteCookies,
    cached: (url) => imageDiskCache.fileFor(url),
  ),
);

/// 馆藏解析存下的页用的;测试换成同步的。
ParserDispatch museumDispatch = chhClient.dispatchParser;

/// 馆藏索引读完;启动续传要等它和登录态。
Future<void> museumReady = Future<void>.value();

/// 打开着的藏品页数。头像换了地址不变,只有看藏品时才用存下的那张。
int museumExhibitsOpen = 0;

File? _museumImage(String url) =>
    museumExhibitsOpen == 0 && url.contains('avatar')
    ? null
    : museumStore.imageFile(url);

String? _siteCookies() {
  final direct = chhClient.fetchers.whereType<DirectFetcher>().firstOrNull;
  if (direct == null) return null;
  return (CookieJar()
        ..merge(direct.jar.all)
        ..merge(direct.sessionCookies ?? const {}))
      .header();
}

Future<void> _attachMuseum() async {
  final dir = await AppPaths.instance.subdir('archive');
  if (dir == null) return;
  await museumStore.attach(dir);
  if (!museumStore.available) return;
  storedImageFile = _museumImage;
  museumDownloader.finished.listen(_announceArchived);
  museumDownloader.supplementFailed.listen(_announceSupplementFailed);
}

void _announceSupplementFailed(int tid) {
  final overlay = appNavigatorKey.currentState?.overlay;
  if (overlay == null) return;
  AppToast.show(overlay.context, '没读到这一帖，稍后再试', host: overlay);
}

void _announceArchived(MuseumEntry entry) {
  final overlay = appNavigatorKey.currentState?.overlay;
  if (overlay == null) return;
  AppToast.show(
    overlay.context,
    '已入藏 · 放进「${museumStore.hallName(entry.hallId)}」',
    host: overlay,
  );
}

final AccountStore accountStore = AccountStore(onRemoved: accountLevels.remove);
final ChhSession chhSession = ChhSession(chhClient, accounts: accountStore);

String? currentPostUid() =>
    chhSession.loggedIn &&
        !chhSession.currentExpired &&
        !chhSession.accountOperationInProgress
    ? chhSession.badges.uid
    : null;

final AppearanceController appearance = AppearanceController();
final ReadingPrefsController readingPrefs = ReadingPrefsController();
final MessageNotifications messageNotifications = MessageNotifications(
  chhSession,
);

final ForumRepository forumRepo = ForumRepository(
  chhClient,
  session: chhSession,
  follows: followIndex,
);
final PortalRepository portalRepo = PortalRepository(chhClient);
final MessageRepository messageRepo = MessageRepository(chhClient);
final SpaceRepository spaceRepo = SpaceRepository(
  chhClient,
  follows: followIndex,
  accountLevels: accountLevels,
);
final AccountLevels accountLevels = AccountLevels(
  isActive: (uid) => currentPostUid() == uid,
  fetchProfile: (uid) async {
    final revision = chhSession.identityRevision;
    final profile = await spaceRepo.profile(uid, refresh: true);
    if (revision != chhSession.identityRevision || currentPostUid() != uid) {
      throw StateError('Account changed during profile refresh');
    }
    return profile;
  },
);
final UserGroupLevels userGroupLevels = UserGroupLevels(chhClient);

Future<UserGroupPermissions?> loadUploadGroupPermissions(
  String uid, {
  AccountLevels? accounts,
  UserGroupLevels? groups,
}) async {
  final accountCache = accounts ?? accountLevels;
  final level = accountCache.forUser(uid) ?? await accountCache.load(uid);
  final gid = level?.gid;
  if (gid == null) return null;
  final permissions = await (groups ?? userGroupLevels).lookup(gid);
  return accountCache.forUser(uid)?.gid == gid ? permissions : null;
}

final PollRepository pollRepo = PollRepository(
  chhClient,
  uid: () =>
      chhSession.loggedIn ? int.tryParse(chhSession.badges.uid ?? '') : null,
  sessionRevision: () => chhSession.identityRevision,
);
final PostRepository postRepo = PostRepository(
  chhClient,
  sessionRevision: () => chhSession.identityRevision,
);
final RatingRepository ratingRepo = RatingRepository(
  chhClient,
  sessionRevision: () => chhSession.identityRevision,
);
final PostInteractionRepository postInteractionRepo = PostInteractionRepository(
  chhClient,
  loggedIn: () => chhSession.loggedIn,
  sessionIdentity: () => chhSession.loggedIn ? chhSession.badges.uid : null,
  sessionRevision: () => chhSession.identityRevision,
);
final FavoriteIndex favoriteIndex = FavoriteIndex(null);
final FavoriteRepository favoriteRepo = FavoriteRepository(
  chhClient,
  favoriteIndex,
);

const _voicePlatformChannel = MethodChannel('chh/update');
final _voiceAvailability = loadVoiceService().then((service) {
  if (service == null) return null;
  _voiceTickets = service;
  return VoiceAvailability(service: service);
});
late final VoiceServiceClient _voiceTickets;
final _configuredVoiceSigner = LocalVoiceSigner.tryCreate();

@visibleForTesting
LocalVoiceSigner? localVoiceSignerForTesting;

LocalVoiceSigner? get _localVoiceSigner =>
    localVoiceSignerForTesting ?? _configuredVoiceSigner;

typedef VoiceOverrides = ({
  Future<SpeechAvailability> Function() query,
  SpeechEngine Function(SpeechEngineKind) create,
});
VoiceOverrides? _voiceOverrides;

@visibleForTesting
set voiceOverridesForTesting(VoiceOverrides? overrides) {
  _voiceOverrides = overrides;
}

@visibleForTesting
Future<VoiceServiceClient?> loadVoiceService({
  bool isRelease = kReleaseMode,
}) async {
  Map<String, dynamic>? app;
  try {
    app = await _voicePlatformChannel.invokeMapMethod<String, dynamic>(
      'appInfo',
    );
  } on PlatformException {
    // App identity and storage are unavailable.
  } on MissingPluginException {
    // The update bridge is absent on some platforms.
  }
  final filesDir = app?['filesDir'];
  if (filesDir is! String || filesDir.isEmpty) return null;
  final channel = resolveUpdateChannel(
    packageName: app?['packageName'] as String?,
    isRelease: isRelease,
    injectedEndpoints: injectedUpdateEndpoints,
    storedEndpoints: const [],
  );
  return VoiceServiceClient(
    filesDir: filesDir,
    isOfficial: channel.isOfficial,
    updateEndpoints: channel.endpoints,
    // The updater owns the install-status callback.
    platform: ChannelUpdatePlatform(listenForInstallStatus: false),
  );
}

Future<SpeechAvailability> queryVoiceAvailability() async {
  final overrides = _voiceOverrides;
  if (overrides != null) return overrides.query();
  if (_localVoiceSigner != null) {
    return const SpeechAvailability(SpeechEngineKind.tencent);
  }
  return await (await _voiceAvailability)?.query() ??
      const SpeechAvailability(SpeechEngineKind.none);
}

SpeechEngine createSpeechEngine(
  SpeechEngineKind kind, {
  AudioCapture? audio,
  VoiceSocketConnector? connect,
}) =>
    _voiceOverrides?.create(kind) ??
    switch (kind) {
      SpeechEngineKind.tencent => TencentAsrEngine(
        tickets: _localVoiceSigner ?? _voiceTickets,
        audio: audio ?? RecordAudioCapture(),
        connect: connect,
      ),
      SpeechEngineKind.none => throw StateError('Voice input is unavailable'),
    };

Future<void> openVoiceSettings() async {
  try {
    await _voicePlatformChannel.invokeMethod<bool>('openAppSettings');
  } on PlatformException {
    // Keep the permission error visible if system settings cannot open.
  } on MissingPluginException {
    // No app settings bridge on desktop and other development hosts.
  }
}

/// 正文站内卡片的标题与时间;全局一份,翻页、换楼层都能复用缓存
final LinkPreviewRepository linkPreviewRepo = LinkPreviewRepository.live(
  chhClient,
  portalRepo,
);

/// 启动时接线,必须由 main() 显式调用
///
/// 不要用顶层 final 的惰性初始化来做副作用:Dart 只在变量被读取时才初始化它,
/// 没人读就永远不执行 —— 之前页头观察钩子就是这样从未生效,
/// 表现为个人中心始终显示「已登录」而不是账号名。
Future<void> setupDependencies() {
  // 进后台时进程随时可能被回收,debounce/周期定时器来不及触发,先把数据落盘
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.addObserver(_lifecycleFlusher);
  accountStore.start();
  // 让会话顺带观察每次页面响应,从页头取账号与未读计数,不额外发请求
  chhClient.headerObserver = chhSession.observeHeader;
  messageNotifications.start();
  AppLog.i(
    'BOOT',
    '版本 ${AppInfo.label} · ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
  );
  AppLog.i('BOOT', '页头观察已接线');
  // 日志目录靠平台通道异步解析,不能 await 阻塞冷启动;就绪前的日志留在内存缓冲,接线时补写
  unawaited(_attachLogStore());
  // 图片缓存目录同样异步解析,就绪前图片照常直连下载
  unawaited(_attachImageCache());
  museumReady = _attachMuseum();
  unawaited(museumReady);
  chhSession.addListener(_syncMeCache);
  unawaited(_attachMeCache());
  // 已读账本放在 filesDir(系统不得回收),同样异步解析;就绪前的标记留在内存,接线时补写
  unawaited(_attachReadIndex());
  _followPoller ??= FollowPoller(
    index: followIndex,
    fetchThreads: spaceRepo.followedThreads,
  );
  chhSession.addListener(_localAccountSessionChanged);
  _localAccountSessionChanged();
  unawaited(_attachHistory());
  unawaited(_attachGroupLevels());
  pollStorageReady = _attachPollChoices();
  chhSession.addListener(_favoriteSessionChanged);
  _favoriteStorage = _attachFavoriteIndex();
  _favoriteSessionChanged();
  return accountStore.recover();
}

Future<void> _favoriteStorage = Future<void>.value();
int? _favoriteUid;
bool? _favoriteStartup;

Future<void> _attachFavoriteIndex() async {
  final dir = await AppPaths.instance.subdir('favorites');
  if (dir != null) {
    await favoriteIndex.attach(File('${dir.path}/index-v1.json'));
  }
}

void _favoriteSessionChanged() {
  // uid 常由登录后的首个页头补齐,沿用 Cookie 恢复时的判定。
  if (!chhSession.loggedIn) {
    _favoriteStartup = null;
  } else {
    _favoriteStartup ??= !chhSession.initialRefreshComplete;
  }
  final uid = chhSession.loggedIn
      ? int.tryParse(chhSession.badges.uid ?? '')
      : null;
  if (uid == _favoriteUid) return;
  final startup = _favoriteStartup ?? false;
  _favoriteUid = uid;
  favoriteIndex.setUid(uid);
  if (uid == null) return;
  _favoriteStartup = false;
  unawaited(_syncFavoritesForSession(favoriteIndex.epoch, startup: startup));
}

Future<void> _syncFavoritesForSession(
  int epoch, {
  required bool startup,
}) async {
  await _favoriteStorage;
  await favoriteIndex.load();
  if (epoch != favoriteIndex.epoch || !chhSession.loggedIn) return;
  final last = favoriteIndex.lastSyncedAt;
  if (!startup ||
      last == null ||
      DateTime.now().difference(last) > const Duration(hours: 6)) {
    await favoriteRepo.sync();
  }
}

Future<void> _attachLogStore() async {
  final dir = await AppPaths.instance.subdir('logs');
  if (dir != null) AppLog.attachStore(LogStore(dir));
}

Future<void> _attachImageCache() async {
  final dir = await AppPaths.instance.subdir('imgcache', inCache: true);
  if (dir == null) return;
  final cache = ImageDiskCache(dir);
  imageDiskCache = cache;
  // 目录扫描要逐个 stat,提前在后台预热,避免首批图片的 read 为它买单
  unawaited(cache.totalBytes());
}

Future<void> _attachReadIndex() async {
  final dir = await AppPaths.instance.subdir('read');
  if (dir == null) return;
  await threadReadIndex.attach(File('${dir.path}/threads-v1.json'));
}

bool _meWasLoggedIn = false;
void _syncMeCache() {
  if (chhSession.loggedIn && chhSession.badges.uid != null) {
    spaceRepo.meCache.select(chhSession.badges.uid);
  } else if (_meWasLoggedIn && !chhSession.loggedIn) {
    spaceRepo.meCache.select(null);
  }
  _meWasLoggedIn = chhSession.loggedIn;
  final uid = currentPostUid();
  final group = chhSession.badges.group;
  if (uid != null && group != null) accountLevels.observeHeader(uid, group);
}

Future<void> _attachMeCache() async {
  final dir = await AppPaths.instance.subdir('account');
  if (dir != null) {
    await Future.wait([
      spaceRepo.meCache.attach(File('${dir.path}/me-v1.json')),
      accountLevels.attach(File('${dir.path}/levels-v1.json')),
    ]);
  }
}

void _localAccountSessionChanged() {
  final uid = chhSession.loggedIn ? chhSession.badges.uid : null;
  final revision = chhSession.identityRevision;
  unawaited(followIndex.setUid(uid, identityRevision: revision));
  unawaited(userBlockIndex.setUid(uid, identityRevision: revision));
  _updateFollowPoller();
}

FollowPoller? _followPoller;
FollowPoller? get followPoller => _followPoller;

void _updateFollowPoller([AppLifecycleState? state]) {
  final lifecycle = state ?? WidgetsBinding.instance.lifecycleState;
  _followPoller?.update(
    foreground: lifecycle == null || lifecycle == AppLifecycleState.resumed,
    loggedIn:
        followIndex.uid != null &&
        chhSession.loggedIn &&
        !chhSession.accountOperationInProgress &&
        !chhSession.currentExpired,
    sessionRevision: chhSession.identityRevision,
  );
}

Future<void> _attachHistory() async {
  final dir = await AppPaths.instance.subdir('read');
  if (dir != null) {
    await historyIndex.attach(File('${dir.path}/history-v1.json'));
  }
}

Future<void> pollStorageReady = Future<void>.value();

Future<void> _attachPollChoices() async {
  final dir = await AppPaths.instance.subdir('polls');
  if (dir != null) await pollRepo.attach(File('${dir.path}/choices-v1.json'));
}

Future<void> _attachGroupLevels() async {
  final dir = await AppPaths.instance.subdir('groups');
  if (dir != null) await userGroupLevels.attach(dir);
}

final _lifecycleFlusher = LifecycleFlusher();

/// Flushes pending local writes when the app leaves the foreground.
/// Also snapshots the active account once per trip to the background.
class LifecycleFlusher with WidgetsBindingObserver {
  bool _inBackground = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateFollowPoller(state);
    if (state == AppLifecycleState.resumed) {
      _inBackground = false;
      unawaited(accountStore.reload());
      museumDownloader.resume();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (!_inBackground) {
        _inBackground = true;
        unawaited(chhSession.captureCurrent());
      }
      unawaited(museumDownloader.suspend());
      unawaited(threadReadIndex.flush());
      unawaited(userBlockIndex.flush());
      unawaited(followIndex.flush());
      unawaited(historyIndex.flush());
      unawaited(favoriteIndex.flush());
      unawaited(spaceRepo.meCache.flush());
      unawaited(accountLevels.flush());
      unawaited(pollRepo.flush());
      unawaited(AppLog.flush());
    }
  }
}
