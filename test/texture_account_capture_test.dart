/// flutter test --no-pub --dart-define=app_version=1.0.24 --dart-define=CHH_TEXTURE_CAPTURE=true test/texture_account_capture_test.dart
library;

import 'dart:io';

import 'package:chh_app/core/appearance.dart';
import 'package:chh_app/data/image_disk_cache.dart';
import 'package:chh_app/data/space_repository.dart';
import 'package:chh_app/data/user_group_levels.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/pages/me_page.dart';
import 'package:chh_app/pages/search_page.dart';
import 'package:chh_app/pages/settings_page.dart';
import 'package:chh_app/pages/user_page.dart';
import 'package:chh_app/parser/header_parser.dart';
import 'package:chh_app/widgets/app_shell.dart';
import 'package:chh_app/widgets/cached_net_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/texture_capture.dart';

const _boundary = ValueKey('texture-account');
const _base = 'design-prototypes/texture-2026-12-16/img';
const _uid = '10086';

class _Images extends ImageDiskCache {
  _Images(this.me, this.other) : super(null);
  final Uint8List me, other;
  @override
  Future<Uint8List> read(String url) async =>
      url.contains('fixture.invalid') ? other : me;
  @override
  Future<int> totalBytes() async => 128 * 1024 * 1024;
}

class _Profiles extends SpaceRepository {
  _Profiles() : super(ChhClient(fetchers: []));
  @override
  Future<UserProfile> profile(String uid, {bool refresh = false}) async =>
      uid == _uid
      ? const UserProfile(
          uid: _uid,
          name: '北窗',
          group: '能天使',
          groupId: 41,
          credits: 3425,
          threads: 43,
          replies: 583,
        )
      : const UserProfile(
          uid: '42',
          name: '老周',
          avatarUrl: 'https://fixture.invalid/av-laozhou.jpg',
          group: '权天使',
          groupId: 40,
          nextLevelCredits: 600,
          onlineHours: 1200,
          credits: 2400,
          evil: 3600,
          threads: 120,
          replies: 4800,
          friends: 24,
          registeredAt: '2001-01-01',
          lastVisitAt: '2001-02-03',
          lastPostAt: '2001-02-03',
        );
}

class _Levels extends UserGroupLevels {
  _Levels() : super(ChhClient(fetchers: []));
  @override
  Future<int?> lowerCredits(int gid) async => 1500;
}

Future<SearchResultPage> _search(String query) async {
  const data = [
    (
      '4090 48G 改装卡值不值得买？',
      '最近看到不少 48G 显存的改装卡，价格比原版低一截，想问问实际稳定性怎么样。',
      '电脑讨论',
      '小林',
      '01-02',
      23,
    ),
    (
      '从 3080 升级到 4090，电源要换吗',
      '现在用的是 850W 金牌，看了几篇评测，峰值功耗有点吓人，想听听大家的经验。',
      '电脑讨论',
      '老周',
      '12-28',
      41,
    ),
    (
      '4090 公版和非公版的噪音对比',
      '把两张卡放在同一个机箱里跑了一晚上，记录了满载时的噪音和温度。',
      '桌面与外设',
      '阿岚',
      '12-20',
      17,
    ),
    (
      'ITX 机箱塞 4090，散热踩过的坑',
      '第一次装 ITX，选件时只看了长度，没注意厚度，结果侧板关不上。',
      '电脑讨论',
      '青柠',
      '12-11',
      56,
    ),
  ];
  return SearchResultPage(
    rows: [
      for (final (i, r) in data.indexed)
        ThreadSummary(
          tid: 900100 + i,
          title: r.$1,
          snippet: r.$2,
          forumName: r.$3,
          author: r.$4,
          createdAtRaw: '2026-${r.$5}',
          replies: r.$6,
          views: 0,
        ),
    ],
    page: const PageInfo(current: 1, hasNext: false),
  );
}

void main() {
  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      final prefix = '${style.name}-${brightness.name}';
      testWidgets(
        'texture account $prefix',
        (tester) async {
          tester.view.devicePixelRatio = 1.5;
          tester.view.physicalSize = const Size(540, 1188);
          const padding = FakeViewPadding(top: 60, bottom: 33);
          tester.view.padding = padding;
          tester.view.viewPadding = padding;
          tester.platformDispatcher.textScaleFactorTestValue = .9;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await loadTextureFonts(tester);
          final oldCache = imageDiskCache,
              oldShadows = debugDisableShadows,
              oldBadges = chhSession.badges,
              oldLogged = chhSession.loggedIn;
          debugDisableShadows = false;
          final ctrl = AppearanceController(directory: () async => null);
          await ctrl.setStyle(style);
          await ctrl.markStyleDotSeen();
          const channel = MethodChannel('chh/accounts');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            channel,
            (call) async => {
              'currentUid': _uid,
              'max': 5,
              'accounts': [
                {
                  'uid': _uid,
                  'name': '北窗',
                  'state': 'ok',
                  'checkedAt': 0,
                  'lastUsedAt': 0,
                  'notices': 0,
                  'messages': 0,
                  'failures': 0,
                },
              ],
            },
          );
          addTearDown(() async {
            imageDiskCache = oldCache;
            debugDisableShadows = oldShadows;
            chhSession.badges = oldBadges;
            chhSession.loggedIn = oldLogged;
            messenger.setMockMethodCallHandler(
              channel,
              (call) async => {'max': 5, 'accounts': []},
            );
            await accountStore.reload();
            messenger.setMockMethodCallHandler(channel, null);
            ctrl.dispose();
          });
          chhSession.loggedIn = true;
          chhSession.badges = const HeaderBadges(
            uid: _uid,
            userName: '北窗',
            notices: 0,
            messages: 0,
          );
          await accountStore.reload();
          await tester.runAsync(() async {
            imageDiskCache = _Images(
              await File('$_base/av-beichuang.jpg').readAsBytes(),
              await File('$_base/av-laozhou.jpg').readAsBytes(),
            );
          });
          final base = buildAppTheme(brightness, style);
          final theme = base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'TextureOPPO'),
          );
          Future<void> shoot(String name) async {
            for (var i = 0; i < 4; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)),
              );
              await tester.pump(const Duration(milliseconds: 120));
            }
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(downloadCount, 0);
            await saveTexture(tester, _boundary, '$prefix-$name');
          }

          Future<void> mount(Widget page, String name) async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: _boundary,
                child: MaterialApp(
                  key: ValueKey(name),
                  theme: theme,
                  debugShowCheckedModeBanner: false,
                  home: page,
                ),
              ),
            );
            await shoot(name);
          }

          final profiles = _Profiles();
          await mount(
            Scaffold(
              body: MePage(repository: profiles),
              bottomNavigationBar: AppBottomNavigation(
                current: AppDestination.me,
                onNavigate: (_) {},
              ),
            ),
            'me',
          );

          await mount(
            UserPage(uid: '42', repository: profiles, groupLevels: _Levels()),
            'user',
          );
          await mount(
            const SearchPage(initialQuery: '4090', search: _search),
            'search',
          );
          await mount(SettingsPage(appearanceController: ctrl), 'settings-1');
          await tester.timedDrag(
            find.byType(ListView),
            const Offset(0, -96),
            const Duration(seconds: 3),
          );
          await tester.pumpAndSettle();
          expect(find.text('退出当前账号').hitTestable(), findsOneWidget);
          await shoot('settings-2');
          await tester.pumpWidget(const SizedBox.shrink());
          debugDisableShadows = oldShadows;
        },
        skip: !const bool.fromEnvironment('CHH_TEXTURE_CAPTURE'),
      );
    }
  }
}
