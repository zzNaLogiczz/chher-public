import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/di.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/pages/forum_index_view.dart';
import 'package:chh_app/pages/me_page.dart';
import 'package:chh_app/pages/messages_page.dart';
import 'package:chh_app/parser/header_parser.dart';
import 'package:chh_app/ui/message_filters.dart';
import 'package:chh_app/ui/chrome_button.dart';
import 'package:chh_app/ui/nav_bar.dart';
import 'package:chh_app/ui/segmented.dart';
import 'package:chh_app/widgets/account_widgets.dart';
import 'package:chh_app/widgets/lacquer_tab_scaffold.dart';
import 'package:chh_app/widgets/state_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'messages_ui_test.dart' show FakeMessages;
import 'support/space_fixtures.dart';

const _statusHeight = 24.0;
final _large = find.byKey(const ValueKey('tab-large-title'));
final _tabHeader = find.byType(TabHeader);
final _identity = find.byKey(const ValueKey('me-identity-row'));
final _tools = find.byKey(const ValueKey('me-tools'));
final _largeSegment = find.byWidgetPredicate(
  (widget) => widget is AppSegmented<int> && !widget.compact,
);
final _smallSegment = find.byWidgetPredicate(
  (widget) => widget is AppSegmented<int> && widget.compact,
);

class _NoNetwork extends ChhFetcher {
  final requests = <Uri>[];
  @override
  String get name => 'misty-geometry-offline';
  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    requests.add(url);
    throw StateError('Unexpected request in geometry test: $url');
  }
}

class _GuestMessages extends FakeMessages {
  @override
  Future<Paged<Notice>> notices({
    NoticeView view = NoticeView.all,
    String? type,
    int page = 1,
    bool refresh = false,
  }) async => throw const PageMessage(PageMessageKind.loginRequired, '请登录');
}

Widget _app(
  Widget child, {
  required Brightness brightness,
  required double scale,
  AppearanceStyle style = AppearanceStyle.misty,
}) => MaterialApp(
  theme: buildAppTheme(brightness, style),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      padding: const EdgeInsets.only(top: _statusHeight),
      textScaler: TextScaler.linear(scale),
    ),
    child: child!,
  ),
  home: Scaffold(body: child, bottomNavigationBar: const SizedBox(height: 84)),
);

Widget _forums() => ForumIndexView(
  loadForums: (_) async => const [
    ForumCategory(
      name: '硬件',
      forums: [
        Forum(fid: 1, name: '电脑讨论', threadCount: 12),
        Forum(fid: 2, name: '摄影讨论', threadCount: 34),
      ],
    ),
  ],
);

Finder _headerText(String text) =>
    find.descendant(of: _large, matching: find.text(text));

Finder _firstDate() => find
    .descendant(
      of: find.byKey(const ValueKey('message-filter-row')),
      matching: find.byType(Text),
    )
    .first;

