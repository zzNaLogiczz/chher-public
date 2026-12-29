/// 展厅页和特展页:同一个目录,按年份分组。
library;

import 'package:flutter/material.dart';

import '../design/icons.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../ui/chrome_button.dart';
import '../ui/nav_bar.dart';
import '../ui/press.dart';
import '../widgets/museum_hall_sheets.dart';
import '../widgets/museum_rows.dart';
import 'museum_page.dart';
import 'museum_search_page.dart';

enum MuseumSort {
  posted('发帖时间'),
  archived('入藏时间'),
  floors('楼数');

  const MuseumSort(this.label);
  final String label;
}

/// 按所选顺序排好并分组;按楼数排时不分年份。
List<(int?, List<MuseumEntry>)> museumGroups(
  List<MuseumEntry> entries,
  MuseumSort sort,
) {
  if (sort == MuseumSort.floors) {
    return [
      if (entries.isNotEmpty)
        (null, [...entries]..sort((a, b) => b.floors.compareTo(a.floors))),
    ];
  }
  DateTime at(MuseumEntry e) =>
      sort == MuseumSort.posted ? e.postedAt ?? e.archivedAt : e.archivedAt;
  final out = <(int?, List<MuseumEntry>)>[];
  for (final entry in [...entries]..sort((a, b) => at(b).compareTo(at(a)))) {
    if (out.isEmpty || out.last.$1 != at(entry).year) {
      out.add((at(entry).year, []));
    }
    out.last.$2.add(entry);
  }
  return out;
}

class MuseumListPage extends StatefulWidget {
  const MuseumListPage({super.key, required String this.hallId});

  /// 特展:论坛上整帖看不到的。
  const MuseumListPage.lost({super.key}) : hallId = null;

  final String? hallId;

  @override
  State<MuseumListPage> createState() => _MuseumListPageState();
}

class _MuseumListPageState extends State<MuseumListPage> {
  var _sort = MuseumSort.posted;
  final _scroll = ValueNotifier<double>(0);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _pickSort() async {
    final picked = await showMuseumChoices<MuseumSort>(
      context,
      title: '排序',
      choices: [for (final sort in MuseumSort.values) (sort, sort.label)],
      current: _sort,
    );
    if (picked != null && mounted) setState(() => _sort = picked);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: museumStore,
    builder: (context, _) {
      final t = AppTokens.of(context);
      final id = widget.hallId;
      final hall = id == null ? null : museumStore.hall(id);
      final entries = id == null ? museumLost() : museumStore.inHall(id);
      final title = id == null ? '论坛上已经看不到的' : hall?.name ?? '';
      final names = museumStore.forumNames;
      final forums = [
        for (final fid in hall?.forums ?? const <int>[]) ?names[fid],
      ];
      final bytes = entries.fold<int>(0, (sum, e) => sum + e.bytes);
      final rows = <Object>[
        for (final (year, group) in museumGroups(entries, _sort)) ...[
          (year, group.length),
          for (final (index, entry) in group.indexed)
            (entry, index == 0, index == group.length - 1),
        ],
      ];
      final top = MediaQuery.paddingOf(context).top;
      return Scaffold(
        backgroundColor: t.bg,
        body: Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                _scroll.value = notification.metrics.pixels;
                return false;
              },
              child: ListView.builder(
                padding: EdgeInsets.only(
                  top: top + NavOverlay.barHeight,
                  bottom: MediaQuery.paddingOf(context).bottom + 24,
                ),
                itemCount: rows.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _header(t, title, forums, entries.length, bytes);
                  }
                  return switch (rows[index - 1]) {
                    (int? year, int count) => _year(t, year, count),
                    (MuseumEntry entry, bool first, bool last) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: DecoratedBox(
                        decoration: AppFaces.sheetSlice(
                          t,
                          first: first,
                          last: last,
                        ),
                        child: Column(
                          children: [
                            if (!first) museumHairline(t),
                            MuseumCatalogRow(entry: entry),
                          ],
                        ),
                      ),
                    ),
                    _ => const SizedBox.shrink(),
                  };
                },
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: NavOverlay(
                leading: ChromeButton(
                  icon: AppIcons.back,
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                actions: [
                  if (hall != null)
                    ChromeButton(
                      icon: AppIcons.search,
                      tooltip: '搜索',
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => MuseumSearchPage(hallId: hall.id),
                        ),
                      ),
                    ),
                  if (hall != null)
                    ChromeButton(
                      icon: AppIcons.more,
                      tooltip: '更多',
                      onPressed: () =>
                          showMuseumHallMenu(context, hall.id, inHall: true),
                    ),
                ],
                inlineTitle: title,
                scrollOffset: _scroll,
                collapseAt: 48,
                background: t.bg,
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _header(
    AppTokens t,
    String title,
    List<String> forums,
    int count,
    int bytes,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
        child: Text(
          title,
          style: MuseumTokens.listTitle.copyWith(color: t.text),
        ),
      ),
      if (forums.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 4, 28, 0),
          child: Text(
            '收着${forums.join('、')}的帖子',
            style: AppType.footnote.copyWith(color: t.text3),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 6, 20, 0),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$count 件 · ${museumBytes(bytes)}',
                  style: AppType.footnote.copyWith(color: t.text3),
                ),
              ),
              PressScale(
                semanticLabel: '排序',
                onTap: _pickSort,
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      Text(
                        _sort.label,
                        style: AppType.footnote.copyWith(color: t.text2),
                      ),
                      const SizedBox(width: 2),
                      Icon(AppIcons.down, size: 12, color: t.text2),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _year(AppTokens t, int? year, int count) => year == null
      ? const SizedBox(height: 12)
      : Padding(
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 10),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$year',
                  style: AppType.title2.copyWith(
                    color: t.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                TextSpan(
                  text: '  $count 件',
                  style: AppType.footnote.copyWith(color: t.text3),
                ),
              ],
            ),
          ),
        );
}
