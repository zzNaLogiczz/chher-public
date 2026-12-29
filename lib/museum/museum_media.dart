/// 藏品图片的下载:站点图带和 App 一样的请求头,登录 Cookie 只发给本站。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../parser/image_dimensions.dart';

abstract class MuseumImageFetcher {
  /// 把 [url] 存进 [target];失败时抛异常。
  Future<void> download(String url, File target);
}

class HttpMuseumImageFetcher implements MuseumImageFetcher {
  HttpMuseumImageFetcher({
    required this.headers,
    required this.cookieHeader,
    this.cached,
    this.timeout = const Duration(seconds: 30),
  });

  final Map<String, String> headers;
  final String? Function() cookieHeader;

  /// 图片缓存里已经有的直接拷过来。
  final Future<File?> Function(String url)? cached;
  final Duration timeout;
  late final HttpClient _client = HttpClient()..connectionTimeout = timeout;

  static bool sendsCookieTo(Uri url) =>
      url.scheme == 'https' &&
      (url.host == 'chiphell.com' || url.host.endsWith('.chiphell.com'));

  @override
  Future<void> download(String url, File target) async {
    final hit = await cached?.call(url);
    if (hit != null) {
      try {
        await hit.copy(target.path);
        return;
      } on FileSystemException {
        // 刚好被缓存淘汰,走网络。
      }
    }
    var uri = Uri.parse(url);
    for (var hop = 0; hop < 5; hop++) {
      final request = await _client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      for (final header in headers.entries) {
        request.headers.set(header.key, header.value);
      }
      final cookie = sendsCookieTo(uri) ? cookieHeader() : null;
      if (cookie != null) request.headers.set(HttpHeaders.cookieHeader, cookie);
      final response = await request.close().timeout(timeout);
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (response.isRedirect && location != null) {
        await response.drain<void>().timeout(timeout);
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode != HttpStatus.ok ||
          response.headers.contentType?.primaryType == 'text') {
        await response.drain<void>().timeout(timeout);
        throw HttpException('status ${response.statusCode}');
      }
      await response.timeout(timeout).pipe(target.openWrite());
      return;
    }
    throw const HttpException('too many redirects');
  }
}

/// 按文件头认格式。
Future<String> museumImageExtension(File file) async {
  final bytes = await _prefix(file, 12);
  if (bytes.length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8) return 'jpg';
  if (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50) return 'png';
  if (bytes.length >= 4 && bytes[0] == 0x47 && bytes[1] == 0x49) return 'gif';
  if (bytes.length >= 12 && bytes[0] == 0x52 && bytes[8] == 0x57) {
    return 'webp';
  }
  return 'img';
}

Future<ImageDimensions?> museumImageSize(File file) async {
  try {
    return readImageDimensions(await _prefix(file, 256 * 1024));
  } on FileSystemException {
    return null;
  }
}

Future<Uint8List> _prefix(File file, int length) async {
  final handle = await file.open();
  try {
    return await handle.read(length);
  } finally {
    await handle.close();
  }
}
