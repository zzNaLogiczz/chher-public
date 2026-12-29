/// 馆藏首页:特展、展厅、最近入藏。
library;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/icons.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../ui/chrome_button.dart';
import '../ui/press.dart';
import '../widgets/large_title_scaffold.dart';
import '../widgets/museum_cover.dart';
import '../widgets/museum_hall_sheets.dart';
import '../widgets/museum_rows.dart';
import 'museum_halls_page.dart';
import 'museum_list_page.dart';
import 'museum_search_page.dart';

/// 「最近入藏」里除了下着的,最多列这么多件。
const museumRecentCount = 10;

class MuseumPage extends StatelessWidget {
  const MuseumPage({super.key});

  static void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([museumStore, museumDownloader]),
    builder: (context, _) {
      final t = AppTokens.of(context);
      final recent = museumStore.recent;
      // 下着的、排队的排最前,队里先来的在上。
      final entries = [
        ...recent.reversed.where((e) => e.active),
        ...recent.where((e) => !e.active).take(museumRecentCount),
      ];
      final lost = museumLost();
      final halls = museumStore.halls;
      return LargeTitleScaffold(
        title: '馆藏',
        eyebrow: '${recent.length} 件 · ${museumBytes(museumStore.totalBytes)}',
        actions: [
          ChromeButton(
            icon: AppIcons.more,
            tooltip: '更多',
            onPressed: () => showMuseumHomeMenu(context),
          ),
        ],
        body: recent.isEmpty && halls.isEmpty
            ? Center(
                child: Text(
                  '还没有藏品',
                  style: AppType.subhead.copyWith(color: t.text3),
                ),
              )
            : ListView(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom + 24,
                ),
                children: [
                  if (recent.isNotEmpty) const MuseumSearchEntry(),
                  if (lost.isNotEmpty) _special(context, t, lost),
                  if (halls.isNotEmpty) ...[
                    _heading(
                      t,
                      '展厅',
                      trailing: Semantics(
                        // 单独一个节点,不和「展厅」合在一起。
                        container: true,
                        child: PressScale(
                          semanticLabel: '整理展厅',
                          onTap: () => _push(context, const MuseumHallsPage()),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '整理',
                                  style: AppType.footnote.copyWith(
                                    color: t.text3,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  AppIcons.forward,
                                  size: 12,
                                  color: t.text3,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    _hallGrid(context, t, halls),
                  ],
                  if (entries.isNotEmpty) ...[
                    _heading(t, '最近入藏'),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: DecoratedBox(
                        decoration: AppFaces.sheet(t),
                        child: Column(
                          children: [
                            for (final (index, entry) in entries.indexed) ...[
                              if (index > 0) museumHairline(t),
                              MuseumCompactRow(entry: entry),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        '共 ${recent.length} 件',
                        textAlign: TextAlign.center,
                        style: AppType.footnote.copyWith(color: t.text3),
                      ),
                    ),
                  ],
                ],
              ),
      );
    },
  );

  Widget _heading(AppTokens t, String title, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 20, 28, 10),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            container: true,
            header: true,
            child: Text(title, style: AppType.title2.copyWith(color: t.text)),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _special(BuildContext context, AppTokens t, List<MuseumEntry> lost) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 20, 12, 0),
        child: DecoratedBox(
          decoration: AppFaces.sheet(t),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PressHighlight(
                key: const ValueKey('museum-special'),
                semanticLabel: '特展',
                onTap: () => _push(context, const MuseumListPage.lost()),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            SolarIconsOutline.linkBroken,
                            size: 13,
                            color: MuseumTokens.danger(t),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '特展',
                            style: AppType.footnote.copyWith(
                              fontWeight: FontWeight.w600,
                              color: MuseumTokens.danger(t),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(text: '论坛上已经看不到的'),
                                  TextSpan(
                                    text: '  ${lost.length} 件',
                                    style: AppType.footnote.copyWith(
                                      color: t.text3,
                                    ),
                                  ),
                                ],
                              ),
                              style: AppType.headline.copyWith(color: t.text),
                            ),
                          ),
                          Icon(AppIcons.forward, size: 16, color: t.text3),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              for (final (index, entry) in lost.take(2).indexed) ...[
                if (index > 0) museumHairline(t),
                MuseumCompactRow(
                  entry: entry,
                  faded: true,
                  meta: _lostMeta(t, entry),
                ),
              ],
              const SizedBox(height: 4),
            ],
          ),
        ),
      );

  Widget _lostMeta(AppTokens t, MuseumEntry entry) {
    final found = entry.status.foundAt ?? entry.archivedAt;
    final what = entry.status.state == MuseumStatusState.gone
        ? '发现消失'
        : '发现整帖被屏蔽';
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${museumDay(found)} $what',
            style: TextStyle(color: MuseumTokens.danger(t)),
          ),
          TextSpan(text: ' · ${museumStore.hallName(entry.hallId)}'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppType.caption.copyWith(
        fontWeight: FontWeight.w400,
        color: t.text3,
      ),
    );
  }

  Widget _hallGrid(BuildContext context, AppTokens t, List<MuseumHall> halls) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          children: [
            for (var i = 0; i < halls.length; i += 2)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _HallCard(halls[i])),
                      const SizedBox(width: 10),
                      Expanded(
                        child: i + 1 < halls.length
                            ? _HallCard(halls[i + 1])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
}

/// 论坛上整帖看不到的,发现得晚的在前。
List<MuseumEntry> museumLost() =>
    museumStore.recent.where((e) => e.status.lost).toList()..sort(
      (a, b) => (b.status.foundAt ?? b.archivedAt).compareTo(
        a.status.foundAt ?? a.archivedAt,
      ),
    );

class _HallCard extends StatelessWidget {
  const _HallCard(this.hall);

  final MuseumHall hall;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final entries = museumStore.inHall(hall.id);
    final covers = entries.where((e) => e.cover != null).take(3).toList();
    final line = entries.isEmpty
        ? '0 件'
        : '${entries.length} 件 · 最近 ${museumRecentDay(entries.first.archivedAt)}';
    return PressScale(
      key: ValueKey('museum-hall-${hall.id}'),
      scale: AppPressScale.card,
      semanticLabel: hall.name,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MuseumListPage(hallId: hall.id),
        ),
      ),
      child: DecoratedBox(
        decoration: AppFaces.sheet(t, radius: 22),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 13, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 32,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        hall.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.headline.copyWith(color: t.text),
                      ),
                    ),
                    if (covers.isNotEmpty) _stack(t, covers),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.caption.copyWith(
                  fontWeight: FontWeight.w400,
                  color: t.text3,
                ),
              ),
              if (entries.isNotEmpty) ...[
                const SizedBox(height: 10),
                ColoredBox(
                  color: t.separator,
                  child: const SizedBox(width: double.infinity, height: .5),
                ),
                const SizedBox(height: 8),
                for (final entry in entries.take(2))
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.footnote.copyWith(
                      height: 1.7,
                      color: t.text2,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _stack(AppTokens t, List<MuseumEntry> covers) => SizedBox(
    width: 24 + 11 * (covers.length - 1),
    height: 32,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        for (final (index, entry) in covers.indexed.toList().reversed)
          Positioned(
            right: index * 11,
            top: 2,
            child: Transform.rotate(
              angle: const [7, 1, -6][index] * 3.14159265 / 180,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: MuseumTokens.stackSmallRadius,
                  boxShadow: MuseumTokens.stackShadow(t),
                ),
                child: MuseumCover(
                  entry: entry,
                  width: 24,
                  height: 28,
                  radius: MuseumTokens.stackSmallRadius,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
