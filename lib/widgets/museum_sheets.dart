/// 馆藏的弹层:正在入藏、展签、大帖确认、选展厅、移出确认。
library;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/icons.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../museum/museum_downloader.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../ui/app_button.dart';
import '../ui/press.dart';
import '../ui/sheet_scaffold.dart';
import 'museum_entry.dart';
import 'museum_share_sheet.dart';
import 'chhers_loader.dart';
import 'museum_exhibit.dart';
import 'museum_status.dart';

const _tabular = [FontFeature.tabularFigures()];

const museumBlockedText = '论坛暂时拦了请求，稍后自动接着存';

/// 右上角的「No.0129」。
class MuseumNumber extends StatelessWidget {
  const MuseumNumber(this.no, {super.key, this.size = AppType.sizeCaption});

  final int no;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    museumNo(no),
    style: TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w600,
      letterSpacing: size * .06,
      height: 1.4,
      color: AppTokens.of(context).text3,
      fontFeatures: _tabular,
    ),
  );
}

/// 展签里「标签 — 值」两列。
class MuseumFacts extends StatelessWidget {
  const MuseumFacts(this.rows, {super.key});

  /// 值是一段字或带颜色的 [InlineSpan]。
  final List<(String, Object)> rows;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final style = AppType.footnote.copyWith(
      height: 1.55,
      fontFeatures: _tabular,
    );
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
      children: [
        for (final (index, (label, value)) in rows.indexed)
          TableRow(
            children: [
              Padding(
                padding: EdgeInsets.only(top: index == 0 ? 0 : 4, right: 14),
                child: Text(label, style: style.copyWith(color: t.text3)),
              ),
              Padding(
                padding: EdgeInsets.only(top: index == 0 ? 0 : 4),
                child: Text.rich(
                  value is InlineSpan ? value : TextSpan(text: '$value'),
                  style: style.copyWith(color: t.text2),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// 弹层里的一行操作。
class MuseumSheetRow extends StatelessWidget {
  const MuseumSheetRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.value,
    this.chevron,
    this.danger = false,
    this.trailing,
    this.enabled = true,
  });

  /// 置灰、点不动。
  final bool enabled;

  /// 右侧不是文字时用它。
  final Widget? trailing;

  final IconData icon;
  final String label;
  final String? value;
  final IconData? chevron;
  final bool danger;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final color = !enabled
        ? t.text3
        : danger
        ? MuseumTokens.danger(t)
        : null;
    return PressHighlight(
      onTap: enabled ? onTap : null,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(icon, size: 24, color: color ?? t.text2),
                ),
              ),
              Text(label, style: AppType.body.copyWith(color: color ?? t.text)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  value ?? '',
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.subhead.copyWith(
                    color: enabled ? t.text2 : t.text3,
                  ),
                ),
              ),
              ?trailing,
              if (chevron != null) ...[
                const SizedBox(width: 4),
                Icon(chevron, size: 14, color: t.text3),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 入藏、规模、现状。
List<(String, Object)> museumLabelRows(AppTokens t, MuseumEntry entry) {
  final state = museumLabelState(t, entry);
  return [
    ('入藏', museumMoment(entry.archivedAt)),
    ('规模', museumScale(entry)),
    if (state != null)
      (
        '现状',
        TextSpan(
          children: [
            TextSpan(
              text: state.head,
              style: TextStyle(color: state.color),
            ),
            TextSpan(text: state.tail),
          ],
        ),
      ),
  ];
}

/// 整帖看不到时下面的那两句。
Widget? museumLabelNote(AppTokens t, MuseumEntry entry) {
  final note = museumLabelState(t, entry)?.note;
  return note == null
      ? null
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(note, style: AppType.footnote.copyWith(color: t.text2)),
        );
}

/// 一件藏品的弹层:下着的时候是进度,下完是展签,随任务实时切换。
Future<void> showMuseumSheet(
  BuildContext context,
  int tid, {
  bool inExhibit = false,
}) async {
  // 重启后停着的任务,进度要从清单里读。
  final entry = museumStore[tid];
  if (entry != null &&
      entry.job != MuseumJobState.done &&
      museumStore.jobInMemory(tid) == null) {
    await museumStore.job(tid);
    if (!context.mounted) return;
  }
  // 弹层关掉后由打开它的页面接着做事。
  final action = await showAppSheet<_SheetAction>(
    context,
    builder: (_) => _EntrySheet(tid: tid, inExhibit: inExhibit),
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case _SheetAction.open:
      await openMuseumExhibit(context, tid);
    case _SheetAction.export:
      await showMuseumShareSheet(context, tid);
    case _SheetAction.cancel:
      await museumDownloader.remove(tid);
    case _SheetAction.remove:
      if (!await _confirmRemove(context) || !context.mounted) return;
      // 先离开藏品页,它正读着要删的文件。
      if (inExhibit) Navigator.of(context).pop();
      await museumDownloader.remove(tid);
  }
}

enum _SheetAction { open, export, cancel, remove }

class _EntrySheet extends StatelessWidget {
  const _EntrySheet({required this.tid, required this.inExhibit});

  final int tid;
  final bool inExhibit;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([museumStore, museumDownloader]),
    builder: (context, _) {
      final entry = museumStore[tid];
      if (entry == null) return const SizedBox.shrink();
      final done = entry.job == MuseumJobState.done;
      final failed = entry.job == MuseumJobState.failed;
      final t = AppTokens.of(context);
      return SheetScaffold(
        title: done
            ? '已入藏'
            : failed
            ? '没存完'
            : '正在入藏',
        contextLine: entry.title,
        showClose: false,
        trailing: Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: MuseumNumber(entry.no),
          ),
        ),
        body: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                child: DecoratedBox(
                  decoration: AppFaces.well(t),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: done
                        ? _done(context, entry)
                        : _saving(context, entry),
                  ),
                ),
              ),
              MuseumSheetRow(
                icon: SolarIconsOutline.moveToFolder,
                label: '展厅',
                value: museumStore.hallName(entry.hallId),
                chevron: AppIcons.down,
                onTap: () => _pickHall(context, tid),
              ),
              if (done && entry.status.state != MuseumStatusState.gone) ...[
                MuseumSheetRow(
                  icon: AppIcons.refresh,
                  label: '补存新回复',
                  value: entry.supplementing
                      ? null
                      : entry.newReplies > 0
                      ? '${entry.newReplies} 条'
                      : entry.status.checkedAt != null &&
                            entry.scope == MuseumScope.all
                      ? '没有新回复'
                      : null,
                  trailing: entry.supplementing
                      ? const ChhersLoader(
                          size: ChhersLoaderSize.list,
                          delayed: false,
                        )
                      : null,
                  onTap: () => museumDownloader.supplement(tid),
                ),
                if (entry.supplementing && museumDownloader.isWaiting(tid))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(64, 0, 20, 8),
                    child: Text(
                      museumBlockedText,
                      style: AppType.caption.copyWith(color: t.text3),
                    ),
                  ),
              ],
              if (failed)
                MuseumSheetRow(
                  icon: SolarIconsOutline.archiveDown,
                  label: '继续入藏',
                  onTap: () => museumDownloader.retry(tid),
                ),
              if (done)
                MuseumSheetRow(
                  icon: SolarIconsOutline.upload,
                  label: '导出',
                  chevron: AppIcons.forward,
                  onTap: () => Navigator.of(context).pop(_SheetAction.export),
                ),
              if (done && !inExhibit)
                MuseumSheetRow(
                  icon: SolarIconsOutline.archive,
                  label: '在馆藏里打开',
                  chevron: AppIcons.forward,
                  onTap: () => Navigator.of(context).pop(_SheetAction.open),
                ),
              if (done)
                MuseumSheetRow(
                  icon: SolarIconsOutline.trashBinMinimalistic,
                  label: '移出馆藏',
                  danger: true,
                  onTap: () => Navigator.of(context).pop(_SheetAction.remove),
                )
              else
                MuseumSheetRow(
                  icon: SolarIconsOutline.closeCircle,
                  label: '取消入藏',
                  danger: true,
                  onTap: () => Navigator.of(context).pop(_SheetAction.cancel),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );

