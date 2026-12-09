import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 重新加载 WebView 的当前页；还没打开过任何页面时改为重新打开 [start]。
///
/// iOS 上第一次加载就失败的 WebView 没有当前页（地址为空或 about:blank），
/// 这时 reload() 什么也不做，页面会一直停在空白的加载状态。
Future<void> reloadOrReopen(
  InAppWebViewController controller,
  WebUri start,
) async {
  final current = await controller.getUrl();
  if (current == null || current.isScheme('about')) {
    await controller.loadUrl(urlRequest: URLRequest(url: start));
  } else {
    await controller.reload();
  }
}
