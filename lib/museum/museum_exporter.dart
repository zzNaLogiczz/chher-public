/// 导出和导入的入口:准备目录,把活交给后台。
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../core/app_log.dart';
import '../core/app_paths.dart';
import '../design/display_text.dart';
import '../parser/image_dimensions.dart';
import 'museum_backup.dart';
import 'museum_export_data.dart';
import 'museum_jpeg.dart';
import 'museum_models.dart';
import 'museum_rules.dart';
import 'museum_sanitize.dart';
import 'museum_store.dart';

/// 放在 cache 里,每次导出前清掉上一次的。
Future<Directory> museumExportDir([String name = 'museum_export']) async {
  final directory = await AppPaths.instance.subdir(name, inCache: true);
  if (directory == null) throw const FileSystemException('cache unavailable');
  await for (final old in directory.list()) {
    try {
      await old.delete(recursive: true);
    } on FileSystemException {
      // 占着的留给下次。
    }
  }
  return directory;
}

String _stem(MuseumEntry entry) =>
    '馆藏-${museumNo(entry.no)}-${normalizeDisplayText(entry.title)}';

MuseumExportInput _input(
  MuseumStore store,
  List<MuseumEntry> entries,
  String target,
) => MuseumExportInput(
  root: store.path,
  entries: entries,
  halls: store.halls,
  media: store.mediaPaths(),
  target: target,
  now: DateTime.now(),
);

// 顶层函数:送进后台的闭包只带数据。
int Function() _webWork(MuseumExportInput input) =>
    () => museumWriteWeb(input);

List<String> Function() _webImagesWork(MuseumExportInput input) =>
    () => museumWebImages(input);

({int web, int backup}) Function() _sizesWork(MuseumExportInput input) =>
    () => museumExportSizes(input);

void Function() _backupWork(MuseumExportInput input) =>
    () => museumWriteBackup(input);

/// 铺白底再编码。[rgba] 是预乘过透明度的像素。
void Function() _jpegWork(
  String target,
  int width,
  TransferableTypedData rgba,
) => () {
  final pixels = rgba.materialize().asUint8List();
  for (var i = 0; i < pixels.length; i += 4) {
    final rest = 255 - pixels[i + 3];
    if (rest == 0) continue;
    pixels[i] += rest;
    pixels[i + 1] += rest;
    pixels[i + 2] += rest;
  }
  encodeMuseumJpeg(File(target), width, [
    pixels,
  ], quality: museumWebImageQuality);
};

/// 按网页的尺寸重新编码一张;原样带更合适时返回 null。
///
/// 论坛上有不少少了结束标记或尾巴被截掉的 JPEG,浏览器照样显示,引擎却整张
/// 拒收;补上标记再解一次,缺的那段是灰的,和浏览器里看到的一样。
Future<String?> _shrink(MuseumStore store, String source, String target) async {
  try {
    return await _reencode(
      store,
      source,
      target,
      await ui.ImmutableBuffer.fromFilePath(source),
    );
  } catch (_) {
    final bytes = await File(source).readAsBytes();
    if (bytes.length < 2 || bytes[0] != 0xff || bytes[1] != 0xd8) rethrow;
    final closed = BytesBuilder(copy: false)
      ..add(bytes)
      ..add(const [0xff, 0xd9]);
    return _reencode(
      store,
      source,
      target,
      await ui.ImmutableBuffer.fromUint8List(closed.takeBytes()),
    );
  }
}

