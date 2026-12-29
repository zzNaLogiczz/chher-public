/// 整理展厅:拖动排序,••• 改名、合并、删空展厅。
library;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/icons.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../museum/museum_models.dart';
import '../ui/chrome_button.dart';
import '../ui/press.dart';
import '../widgets/large_title_scaffold.dart';
import '../widgets/museum_hall_sheets.dart';
import '../widgets/museum_rows.dart';

class MuseumHallsPage extends StatelessWidget {
  const MuseumHallsPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: museumStore,
    builder: (context, _) {
      final t = AppTokens.of(context);
      final halls = museumStore.halls;
      return LargeTitleScaffold(
        title: '整理展厅',
        actions: [
          ChromeButton(
            icon: SolarIconsOutline.addFolder,
            tooltip: '新建展厅',
            onPressed: () => createMuseumHall(context),
          ),
        ],
        // 和设置页一样:一张卡,发丝线分行。
        body: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              20,
              12,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            child: DecoratedBox(
              decoration: halls.isEmpty
                  ? const BoxDecoration()
                  : AppFaces.sheet(t),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                buildDefaultDragHandles: false,
                // 拖起来的那一行自己成一张卡。
                proxyDecorator: (child, index, _) => Material(
                  type: MaterialType.transparency,
                  child: DecoratedBox(
                    decoration: AppFaces.sheet(t),
                    child: child,
                  ),
                ),
                itemCount: halls.length,
                onReorderItem: (from, to) {
                  final ids = [for (final hall in halls) hall.id];
                  ids.insert(to, ids.removeAt(from));
                  museumStore.reorderHalls(ids);
                },
                itemBuilder: (context, index) =>
                    _row(context, t, halls[index], index),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _row(BuildContext context, AppTokens t, MuseumHall hall, int index) =>
      Column(
        key: ValueKey(hall.id),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (index > 0) museumHairline(t),
          Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Semantics(
                  label: '拖动排序',
                  child: SizedBox(
                    width: 48,
                    height: 56,
                    child: Icon(
                      SolarIconsOutline.hamburgerMenu,
                      size: 20,
                      color: t.text3,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  hall.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.body.copyWith(color: t.text),
                ),
              ),
              Text(
                '${museumStore.inHall(hall.id).length} 件',
                style: AppType.footnote.copyWith(color: t.text3),
              ),
              PressScale(
                key: ValueKey('museum-hall-more-${hall.id}'),
                semanticLabel: '${hall.name}的更多操作',
                onTap: () => showMuseumHallMenu(context, hall.id),
                child: SizedBox(
                  width: 48,
                  height: 56,
                  child: Icon(AppIcons.more, size: 20, color: t.text2),
                ),
              ),
            ],
          ),
        ],
      );
}
