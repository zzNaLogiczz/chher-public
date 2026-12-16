/// flutter test --no-pub --dart-define=CHH_TEXTURE_CAPTURE=true test/texture_messages_capture_test.dart
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:chh_app/data/image_disk_cache.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/pages/messages_page.dart';
import 'package:chh_app/pages/pm_thread_page.dart';
import 'package:chh_app/widgets/app_shell.dart';
import 'package:chh_app/widgets/cached_net_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'messages_ui_test.dart' show FakeMessages;
import 'support/texture_capture.dart';

const _enabled = bool.fromEnvironment('CHH_TEXTURE_CAPTURE');
const _img = 'design-prototypes/texture-2026-12-16/img';
const _base = 'https://fixture.invalid/';
const _key = ValueKey('message-capture');

class _Images extends ImageDiskCache {
  _Images() : super(null);
  final bytes = <String, Uint8List>{};

  @override
  Future<Uint8List> read(String url) async =>
      bytes[url] ?? (throw StateError('无本地图片 $url'));
}

class _Repository extends FakeMessages {
  @override
  Future<Paged<Notice>> notices({
    NoticeView view = NoticeView.all,
    String? type,
    int page = 1,
    bool refresh = false,
  }) async => const Paged(
    items: [
      Notice(
        id: 'm1',
        actor: '阿岚',
        actorUid: '901002',
        avatarUrl: '${_base}av-alan.jpg',
        category: 'post',
        occurredAtText: '2026-10-26 10:30',
        summary: '阿岚回复了你的帖子',
        action: '回复了你的帖子',
        replyText: '想了解机箱的风道是怎么规划的？前面板进风够不够',
        title: '装机记录：mini 海景房',
      ),
      Notice(
        id: 'm2',
        actor: '木木',
        actorUid: '901003',
        avatarUrl: '${_base}av-mumu.jpg',
        category: 'rate',
        occurredAtText: '2026-10-26 09:12',
        summary: '木木评分了你的帖子',
        action: '评分了你的帖子　+8 邪恶指数　学到了',
        score: '+8 邪恶指数',
        title: '周末把书房的工作台重新理了一遍',
      ),
      Notice(
        id: 'm3',
        category: 'system',
        occurredAtText: '2026-10-25 18:20',
        summary: '欢迎参与社区讨论，分享与交流用户体验',
      ),
    ],
    page: PageInfo(current: 1, hasNext: false),
  );

  @override
  Future<PmHistoryPage> conversation(
    String viewUrl, {
    bool refresh = true,
  }) async => const PmHistoryPage([
    PmMessage(author: '北窗', timeRaw: '2026-10-26 10:30', text: '你好，这个配置看起来不错。'),
    PmMessage(
      author: '北窗',
      timeRaw: '2026-10-26 10:30',
      text: '机箱是哪一款？想照着装一台。',
    ),
    PmMessage(
      author: '您',
      fromSelf: true,
      timeRaw: '2026-10-26 10:30',
      text: '一个小众牌子的 ITX 机箱，型号我晚点发你',
    ),
    PmMessage(
      author: '您',
      fromSelf: true,
      timeRaw: '2026-10-26 10:30',
      text: '风扇都换成了静音款，晚上基本听不到',
    ),
    PmMessage(author: '北窗', timeRaw: '2026-10-26 10:41', text: '好的，谢谢！'),
  ]);
}

void main() {
  final images = _Images();
  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      final prefix = '${style.name}-${brightness.name}';
      testWidgets('message textures $prefix', (tester) async {
        tester.view.devicePixelRatio = 1.5;
        tester.view.physicalSize = const Size(540, 1188);
        tester.view.padding = const FakeViewPadding(top: 60, bottom: 33);
        tester.view.viewPadding = tester.view.padding;
        tester.platformDispatcher.textScaleFactorTestValue = .9;
        final previous = imageDiskCache;
        final shadows = debugDisableShadows;
        imageDiskCache = images;
        debugDisableShadows = false;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          imageDiskCache = previous;
        });
        try {
          if (images.bytes.isEmpty) {
            await loadTextureFonts(tester);
            await tester.runAsync(() async {
              for (final name in ['alan', 'mumu', 'beichuang']) {
                final file = 'av-$name.jpg';
                images.bytes['$_base$file'] = await File(
                  '$_img/$file',
                ).readAsBytes();
              }
            });
          }
          final base = buildAppTheme(brightness, style);
          final theme = base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'TextureOPPO'),
            primaryTextTheme: base.primaryTextTheme.apply(
              fontFamily: 'TextureOPPO',
            ),
          );
          final repo = _Repository();
          await tester.pumpWidget(
            RepaintBoundary(
              key: _key,
              child: MaterialApp(
                theme: theme,
                debugShowCheckedModeBanner: false,
                home: Scaffold(
                  body: MessagesTabPage(repository: repo),
                  bottomNavigationBar: AppBottomNavigation(
                    current: AppDestination.messages,
                    onNavigate: (_) {},
                  ),
                ),
              ),
            ),
          );
          Future<void> capture(String screen) async {
            for (var i = 0; i < 8; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 12)),
              );
              await tester.pump(const Duration(milliseconds: 80));
            }
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(repo.sends, 0);
            expect(downloadCount, 0);
            await saveTexture(tester, _key, '$prefix-$screen');
          }

          await capture('messages');
          Navigator.of(tester.element(find.byType(MessagesTabPage))).push(
            MaterialPageRoute<void>(
              builder: (_) => PmThreadPage(
                repository: repo,
                conversation: const PmConversation(
                  id: 'offline',
                  peer: '北窗',
                  peerUid: '901001',
                  avatarUrl: '${_base}av-beichuang.jpg',
                  preview: '好的，谢谢！',
                  timeRaw: '2026-10-26 10:41',
                  viewUrl: '${_base}pm/offline',
                ),
              ),
            ),
          );
          await capture('pm');
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          debugDisableShadows = shadows;
        }
      }, skip: !_enabled);
    }
  }
}