  Widget _saving(BuildContext context, MuseumEntry entry) {
    final t = AppTokens.of(context);
    final job = museumStore.jobInMemory(entry.tid);
    final label = AppType.footnote.copyWith(
      color: t.text2,
      fontFeatures: _tabular,
    );
    final number = TextStyle(fontWeight: FontWeight.w600, color: t.text);
    Widget count(String name, int done, int total) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$name '),
          TextSpan(text: '$done', style: number),
          TextSpan(text: ' / $total'),
        ],
      ),
      style: label,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            count('页', entry.pages, job?.totalPages ?? entry.pages),
            count('图', entry.images, job?.contentImages ?? entry.images),
          ],
        ),
        const SizedBox(height: 10),
        MuseumBar(value: museumProgress(entry), height: 6),
        if (entry.job != MuseumJobState.failed) ...[
          const SizedBox(height: 8),
          Text(
            museumDownloader.isWaiting(entry.tid)
                ? museumBlockedText
                : '可以接着读，也可以离开这一页',
            style: AppType.caption.copyWith(
              fontWeight: FontWeight.w400,
              color: t.text3,
            ),
          ),
        ],
      ],
    );
  }

  Widget _done(BuildContext context, MuseumEntry entry) {
    final t = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MuseumFacts(museumLabelRows(t, entry)),
        ?museumLabelNote(t, entry),
        if (entry.missingImages > 0)
          PressScale(
            onTap: () => museumDownloader.retry(entry.tid),
            semanticLabel: '重试没存下的图',
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '${entry.missingImages} 张图没存下 · '),
                      TextSpan(
                        text: '重试',
                        style: TextStyle(color: t.accent),
                      ),
                    ],
                  ),
                  style: AppType.footnote.copyWith(color: t.text2),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 4 / 6 高的进度条。
