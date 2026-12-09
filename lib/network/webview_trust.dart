import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'trusted_roots.dart';

/// 独立握手保留系统根、证书链及主机名校验，不发送 HTTP 请求。
Future<Uint8List?> verifyServerLeaf(String host) async {
  final socket = await io.SecureSocket.connect(
    host,
    443,
    context: buildTrustContext(),
    timeout: const Duration(seconds: 15),
  );
  try {
    return socket.peerCertificate?.der;
  } finally {
    socket.destroy();
  }
}

/// 证书链可以用内置根证书兜底核验的主机。
const chiphellTrustHosts = {
  'www.chiphell.com',
  'chiphell.com',
  'static.chiphell.com',
};

/// 回调里表示"系统不信任这条证书链"的错误码：Android 是 SSL_UNTRUSTED，
/// iOS 是 SecTrustResultType.recoverableTrustFailure。
const _androidUntrusted = 3;
const _iosUntrusted = 5;

/// iOS 的 SecTrustResultType.unspecified：系统信任这条证书链。
const _iosTrusted = 4;

class WebViewTrustVerifier {
  WebViewTrustVerifier({
    Future<List<int>?> Function(String host)? verifyPeer,
    this._hosts = chiphellTrustHosts,
    this._port = 443,
    this._verifyTimeout = const Duration(seconds: 20),
  }) : _verifyPeer = verifyPeer ?? verifyServerLeaf;

  final Future<List<int>?> Function(String host) _verifyPeer;
  final Set<String> _hosts;

  /// 只核验这个端口；换端口只给测试和模拟器探针用。
  final int _port;

  /// 连接超时只管 TCP 建连，不管 TLS 握手；握手卡住时 WebView 也会一直等，必须整体限时。
  final Duration _verifyTimeout;
  final _verified = <(String, String)>{};
  final _pending = <(String, String), Future<bool>>{};

  /// 规则与网络分离：系统因缺根不信任、且内置根核验拿到同一张叶子证书才放行。
  ///
  /// 旧 Android 和 iOS 17.4 以前的系统都没有 chiphell 用的 Sectigo E46 根。
  /// Android 只在证书出错时回调，不放行就拒绝。iOS 每建一条 HTTPS 连接都回调，
  /// 系统信任的连接也在其中，所以 iOS 不放行时返回 null，交给系统默认校验：
  /// 回拒绝会变成 -999 取消，页面收不到证书错误，一直转圈。
  Future<ServerTrustAuthResponseAction?> evaluate({
    required String host,
    required String? protocol,
    required int? port,
    required bool isAndroid,
    required int? sslErrorCode,
    required List<int>? leafDer,
  }) async {
    final refuse = isAndroid ? ServerTrustAuthResponseAction.CANCEL : null;
    if (!_hosts.contains(host) ||
        protocol != 'https' ||
        (port != null && port != _port) ||
        sslErrorCode != (isAndroid ? _androidUntrusted : _iosUntrusted) ||
        leafDer == null ||
        leafDer.isEmpty) {
      return refuse;
    }
    // 在异步握手前固定字节，避免调用方变更影响缓存与比较。
    final expected = Uint8List.fromList(leafDer);
    final key = (host, base64Encode(expected));
    if (_verified.contains(key)) return ServerTrustAuthResponseAction.PROCEED;
    // 同一主机的并发连接共用一次握手；失败不缓存，下次重新核验。
    // 收尾回调必须不返回值：返回 remove 拿到的 Future 就是在等它自己，永远不会完成。
    final ok = await (_pending[key] ??= _verify(key, expected).whenComplete(() {
      _pending.remove(key);
    }));
    return ok ? ServerTrustAuthResponseAction.PROCEED : refuse;
  }

  Future<bool> _verify((String, String) key, Uint8List expected) async {
    try {
      final peer = await _verifyPeer(key.$1).timeout(_verifyTimeout);
      if (peer != null && listEquals(expected, peer)) {
        _verified.add(key);
        return true;
      }
    } catch (_) {
      // 任何握手或证书错误均不放行。
    }
    return false;
  }
}

final _webViewTrustVerifier = WebViewTrustVerifier();

/// 返回 null 表示交给系统默认校验。
///
/// [onResult] 只报值得排查的决定：Android 的每次回调（都是证书出错），
/// iOS 上系统不信任的连接。iOS 上系统信任的连接很多，不报。
Future<ServerTrustAuthResponse?> handleServerTrustChallenge(
  URLAuthenticationChallenge challenge, {
  void Function(String reason)? onResult,
  WebViewTrustVerifier? verifier,
  bool? isAndroid,
}) async {
  final space = challenge.protectionSpace;
  final android = isAndroid ?? io.Platform.isAndroid;
  final code = space.sslError?.code?.toNativeValue();
  final action = await (verifier ?? _webViewTrustVerifier).evaluate(
    host: space.host,
    protocol: space.protocol,
    port: space.port,
    isAndroid: android,
    sslErrorCode: code,
    leafDer: space.sslCertificate?.x509Certificate?.encoded,
  );
  if (android) {
    onResult?.call('SSL $action: ${space.host}');
  } else if (code != null && code != _iosTrusted) {
    onResult?.call(
      action == ServerTrustAuthResponseAction.PROCEED
          ? 'SSL ${space.host} 系统不信任，内置根证书核验通过，放行'
          : 'SSL ${space.host} 系统不信任（$code），交给系统处理',
    );
  }
  return action == null ? null : ServerTrustAuthResponse(action: action);
}

typedef ServerTrustHandler =
    Future<ServerTrustAuthResponse?> Function(
      InAppWebViewController controller,
      URLAuthenticationChallenge challenge,
    );

/// WebView 的证书回调，两个平台都接管，规则见 [WebViewTrustVerifier]。
///
/// [verifier] 和 [isAndroid] 留给测试和真机探针替换。
ServerTrustHandler serverTrustHandler({
  void Function(String reason)? onResult,
  WebViewTrustVerifier? verifier,
  bool? isAndroid,
}) =>
    (_, challenge) => handleServerTrustChallenge(
      challenge,
      onResult: onResult,
      verifier: verifier,
      isAndroid: isAndroid,
    );
