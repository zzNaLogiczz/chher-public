/// 「分享和导出」、「分享这一楼」、备份包的导入。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../museum/museum_backup.dart';
import '../museum/museum_export_data.dart';
import '../museum/museum_exporter.dart';
import '../museum/museum_files.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../pages/museum_pick_floors_page.dart';
import '../ui/feedback.dart';
import '../ui/picker.dart';
import '../ui/press.dart';
import '../ui/segmented.dart';
import '../ui/sheet_scaffold.dart';
import 'museum_exhibit.dart';
import 'museum_long_image.dart';
import 'museum_sheets.dart';
import 'thread_poll_card.dart';

enum MuseumFormat { image, web, backup }

enum _Scope { opening, author, thread, picked }

/// 长图排版要的一切:存下的楼、投票和屏蔽记录。
Future<MuseumSaved> _load(MuseumEntry entry) async {
  await museumStore.flush();
  await museumStore.loadMarks(entry.tid);
  return museumLoadSaved(museumStore, entry);
}

/// 存相册复用看图器那条原生通道;用户取消就停。
Future<bool> _saveImages(List<File> files) async {
  const channel = MethodChannel('chh/image');
  for (final file in files) {
    final saved =
        await channel.invokeMethod<bool>('save', {
          'path': file.path,
          // 只有馆藏带名字;看图器存图不传,沿用系统那边的默认名。
          'name': file.uri.pathSegments.last,
        }) ??
        false;
    if (!saved) return false;
  }
  return true;
}

Future<File?> _renderImage(
  BuildContext context,
  MuseumEntry entry,
  MuseumSaved saved,
  MuseumImageScope scope,
  MuseumImageMeter meter,
  ValueChanged<double> onProgress,
) async {
  final out = await museumExportDir();
  if (!context.mounted) throw const MuseumImageCancelled();
  return renderMuseumImage(
    context,
    entry: entry,
    posts: saved.posts,
    scope: scope,
    out: out,
    poll: meter.poll,
    meter: meter,
    onProgress: onProgress,
  );
}

MuseumImageMeter _meterFor(MuseumEntry entry, MuseumSaved saved) =>
    MuseumImageMeter(
      entry,
      saved.posts,
      poll: switch (saved.poll) {
        final poll? => ThreadPollCard(poll: museumPoll(poll)),
        null => null,
      },
    );

/// 弹层滑上来以后再量,免得和进场动画抢帧。
Future<void> _settled(BuildContext context) async {
  final animation = ModalRoute.of(context)?.animation;
  if (animation == null || animation.isCompleted) return;
  final done = Completer<void>();
  void listen(AnimationStatus status) {
    if (!status.isAnimating && !done.isCompleted) done.complete();
  }

  animation.addStatusListener(listen);
  await done.future;
  animation.removeStatusListener(listen);
}

/// 单件藏品三种格式。
Future<void> showMuseumShareSheet(BuildContext context, int tid) async {
  final entry = museumStore[tid];
  if (entry == null || entry.job != MuseumJobState.done) return;
  await showAppSheet<void>(
    context,
    builder: (_) => _ShareSheet(
      title: '分享和导出',
      number: entry.no,
      contextLine: entry.title,
      entries: [entry],
      single: entry,
    ),
  );
}

