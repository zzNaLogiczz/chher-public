/// 展厅的弹层:首页 •••、单个展厅的 •••、取名、合并。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/icons.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../pages/museum_halls_page.dart';
import '../ui/app_button.dart';
import '../ui/feedback.dart';
import '../ui/press.dart';
import '../ui/sheet_scaffold.dart';
import 'museum_share_sheet.dart';
import 'museum_sheets.dart';

/// 单选列表;当前项打勾。
Future<T?> showMuseumChoices<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> choices,
  T? current,
}) => showAppSheet<T>(
  context,
  builder: (context) {
    final t = AppTokens.of(context);
    return SheetScaffold(
      title: title,
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final (value, label) in choices)
            PressHighlight(
              semanticLabel: label,
              onTap: () => Navigator.of(context).pop(value),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: AppType.body.copyWith(color: t.text),
                        ),
                      ),
                      if (value == current)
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

/// 展厅名;取消或没填返回 null。
Future<String?> showMuseumNameDialog(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(title: title, initial: initial),
  );
  return name == null || name.isEmpty ? null : name;
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});

  final String title, initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLength: 12,
      decoration: const InputDecoration(hintText: '展厅名', counterText: ''),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      AppButton(
        label: '取消',
        variant: AppButtonVariant.quiet,
        onPressed: () => Navigator.pop(context),
      ),
      AppButton(label: '确定', onPressed: _done),
    ],
  );
}

Future<void> createMuseumHall(BuildContext context) async {
  final name = await showMuseumNameDialog(context, title: '新建展厅');
  if (name != null) museumStore.createHall(name);
}

enum _HallAction { export, rename, merge, delete }

/// 改名、合并、删除空展厅。[inHall] 时合并、删除后要离开这一页。
Future<void> showMuseumHallMenu(
  BuildContext context,
  String id, {
  bool inHall = false,
}) async {
  final hall = museumStore.hall(id);
  if (hall == null) return;
  final empty = museumStore.inHall(id).isEmpty;
  final action = await showAppSheet<_HallAction>(
    context,
    builder: (context) {
      Widget row(IconData icon, String label, _HallAction action) =>
          MuseumSheetRow(
            icon: icon,
            label: label,
            danger: action == _HallAction.delete,
            onTap: () => Navigator.of(context).pop(action),
          );
      return SheetScaffold(
        title: hall.name,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!empty)
              row(SolarIconsOutline.upload, '导出这个展厅', _HallAction.export),
            row(AppIcons.pen, '改名', _HallAction.rename),
            if (museumStore.halls.length > 1)
              row(SolarIconsOutline.moveToFolder, '合并到别的展厅', _HallAction.merge),
            if (empty) row(AppIcons.trash, '删除展厅', _HallAction.delete),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case _HallAction.export:
      await showMuseumBackupSheet(
        context,
        title: '导出这个展厅',
        label: hall.name,
        entries: museumStore.inHall(id),
      );
    case _HallAction.rename:
      final name = await showMuseumNameDialog(
        context,
        title: '改名',
        initial: hall.name,
      );
      if (name != null) museumStore.renameHall(id, name);
    case _HallAction.merge:
      final into = await showMuseumChoices<String>(
        context,
        title: '合并到',
        choices: [
          for (final other in museumStore.halls)
            if (other.id != id) (other.id, other.name),
        ],
      );
      if (into == null || !context.mounted) return;
      if (!await _confirmMerge(
        context,
        hall.name,
        museumStore.hallName(into),
      )) {
        return;
      }
      if (inHall && context.mounted) Navigator.of(context).pop();
      museumStore.mergeHalls(id, into);
    case _HallAction.delete:
      if (inHall) Navigator.of(context).pop();
      museumStore.deleteHall(id);
  }
}

/// 合并撤不回来,问一句。
Future<bool> _confirmMerge(
  BuildContext context,
  String from,
  String into,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('合并到「$into」？'),
        content: Text('「$from」里的藏品都移过去，以后这些版块的帖子也归「$into」。'),
        actions: [
          AppButton(
            label: '取消',
            variant: AppButtonVariant.quiet,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(label: '合并', onPressed: () => Navigator.pop(context, true)),
        ],
      ),
    ) ==
    true;

enum _HomeAction { create, organize, check, export, import }

Future<void> showMuseumHomeMenu(BuildContext context) async {
  final count = museumStore.length;
  final action = await showAppSheet<_HomeAction>(
    context,
    builder: (context) {
      Widget row(
        IconData icon,
        String label,
        _HomeAction action, [
        String? value,
      ]) => MuseumSheetRow(
        icon: icon,
        label: label,
        value: value,
        onTap: () => Navigator.of(context).pop(action),
      );
      return SheetScaffold(
        title: '馆藏',
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row(SolarIconsOutline.addFolder, '新建展厅', _HomeAction.create),
            row(AppIcons.pen, '整理展厅', _HomeAction.organize, '改名、合并、排序'),
            if (count > 0 && museumDownloader.loggedIn())
              row(
                AppIcons.refresh,
                '核对全部现状',
                _HomeAction.check,
                // 每件一秒。
                '约 ${math.max(1, (count / 60).round())} 分钟',
              ),
            if (count > 0)
              row(
                SolarIconsOutline.upload,
                '导出全部馆藏',
                _HomeAction.export,
                museumBackupValue(museumStore.recent),
              ),
            row(SolarIconsOutline.archiveDown, '导入备份', _HomeAction.import),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: Text(
                '卸载 App 会一起删掉馆藏。换手机前先导出全部馆藏。',
                style: AppType.caption.copyWith(
                  color: AppTokens.of(context).text3,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case _HomeAction.create:
      await createMuseumHall(context);
    case _HomeAction.organize:
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const MuseumHallsPage()));
    case _HomeAction.export:
      await showMuseumBackupSheet(
        context,
        title: '导出全部馆藏',
        label: '全部馆藏',
        entries: museumStore.recent,
      );
    case _HomeAction.import:
      await importMuseumBackup(context);
    case _HomeAction.check:
      if (museumDownloader.isCheckingAll) return;
      AppToast.show(context, '开始核对');
      final done = await museumDownloader.checkAll();
      if (done && context.mounted) AppToast.show(context, '核对完了');
  }
}