class MuseumBar extends StatelessWidget {
  const MuseumBar({super.key, required this.value, required this.height});

  final double value, height;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return DecoratedBox(
      decoration: AppFaces.well(t, radius: height / 2),
      child: SizedBox(
        height: height,
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: value,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.accent,
              borderRadius: BorderRadius.circular(height / 2),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pickHall(BuildContext context, int tid) => showAppSheet<void>(
  context,
  builder: (context) {
    final t = AppTokens.of(context);
    final current = museumStore[tid]?.hallId;
    return SheetScaffold(
      title: '展厅',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final hall in museumStore.halls)
            PressHighlight(
              semanticLabel: hall.name,
              onTap: () {
                museumStore.moveTo(tid, hall.id);
                Navigator.of(context).pop();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          hall.name,
                          style: AppType.body.copyWith(color: t.text),
                        ),
                      ),
                      if (hall.id == current)
                        Icon(AppIcons.success, size: 20, color: t.accent),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  },
);

Future<bool> _confirmRemove(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移出馆藏？'),
        content: const Text('存下的内容和图片会删掉，论坛上的原帖不受影响。'),
        actions: [
          AppButton(
            label: '取消',
            variant: AppButtonVariant.quiet,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(
            label: '移出',
            variant: AppButtonVariant.destructive,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ) ==
    true;

/// 大帖确认;返回要存的范围,划掉弹层返回 null。
Future<MuseumScope?> showMuseumLargeSheet(
  BuildContext context,
  MuseumPlan plan,
) => showAppSheet<MuseumScope>(
  context,
  builder: (context) {
    final t = AppTokens.of(context);
    final all = plan.estimate;
    final author = plan.authorEstimate;
    Widget figure(String value, String label) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: AppType.title2.copyWith(
                  fontWeight: FontWeight.w600,
                  color: t.text,
                  fontFeatures: _tabular,
                ),
              ),
            ),
            Text(
              label,
              style: AppType.caption.copyWith(
                fontWeight: FontWeight.w400,
                color: t.text3,
              ),
            ),
          ],
        ),
      ),
    );
    Widget button(String label, MuseumScope scope, {required bool primary}) =>
        PressScale(
          onTap: () => Navigator.of(context).pop(scope),
          semanticLabel: label,
          child: DecoratedBox(
            decoration: primary
                ? AppFaces.satin(t, radius: 24)
                : AppFaces.sheet(t, radius: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(
                child: Text(
                  label,
                  style: AppType.subhead.copyWith(
                    fontWeight: FontWeight.w600,
                    color: primary ? t.onAccent : t.text,
                  ),
                ),
              ),
            ),
          ),
        );
    var note = '全部存下来大约要 ${all.minutes} 分钟。';
    if (author != null) {
      note +=
          '只存楼主的楼：约 ${author.images} 张图、${museumBytes(author.bytes)}，'
          '${author.minutes} 分钟左右。';
    }
    return SheetScaffold(
      title: '这一帖很大',
      showClose: false,
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: AppFaces.well(t),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      figure('${all.pages}', '页'),
                      figure('约 ${all.images}', '张图'),
                      figure('约 ${museumBytes(all.bytes)}', '占用'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(note, style: AppType.subhead.copyWith(color: t.text2)),
              const SizedBox(height: 18),
              button('全部入藏', MuseumScope.all, primary: true),
              if (author != null) ...[
                const SizedBox(height: 10),
                button('只存楼主的楼', MuseumScope.author, primary: false),
              ],
            ],
          ),
        ),
      ),
    );
  },
);