/// 展厅、全部馆藏只出备份包。
Future<void> showMuseumBackupSheet(
  BuildContext context, {
  required String title,
  required String label,
  required List<MuseumEntry> entries,
}) => showAppSheet<void>(
  context,
  builder: (_) => _ShareSheet(
    title: title,
    contextLine: '${entries.length} 件',
    entries: entries,
    label: label,
  ),
);

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.title,
    required this.entries,
    this.contextLine,
    this.number,
    this.single,
    this.label,
  });

  final String title;
  final String? contextLine, label;
  final int? number;
  final List<MuseumEntry> entries;

  /// 只有单件时才出长图和网页。
  final MuseumEntry? single;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  late var _format = widget.single == null
      ? MuseumFormat.backup
      : MuseumFormat.image;
  var _scope = _Scope.opening;
  Set<int> _picked = const {};
  Future<MuseumSaved>? _saved;
  MuseumImageMeter? _meter;

  /// 量过的范围;没量完的不在里面。
  final _measured = <_Scope, MuseumImageSize>{};
  ({int web, int backup})? _bytes;

  /// 正在生成时是进度;备份包没有进度,记 0。
  double? _progress;

  @override
  void initState() {
    super.initState();
    final entry = widget.single;
    if (entry != null) _loadSaved(entry);
    _estimate();
  }

  Future<void> _estimate() async {
    try {
      final bytes = await museumEstimateExport(museumStore, widget.entries);
      if (mounted) setState(() => _bytes = bytes);
    } catch (error) {
      // 估不出来就空着。
      debugPrint('museum estimate: $error');
    }
  }

  void _loadSaved(MuseumEntry entry) {
    final saved = _saved = _load(entry);
    saved.then(
      (value) {
        if (!mounted) return;
        _meter = _meterFor(entry, value);
        _measure();
      },
      onError: (Object _) {
        // 点按钮时再读一次,错在那里报。
        if (mounted) _saved = null;
      },
    );
  }

  /// 三个固定范围挨个量,放不下的置灰。
  Future<void> _measure() async {
    try {
      await _settled(context);
      for (final scope in const [
        _Scope.opening,
        _Scope.author,
        _Scope.thread,
      ]) {
        if (!mounted) return;
        final size = await _meter!.measure(context, _scopeOf(scope));
        if (mounted) setState(() => _measured[scope] = size);
      }
    } on MuseumImageCancelled {
      return;
    } catch (error) {
      debugPrint('museum measure: $error');
    }
  }

  MuseumImageScope _scopeOf(_Scope scope) => switch (scope) {
    _Scope.opening => const MuseumOpeningScope(),
    _Scope.author => const MuseumAuthorScope(),
    _Scope.thread => const MuseumThreadScope(),
    _Scope.picked => MuseumPickedScope(_picked),
  };

  /// 「1 张 · 约 6 MB」。
  String _imageEstimate() {
    final size = _measured[_scope];
    return size == null || !size.fits
        ? ''
        : '1 张 · 约 ${museumBytes(size.bytes)}';
  }

  String _size(int? bytes) => bytes == null ? '' : '约 ${museumBytes(bytes)}';
  Future<void> _pick() async {
    final entry = widget.single!;
    final MuseumSaved saved;
    try {
      saved = await (_saved ?? _load(entry));
    } catch (_) {
      if (mounted) AppToast.show(context, '没导出成功');
      return;
    }
    if (!mounted) return;
    final meter = _meter ??= _meterFor(entry, saved);
    final picked = await Navigator.of(context).push<Set<int>>(
      MaterialPageRoute(
        builder: (_) => MuseumPickFloorsPage(
          posts: saved.posts,
          initial: _picked,
          fits: (pids) async => !mounted
              ? true
              : (await meter.measure(context, MuseumPickedScope(pids))).fits,
        ),
      ),
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() {
      _picked = picked;
      _scope = _Scope.picked;
      _measured.remove(_Scope.picked);
    });
    try {
      final size = await meter.measure(context, MuseumPickedScope(picked));
      if (mounted) setState(() => _measured[_Scope.picked] = size);
    } on MuseumImageCancelled {
      return;
    }
  }

  Future<List<File>> _produce() async {
    final entry = widget.single;
    switch (_format) {
      case MuseumFormat.image:
        final saved = await (_saved ?? _load(entry!));
        if (!mounted) throw const MuseumImageCancelled();
        final image = await _renderImage(
          context,
          entry!,
          saved,
          _scopeOf(_scope),
          _meter ??= _meterFor(entry, saved),
          _onProgress,
        );
        return [?image];
      case MuseumFormat.web:
        return [
          await exportMuseumWeb(museumStore, entry!, onProgress: _onProgress),
        ];
      case MuseumFormat.backup:
        return [
          await exportMuseumBackup(
            museumStore,
            widget.entries,
            label: widget.label,
          ),
        ];
    }
  }

  void _onProgress(double value) {
    if (mounted) setState(() => _progress = value);
  }

  Future<void> _run({required bool share}) async {
    if (_progress != null) return;
    setState(() => _progress = 0);
    try {
      final files = await _produce();
      if (!mounted || files.isEmpty) return;
      if (share) {
        await shareMuseumFiles([for (final file in files) file.path]);
      } else if (_format == MuseumFormat.image) {
        if (await _saveImages(files) && mounted) {
          AppToast.show(context, '图片已保存');
        }
      } else if (await saveMuseumFile(files.single.path) && mounted) {
        AppToast.show(context, '文件已保存');
      }
    } on MuseumImageCancelled {
      return;
    } on MuseumImageTooLong {
      if (mounted) AppToast.show(context, museumImageTooLongText);
    } catch (error) {
      debugPrint('museum export: $error');
      if (mounted) AppToast.show(context, '没导出成功');
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Widget _card(
    BuildContext context, {
    required MuseumFormat format,
    required String name,
    required String extension,
    required String size,
    required String note,
    Widget? below,
  }) {
    final t = AppTokens.of(context);
    final selected = _format == format;
    return PressScale(
      scale: AppPressScale.content,
      semanticLabel: name,
      onTap: _progress == null ? () => setState(() => _format = format) : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.sheet,
          borderRadius: MuseumTokens.cardRadius,
          boxShadow: selected ? MuseumTokens.cardRing(t) : null,
          border: selected ? null : Border.all(color: t.separator, width: .5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(name, style: AppType.headline.copyWith(color: t.text)),
                  const SizedBox(width: 6),
                  Text(
                    extension,
                    style: AppType.footnote.copyWith(color: t.text3),
                  ),
                  const Spacer(),
                  Text(size, style: AppType.footnote.copyWith(color: t.text2)),
                ],
              ),
              const SizedBox(height: 4),
              Text(note, style: AppType.footnote.copyWith(color: t.text2)),
              ?below,
            ],
          ),
        ),
      ),
    );
  }

  /// 两个按钮各占一半,和大帖确认里的同一种面。
  Widget _button(
    AppTokens t,
    String label, {
    required bool primary,
    required VoidCallback? onTap,
  }) => PressScale(
    onTap: onTap,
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

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final busy = _progress != null;
    final progress = _progress ?? 0;
    final busyLabel = progress > 0 ? '生成中 ${(progress * 100).floor()}%' : '生成中';
    final number = widget.number;
    final tooLong = {
      for (final e in _measured.entries)
        if (!e.value.fits) e.key,
    };
    return SheetScaffold(
      title: widget.title,
      contextLine: widget.contextLine,
      showClose: false,
      trailing: number == null
          ? null
          : Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: MuseumNumber(number),
              ),
            ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.single != null) ...[
              _card(
                context,
                format: MuseumFormat.image,
                name: '长图',
                extension: '.jpg',
                size: _imageEstimate(),
                note: '发微信、存相册。底部带原帖地址和日期。',
                below: _format != MuseumFormat.image
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (tooLong.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              museumImageTooLongText,
                              style: AppType.footnote.copyWith(color: t.text3),
                            ),
                          ],
                          const SizedBox(height: 10),
                          AppSegmented<_Scope>(
                            // 挑几楼永远点得动:要换掉挑的楼。
                            disabled: {...tooLong}..remove(_Scope.picked),
                            options: const [
                              PickerOption(value: _Scope.opening, label: '主楼'),
                              PickerOption(value: _Scope.author, label: '楼主的楼'),
                              PickerOption(value: _Scope.thread, label: '整帖'),
                              PickerOption(value: _Scope.picked, label: '挑几楼…'),
                            ],
                            value: _scope,
                            onChanged: (scope) {
                              if (busy) return;
                              if (scope == _Scope.picked) {
                                _pick();
                              } else {
                                setState(() => _scope = scope);
                              }
                            },
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 10),
              _card(
                context,
                format: MuseumFormat.web,
                name: '网页',
                extension: '.html',
                size: _size(_bytes?.web),
                note: '手机、电脑的浏览器都能打开，有目录、能搜索、能看大图。',
              ),
              const SizedBox(height: 10),
            ],
            _card(
              context,
              format: MuseumFormat.backup,
              name: '备份包',
              extension: '.chhers',
              size: _size(_bytes?.backup),
              note: '换手机或重装以后，导回馆藏。',
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _button(
                    t,
                    busy
                        ? busyLabel
                        : _format == MuseumFormat.image
                        ? '存到相册'
                        : '存到文件',
                    primary: true,
                    onTap: busy ? null : () => _run(share: false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _button(
                    t,
                    '分享',
                    primary: false,
                    onTap: busy ? null : () => _run(share: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '导出的东西里没有你的账号信息。',
              textAlign: TextAlign.center,
              style: AppType.caption.copyWith(color: t.text3),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }
}

/// 藏品里每楼 ••• 的两行:「分享这一楼」「存成图片」。
class MuseumFloorShareRows extends StatefulWidget {
  const MuseumFloorShareRows({
    super.key,
    required this.tid,
    required this.pid,
    required this.replies,
  });

  final int tid, pid;

  /// 图里会带上的回复数。
  final int replies;

  @override
  State<MuseumFloorShareRows> createState() => _MuseumFloorShareRowsState();
}

class _MuseumFloorShareRowsState extends State<MuseumFloorShareRows> {
  /// 正在生成的是哪一个:true 分享,false 存图。
  bool? _sharing;
  var _progress = 0.0;
  var _tooLong = false;
  MuseumImageMeter? _meter;

  MuseumImageScope get _scope => MuseumFloorScope(widget.pid);

  @override
  void initState() {
    super.initState();
    _measure();
  }

  /// 菜单弹出来以后量一下,放不下就置灰。
  Future<void> _measure() async {
    final entry = museumStore[widget.tid];
    if (entry == null) return;
    try {
      // 只是量高度,不等落盘。
      final saved = await museumLoadSaved(museumStore, entry);
      if (!mounted) return;
      await _settled(context);
      if (!mounted) return;
      final meter = _meter = _meterFor(entry, saved);
      final size = await meter.measure(context, _scope);
      if (mounted && !size.fits) setState(() => _tooLong = true);
    } on MuseumImageCancelled {
      return;
    } catch (error) {
      // 读不出来的话,点的时候再报。
      debugPrint('museum measure: $error');
    }
  }

  Future<void> _run(bool share) async {
    final entry = museumStore[widget.tid];
    if (_sharing != null || entry == null) return;
    setState(() {
      _sharing = share;
      _progress = 0;
    });
    try {
      final saved = await _load(entry);
      if (!mounted) return;
      final image = await _renderImage(
        context,
        entry,
        saved,
        _scope,
        _meter ??= _meterFor(entry, saved),
        (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (!mounted || image == null) return;
      if (share) {
        await shareMuseumFiles([image.path]);
      } else {
        if (!await _saveImages([image]) || !mounted) return;
        AppToast.show(context, '图片已保存');
      }
      if (mounted) Navigator.of(context).pop();
    } on MuseumImageCancelled {
      return;
    } on MuseumImageTooLong {
      if (mounted) {
        setState(() => _tooLong = true);
        AppToast.show(context, museumImageTooLongText);
      }
    } catch (error) {
      debugPrint('museum export: $error');
      if (mounted) AppToast.show(context, '没导出成功');
    } finally {
      if (mounted) setState(() => _sharing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = '生成中 ${(_progress * 100).floor()}%';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MuseumSheetRow(
          icon: SolarIconsOutline.upload,
          label: '分享这一楼',
          enabled: !_tooLong,
          value: _tooLong
              ? museumFloorTooLongText
              : _sharing == true
              ? busy
              : widget.replies > 0
              ? '图片，含 ${widget.replies} 条回复'
              : '图片',
          onTap: () => _run(true),
        ),
        MuseumSheetRow(
          icon: SolarIconsOutline.galleryDownload,
          label: '存成图片',
          enabled: !_tooLong,
          value: _tooLong
              ? museumFloorTooLongText
              : _sharing == false
              ? busy
              : null,
          onTap: () => _run(false),
        ),
      ],
    );
  }
}

/// 选一个备份包并进馆藏。
Future<void> importMuseumBackup(BuildContext context) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  void say(String text) {
    if (overlay.mounted) AppToast.show(overlay.context, text, host: overlay);
  }

  try {
    final picked = await pickMuseumFile();
    if (picked == null) return;
    say('正在导入…');
    final file = File(picked);
    try {
      final result = await museumImportBackup(
        museumStore,
        file,
        await museumExportDir('museum_import_staging'),
        dispatch: museumDispatch,
      );
      say(museumImportSummary(result));
    } finally {
      try {
        await file.delete();
      } on FileSystemException {
        // 留给系统清缓存。
      }
    }
  } catch (error) {
    debugPrint('museum import: $error');
    say('这个备份包读不了');
  }
}

String museumImportSummary(MuseumImportResult result) {
  final parts = [
    if (result.added > 0) '导入 ${result.added} 件',
    if (result.merged > 0) '合并 ${result.merged} 件',
    if (result.failed > 0) '${result.failed} 件没导进来',
  ];
  return parts.isEmpty ? '没有要导入的新内容' : parts.join(' · ');
}

/// 「备份包 · 18 MB」
String museumBackupValue(Iterable<MuseumEntry> entries) =>
    '备份包 · ${museumBytes(museumExportBytes(entries))}';