Future<void> _surface(WidgetTester tester, double scale) async {
  await tester.binding.setSurfaceSize(Size(scale == 1 ? 390 : 320, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _expectCollapse(
  WidgetTester tester, {
  required Finder regionEnd,
  required Finder compact,
}) async {
  final scroll = tester
      .widget<CustomScrollView>(find.byType(CustomScrollView))
      .controller!;
  expect(scroll.offset, 0, reason: 'First entry must start at the top');
  final collapse =
      tester.getBottomLeft(regionEnd).dy -
      (_statusHeight + NavOverlay.barHeight);
  expect(collapse, greaterThan(0));
  final smallOpacity = find
      .ancestor(of: compact, matching: find.byType(Opacity))
      .first;
  expect(tester.widget<Opacity>(smallOpacity).opacity, 0);
  scroll.jumpTo(collapse * .9);
  await tester.pumpAndSettle();
  expect(tester.widget<Opacity>(smallOpacity).opacity, closeTo(.75, .01));
  expect(tester.widget<Opacity>(_large).opacity, 0);
  scroll.jumpTo(collapse);
  await tester.pumpAndSettle();
  expect(
    tester.getBottomLeft(regionEnd).dy,
    closeTo(_statusHeight + NavOverlay.barHeight, .01),
  );
  expect(tester.widget<Opacity>(smallOpacity).opacity, 1);
  scroll.jumpTo(0);
  await tester.pumpAndSettle();
  expect(tester.widget<Opacity>(_large).opacity, 1);
  expect(tester.widget<Opacity>(smallOpacity).opacity, 0);
  expect(tester.binding.transientCallbackCount, 0);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('lacquer watermark stops at the paper seam and action column', (
    tester,
  ) async {
    await _surface(tester, 1);
    await tester.pumpWidget(
      _app(
        LacquerTabScaffold(
          title: '精选',
          actions: [
            ChromeButton(tooltip: '搜索', icon: Icons.search, onPressed: () {}),
          ],
          slivers: const [SliverToBoxAdapter(child: SizedBox(height: 500))],
        ),
        brightness: Brightness.light,
        style: AppearanceStyle.cinnabar,
        scale: 1,
      ),
    );
    await tester.pumpAndSettle();
    final mark = find.text('chh');
    final clip = find.ancestor(of: mark, matching: find.byType(ClipRect)).first;
    final visible = tester.getRect(clip);
    expect(visible.right, tester.getTopLeft(find.byTooltip('搜索')).dx);
    expect(
      visible.bottom,
      closeTo(
        tester.getBottomLeft(_large).dy +
            TabChromeTokens.editorialBottom +
            TabChromeTokens.seamOverlap,
        .1,
      ),
    );
    expect(tester.getBottomLeft(mark).dy, greaterThan(visible.bottom));
    expect(visible.height, closeTo(TabChromeTokens.watermarkVisibleHeight, 1));
  });

  late _NoNetwork network;
  setUp(() {
    final loggedIn = chhSession.loggedIn;
    final badges = chhSession.badges;
    final fetchers = List<ChhFetcher>.of(chhClient.fetchers);
    final uid = favoriteIndex.uid;
    final favorites = favoriteIndex.items;
    network = _NoNetwork();
    chhClient.fetchers
      ..clear()
      ..add(network);
    chhClient.clearCache();
    chhSession.loggedIn = true;
    chhSession.badges = const HeaderBadges(
      notices: 0,
      messages: 0,
      userName: '测试账号',
      uid: '100001',
    );
    favoriteIndex.setUid(100001);
    favoriteIndex.replace(const [
      FavoriteItem(
        type: FavoriteType.forum,
        targetId: 1,
        favid: '1',
        title: '电脑讨论',
        url: '',
      ),
    ]);
    addTearDown(() {
      expect(network.requests, isEmpty);
      chhSession.loggedIn = loggedIn;
      chhSession.badges = badges;
      chhClient.fetchers
        ..clear()
        ..addAll(fetchers);
      chhClient.clearCache();
      favoriteIndex.setUid(uid);
      favoriteIndex.replace(favorites);
    });
  });

  for (final style in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          '$style guest messages keeps card gap $brightness ${scale}x',
          (tester) async {
            chhSession.loggedIn = false;
            chhSession.badges = const HeaderBadges(notices: 0, messages: 0);
            await _surface(tester, scale);
            final repo = _GuestMessages();
            await tester.pumpWidget(
              _app(
                MessagesTabPage(repository: repo),
                brightness: brightness,
                style: style,
                scale: scale,
              ),
            );
            await tester.pumpAndSettle();
            final cardTop =
                tester.getTopLeft(find.byType(StateView)).dy -
                MessageListTokens.cardPadding;
            expect(
              cardTop - tester.getBottomLeft(_largeSegment).dy,
              closeTo(20, .01),
            );
            expect(find.byType(NoticeFilter), findsNothing);
            expect(
              find.byKey(const ValueKey('message-filter-row')),
              findsNothing,
            );
            expect(find.text('登录后查看消息'), findsOneWidget);
            expect(find.text('登录').hitTestable(), findsOneWidget);
            expect(repo.sends, 0);
            expect(tester.takeException(), isNull);
          },
        );
        testWidgets(
          '$style messages geometry and collapse $brightness ${scale}x',
          (tester) async {
            await _surface(tester, scale);
            final repo = FakeMessages();
            await tester.pumpWidget(
              _app(
                MessagesTabPage(repository: repo),
                brightness: brightness,
                style: style,
                scale: scale,
              ),
            );
            await tester.pumpAndSettle();
            final header = tester.getRect(_tabHeader);
            final segment = tester.getRect(_largeSegment);
            expect(header.top, _statusHeight);
            expect(tester.widget<Text>(_headerText('消息')).style!.fontSize, 32);
            expect(
              segment.top - header.bottom,
              closeTo(TabChromeTokens.mistySegmentGap, .01),
            );
            expect(segment.height, scale == 1 ? 44 : greaterThanOrEqualTo(44));
            final date = tester.getRect(_firstDate());
            expect(date.left, 28);
            expect(
              date.top - segment.bottom,
              closeTo(4 + (44 - date.height) / 2, .01),
            );
            expect(find.text('chh'), findsNothing);
            await _expectCollapse(
              tester,
              regionEnd: _largeSegment,
              compact: _smallSegment,
            );
            expect(repo.sends, 0);
          },
        );

        testWidgets(
          '$style forums geometry and collapse $brightness ${scale}x',
          (tester) async {
            await _surface(tester, scale);
            await tester.pumpWidget(
              _app(
                _forums(),
                brightness: brightness,
                style: style,
                scale: scale,
              ),
            );
            await tester.pumpAndSettle();
            final header = tester.getRect(_tabHeader);
            final section = find.byKey(const ValueKey('forum-section-0'));
            expect(_headerText('2 个版块'), findsOneWidget);
            expect(header.top, _statusHeight);
            expect(tester.widget<Text>(_headerText('版块')).style!.fontSize, 32);
            expect(tester.widget<Text>(section).data, '收藏');
            expect(
              tester.getTopLeft(section).dy - header.bottom,
              closeTo(20, .01),
            );
            expect(find.text('chh'), findsNothing);
            await _expectCollapse(
              tester,
              regionEnd: _tabHeader,
              compact: find.byKey(const ValueKey('forum-directory-jump')),
            );
          },
        );

        for (final logged in [true, false]) {
          testWidgets(
            '$style me logged=$logged geometry and collapse $brightness ${scale}x',
            (tester) async {
              chhSession.loggedIn = logged;
              if (!logged) {
                chhSession.badges = const HeaderBadges(notices: 0, messages: 0);
              }
              await _surface(tester, scale);
              await tester.pumpWidget(
                _app(
                  MePage(repository: FixtureSpace()),
                  brightness: brightness,
                  style: style,
                  scale: scale,
                ),
              );
              await tester.pumpAndSettle();
              final header = tester.getRect(_tabHeader);
              final identity = tester.getRect(_identity);
              final card = find.byKey(const ValueKey('me-identity-card'));
              final cardRect = tester.getRect(card);
              final avatar = find.byKey(const ValueKey('me-identity-avatar'));
              expect(header.top, _statusHeight);
              expect(
                tester.widget<Text>(_headerText('我的')).style!.fontSize,
                32,
              );
              expect(cardRect.top - header.bottom, closeTo(20, .01));
              // The account switcher reserves its full 44 dp touch target.
              if (logged && scale == 1) {
                final switcher = find.byKey(const ValueKey('me-account-name'));
                expect(
                  tester.getSize(switcher).height,
                  greaterThanOrEqualTo(44),
                );
                expect(identity.top - cardRect.top, closeTo(12, .01));
                expect(
                  tester.getTopLeft(avatar).dy - cardRect.top,
                  closeTo(17, .01),
                );
              } else {
                expect(identity.top - cardRect.top, closeTo(18, .01));
              }
              expect(tester.getSize(avatar), const Size(56, 56));
              if (!logged) {
                final logo = find.descendant(
                  of: avatar,
                  matching: find.byKey(const ValueKey('avatar-logo')),
                );
                expect(
                  (tester.widget<Image>(logo).image as ResizeImage)
                      .imageProvider,
                  const AssetImage('assets/brand/chhers-logo.png'),
                );
              }
              expect(
                tester
                    .widget<Text>(
                      find.descendant(
                        of: card,
                        matching: find.text(logged ? '测试账号' : '未登录'),
                      ),
                    )
                    .style!
                    .fontSize,
                20,
              );
              if (logged) {
                final entries = tester.getRect(find.byType(LacEntryStrip));
                expect(entries.top - cardRect.bottom, closeTo(12, .01));
                await tester.scrollUntilVisible(_tools, 32);
                await tester.pumpAndSettle();
                expect(
                  tester.getTopLeft(_tools).dy -
                      tester.getBottomLeft(find.byType(LacEntryStrip)).dy,
                  closeTo(12, .01),
                );
                tester
                    .state<ScrollableState>(find.byType(Scrollable))
                    .position
                    .jumpTo(0);
                await tester.pumpAndSettle();
                expect(find.text('UID 100001'), findsOneWidget);
                expect(find.text('主页'), findsOneWidget);
              } else {
                expect(
                  tester.getTopLeft(_tools).dy - cardRect.bottom,
                  closeTo(12, .01),
                );
                expect(find.byType(LacEntryStrip), findsNothing);
                expect(find.text('登录'), findsOneWidget);
                expect(find.textContaining('UID '), findsNothing);
              }
              expect(find.text('chh'), findsNothing);
              await _expectCollapse(
                tester,
                regionEnd: card,
                compact: find.byType(SlidingCompactTitle),
              );
            },
          );
        }
      }
    }
  }
}
