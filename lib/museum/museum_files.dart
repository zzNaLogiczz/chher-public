/// 交给系统:分享、存到文件、选文件。原生实现在 chh/files。
library;

import 'package:flutter/services.dart';

const _channel = MethodChannel('chh/files');

String museumMimeOf(String path) => switch (path.split('.').last) {
  'jpg' => 'image/jpeg',
  'html' => 'text/html',
  _ => 'application/octet-stream',
};

/// 打开系统分享。[paths] 要在 cache 目录里。
Future<void> shareMuseumFiles(List<String> paths) => _channel.invokeMethod(
  'share',
  {'paths': paths, 'mime': museumMimeOf(paths.first)},
);

/// 让用户选地方存一份;取消返回 false。
Future<bool> saveMuseumFile(String path) async =>
    await _channel.invokeMethod<bool>('saveTo', {
      'path': path,
      'name': path.split('/').last,
      'mime': museumMimeOf(path),
    }) ??
    false;

/// 让用户选一个文件,返回复制到 cache 里的路径;取消返回 null。
Future<String?> pickMuseumFile() => _channel.invokeMethod<String>('pick');
