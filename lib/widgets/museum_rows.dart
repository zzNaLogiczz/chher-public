/// 藏品的两种行:目录行(展厅页、特展页)和紧凑行(首页、打不开时递上的那件)。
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
import '../ui/press.dart';
import 'museum_cover.dart';
import 'museum_entry.dart';
import 'museum_exhibit.dart';
import 'museum_sheets.dart';
import 'museum_status.dart';

const _tabular = [FontFeature.tabularFigures()];

/// 能打开就进藏品页,下着的打开弹层。
void openMuseumEntry(BuildContext context, MuseumEntry entry) {
  if (!entry.active && entry.pages > 0) {
    openMuseumExhibit(context, entry.tid);
  } else {
    showMuseumSheet(context, entry.tid);
  }
}

Widget museumHairline(AppTokens t) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 16),
  child: ColoredBox(
    color: t.separator,
    child: const SizedBox(width: double.infinity, height: .5),
  ),
);

TextStyle _meta(AppTokens t, double size) => TextStyle(
  fontSize: size,
  height: 1.5,
  color: t.text3,
  fontFeatures: _tabular,
);

/// 编号和 [tail](日期、楼数)完整显示,挤不下只截中间的名字。
Widget _numbered(
  AppTokens t,
  MuseumEntry entry,
  String name,
  String tail,
  double size,
) => LayoutBuilder(
  builder: (context, constraints) {
    final style = _meta(t, size);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '${museumNo(entry.no)} ',
          maxLines: 1,
          style: style.copyWith(
            fontSize: AppType.sizeCaption,
            fontWeight: FontWeight.w600,
            letterSpacing: AppType.sizeCaption * .06,
          ),
        ),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        // 大字号下也不许撑破这一行。
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth * .7),
          child: Text(
            tail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  },
);

Widget _state(AppTokens t, ({String text, Color color, bool gone}) state) =>
    Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        children: [
          Icon(
            state.gone ? SolarIconsOutline.linkBroken : AppIcons.forbidden,
            size: AppType.sizeFootnote,
            color: state.color,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              state.text,
              style: AppType.footnote.copyWith(color: state.color),
            ),
          ),
        ],
      ),
    );

/// 内边距 12/16:标题两行、一行说明、右边 52 小图。
class MuseumCompactRow extends StatelessWidget {
  const MuseumCompactRow({
    super.key,
    required this.entry,
    this.meta,
    this.faded = false,
    this.onTap,
  });

  final MuseumEntry entry;

  /// 不给就是「No.0129 桌搭 · 今天入藏」或现状。
  final Widget? meta;

  /// 特展里的小图压低饱和度。
  final bool faded;
  final VoidCallback? onTap;

  String get _running {
    if (museumDownloader.isWaiting(entry.tid)) {
      return '正在入藏 · $museumBlockedText';
    }
    final job = museumStore.jobInMemory(entry.tid);
    return '正在入藏 · 第 ${entry.pages} / ${job?.totalPages ?? entry.pages} 页'
        ' · 图 ${entry.images} / ${job?.contentImages ?? entry.images}';
  }

  Widget _defaultMeta(AppTokens t) {
    if (entry.active) {
      return Text(
        _running,
        maxLines: museumDownloader.isWaiting(entry.tid) ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: _meta(t, AppType.sizeCaption),
      );
    }
    final failed = entry.job == MuseumJobState.failed;
    final state = museumListState(t, entry);
    final hall = museumStore.hallName(entry.hallId);
    final line = _numbered(
      t,
      entry,
      hall,
      failed ? ' · 没存完' : ' · ${museumArchivedOn(entry.archivedAt)}',
      AppType.sizeCaption,
    );
    return state == null
        ? line
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [line, _state(t, state)],
          );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    Widget? cover = entry.cover == null
        ? null
        : MuseumCover(entry: entry, width: 52, height: 52);
    if (cover != null && faded) {
      cover = ColorFiltered(colorFilter: MuseumTokens.faded(t), child: cover);
    }
    return PressHighlight(
      key: ValueKey('museum-row-${entry.tid}'),
      semanticLabel: entry.title,
      onTap: onTap ?? () => openMuseumEntry(context, entry),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.subhead.copyWith(
                      fontWeight: FontWeight.w600,
                      color: t.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  meta ?? _defaultMeta(t),
                  if (entry.active) ...[
                    const SizedBox(height: 8),
                    MuseumBar(value: museumProgress(entry), height: 4),
                  ],
                ],
              ),
            ),
            if (cover != null) ...[const SizedBox(width: 14), cover],
          ],
        ),
      ),
    );
  }
}

/// 目录行:标题、开头一句、编号一行、现状;有封面才有右边的图。
class MuseumCatalogRow extends StatelessWidget {
  const MuseumCatalogRow({super.key, required this.entry});

  final MuseumEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final state = museumListState(t, entry);
    final posted = entry.postedAt;
    final tail = [
      if (posted != null) '${posted.month}月${posted.day}日',
      '${entry.floors} 楼',
    ].join(' · ');
    return PressHighlight(
      key: ValueKey('museum-row-${entry.tid}'),
      semanticLabel: entry.title,
      onTap: () => openMuseumEntry(context, entry),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.headline.copyWith(
                      height: 1.5,
                      color: t.text,
                    ),
                  ),
                  if (entry.excerpt case final excerpt?)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        excerpt,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.subhead.copyWith(
                          height: 1.6,
                          color: t.text2,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  _numbered(
                    t,
                    entry,
                    entry.author,
                    entry.author.isEmpty ? tail : ' · $tail',
                    AppType.sizeFootnote,
                  ),
                  if (state != null) _state(t, state),
                ],
              ),
            ),
            if (entry.cover != null) ...[
              const SizedBox(width: 14),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: _Thumb(entry: entry),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.entry});

  final MuseumEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return SizedBox.square(
      dimension: 76,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: AppFaces.ring(t, radius: 12),
            child: MuseumCover(
              entry: entry,
              width: 76,
              height: 76,
              radius: MuseumTokens.rowCoverRadius,
            ),
          ),
          if (entry.images > 1)
            // 不做毛玻璃:列表里每行一层模糊会掉帧。
            Positioned(
              right: 4,
              bottom: 4,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: MuseumTokens.badgeFill,
                  borderRadius: MuseumTokens.badgeRadius,
                ),
                child: SizedBox(
                  height: 18,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        const Icon(
                          AppIcons.image,
                          size: 11,
                          color: MuseumTokens.badgeInk,
                        ),
                        const SizedBox(width: 3),
                        Text('${entry.images}', style: MuseumTokens.badgeText),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