/// 解码走引擎(顺带转正拍摄方向),编码在后台。用完释放 [buffer]。
Future<String?> _reencode(
  MuseumStore store,
  String source,
  String target,
  ui.ImmutableBuffer buffer,
) async {
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    final length = await File(source).length();
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final edge = math.max(descriptor.width, descriptor.height);
    if (museumKeepsOriginal(source, length, edge)) return null;
    final scale = math.min(1.0, museumWebImageEdge / edge);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    // 动图整个原样带,别压成一帧。
    if (codec.frameCount > 1) return null;
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData();
    final work = _jpegWork(
      target,
      image.width,
      TransferableTypedData.fromList([data!.buffer.asUint8List()]),
    );
    await store.compute(work);
    // 尺寸本来就够小的,压完反而大就还用原图。
    return edge <= museumWebImageEdge && await File(target).length() >= length
        ? null
        : target;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// 没压成的那张是哪张、什么样:文件名、大小、文件头、网址和报错。
Future<String> _failure(
  MuseumStore store,
  MuseumEntry entry,
  String source,
  Object error,
) async {
  final name = source.split('/').last;
  var detail = '$name ext=${name.split('.').last}';
  try {
    final file = File(source);
    final bytes = await file.readAsBytes();
    final size = readImageDimensions(bytes);
    final head = [
      for (final byte in bytes.take(12)) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    detail +=
        ' ${bytes.length}B ${size == null ? '?' : '${size.width}x${size.height}'}'
        ' head=$head';
    final job = await store.job(entry.tid);
    final key = name.split('.').first;
    for (final image in job.images.entries) {
      if (image.value.key == key) {
        detail += ' ${museumCleanText(image.key)}';
        break;
      }
    }
  } catch (_) {
    // 读不出细节就只报名字和异常。
  }
  return '网页图没压成 $detail $error';
}

/// 单个网页:先把图压一遍,[onProgress] 跟着图走。
Future<File> exportMuseumWeb(
  MuseumStore store,
  MuseumEntry entry, {
  ValueChanged<double>? onProgress,
}) async {
  final watch = Stopwatch()..start();
  final directory = await museumExportDir();
  await store.flush();
  final path = '${directory.path}/${museumFileName(_stem(entry), 'html')}';
  final input = _input(store, [entry], path);
  final sources = await store.compute(_webImagesWork(input));
  final small = await Directory('${directory.path}/images').create();
  final replaced = <String, String>{};
  for (final (i, source) in sources.indexed) {
    try {
      final result = await _shrink(store, source, '${small.path}/$i.jpg');
      if (result != null) replaced[source] = result;
    } catch (error) {
      // 解不开的原样带。
      AppLog.w('MUSEUM', await _failure(store, entry, source, error));
    }
    onProgress?.call((i + 1) / (sources.length + 1));
  }
  final count = await store.compute(_webWork(input.compressed(replaced)));
  await small.delete(recursive: true);
  final out = File(path);
  AppLog.i(
    'MUSEUM',
    '网页 ${entry.tid} $count ${await out.length()} ${watch.elapsedMilliseconds}ms',
  );
  return out;
}

/// 弹层上网页和备份包的估算。
Future<({int web, int backup})> museumEstimateExport(
  MuseumStore store,
  List<MuseumEntry> entries,
) async {
  // 只是估算,不等落盘。
  return store.compute(_sizesWork(_input(store, _exportable(entries), '')));
}

List<MuseumEntry> _exportable(List<MuseumEntry> entries) => [
  for (final entry in entries)
    if (entry.job == MuseumJobState.done && !entry.supplementing) entry,
];

/// 只带已经存完的。[label] 是展厅名或「全部馆藏」,单件时不用。
Future<File> exportMuseumBackup(
  MuseumStore store,
  List<MuseumEntry> entries, {
  String? label,
}) async {
  final watch = Stopwatch()..start();
  final directory = await museumExportDir();
  await store.flush();
  final done = _exportable(entries);
  if (done.isEmpty) throw const FileSystemException('nothing to export');
  final stem = label == null
      ? _stem(done.single)
      : '馆藏-$label-${museumExportDateStamp(DateTime.now())}';
  final path = '${directory.path}/${museumFileName(stem, 'chhers')}';
  await store.compute(_backupWork(_input(store, done, path)));
  final out = File(path);
  AppLog.i(
    'MUSEUM',
    '备份包 ${done.length} ${await out.length()} ${watch.elapsedMilliseconds}ms',
  );
  return out;
}

String museumExportDateStamp(DateTime at) =>
    '${at.year}${'${at.month}'.padLeft(2, '0')}${'${at.day}'.padLeft(2, '0')}';

/// 文件大小的估计:正文页面加图片。
int museumExportBytes(Iterable<MuseumEntry> entries) =>
    entries.fold(0, (sum, e) => sum + e.pageBytes + e.imageBytes);
