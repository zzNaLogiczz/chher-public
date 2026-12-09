import 'dart:async';
import 'dart:convert';

import 'package:chh_app/network/webview_trust.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试用的自签 EC 证书（DER），只用来让回调里带上一张能解析的叶子证书。
const _leafDerBase64 =
    'MIICGjCCAcACCQCdFPsZZXDC2jAKBggqhkjOPQQDAjAbMRkwFwYDVQQDDBB3d3cuY2hpcGhlbGwuY29tMB4XDTI2MTIwODA5MzYzMFoXDTM2MTIwNTA5MzYzMFowGzEZMBcGA1UEAwwQd3d3LmNoaXBoZWxsLmNvbTCCAUswggEDBgcqhkjOPQIBMIH3AgEBMCwGByqGSM49AQECIQD/////AAAAAQAAAAAAAAAAAAAAAP///////////////zBbBCD/////AAAAAQAAAAAAAAAAAAAAAP///////////////AQgWsY12Ko6k+ez671VdpiGvGUdBrDMU7D2O848PifSYEsDFQDEnTYIhucEk2pmeOETnSa3gZ9+kARBBGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfUCIQD/////AAAAAP//////////vOb6racXnoTzucrC/GMlUQIBAQNCAAQ6ThGK3ejgTHUlFeC37r2j56qX6qFV4WJo6tUx6bXmuLZgxH646GvtBzWo5+ywHz9azrNKpkx0eUAsHa2jzZ45MAoGCCqGSM49BAMCA0gAMEUCIQCcajyybDkOc1KytUvbawvMEkOBz5NTjf/ehUKSLauJ6QIgSmmXam+HU2R0K4HNku9ade8UYCbbFv2oBukHN03u12Y=';

class _FakeController implements InAppWebViewController {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  const proceed = ServerTrustAuthResponseAction.PROCEED;
  const cancel = ServerTrustAuthResponseAction.CANCEL;
  const leaf = [1, 2, 3];

  Future<ServerTrustAuthResponseAction?> evaluate(
    WebViewTrustVerifier verifier, {
    String host = 'www.chiphell.com',
    String? protocol = 'https',
    int? port = 443,
    bool isAndroid = true,
    int? error = 3,
    List<int>? der = leaf,
  }) => verifier.evaluate(
    host: host,
    protocol: protocol,
    port: port,
    isAndroid: isAndroid,
    sslErrorCode: error,
    leafDer: der,
  );

  /// iOS 的回调：系统不信任时错误码是 5（recoverableTrustFailure）。
  Future<ServerTrustAuthResponseAction?> ios(
    WebViewTrustVerifier verifier, {
    String host = 'www.chiphell.com',
    String? protocol = 'https',
    int? port = 443,
    int? error = 5,
    List<int>? der = leaf,
  }) => evaluate(
    verifier,
    host: host,
    protocol: protocol,
    port: port,
    isAndroid: false,
    error: error,
    der: der,
  );

  group('Android', () {
    test('仅三个指定主机的 HTTPS 缺根错误可进入核验', () async {
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) async {
          calls++;
          return leaf;
        },
      );
      for (final host in [
        'example.com',
        'www.chiphell.com.evil',
        'other.chiphell.com',
        '',
      ]) {
        expect(await evaluate(verifier, host: host), cancel);
      }
      expect(await evaluate(verifier, protocol: 'http'), cancel);
      expect(await evaluate(verifier, protocol: null), cancel);
      expect(await evaluate(verifier, port: 8443), cancel);
      for (final error in [null, 0, 1, 2, 4, 5]) {
        expect(await evaluate(verifier, error: error), cancel);
      }
      expect(await evaluate(verifier, der: null), cancel);
      expect(await evaluate(verifier, der: []), cancel);
      expect(calls, 0);
      for (final host in [
        'www.chiphell.com',
        'chiphell.com',
        'static.chiphell.com',
      ]) {
        expect(await evaluate(verifier, host: host, port: null), proceed);
      }
      expect(calls, 3);
    });

    test('验证失败、异常和 DER 不同均拒绝，失败不缓存', () async {
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) async {
          calls++;
          if (calls == 1) return null;
          if (calls == 2) throw StateError('CERTIFICATE_VERIFY_FAILED');
          if (calls == 3) return [1, 2, 4];
          return leaf;
        },
      );
      for (var i = 0; i < 3; i++) {
        expect(await evaluate(verifier), cancel);
      }
      expect(await evaluate(verifier), proceed);
      expect(calls, 4);
      expect(await evaluate(verifier), proceed);
      expect(calls, 4);
    });

    test('缓存按主机和叶子 DER 隔离，命中后仍检查全部规则', () async {
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) async {
          calls++;
          return leaf;
        },
      );
      expect(await evaluate(verifier), proceed);
      expect(await evaluate(verifier), proceed);
      expect(calls, 1);
      expect(await evaluate(verifier, error: 1), cancel);
      expect(await evaluate(verifier, protocol: 'http'), cancel);
      expect(await evaluate(verifier, host: 'chiphell.com'), proceed);
      expect(calls, 2);
      expect(await evaluate(verifier, der: [1, 2, 4]), cancel);
      expect(calls, 3);
    });
  });

  group('iOS', () {
    test('系统信任的连接交给系统，不做核验', () async {
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) async {
          calls++;
          return leaf;
        },
      );
      expect(await ios(verifier, error: null), isNull);
      expect(await ios(verifier, error: 4), isNull);
      expect(calls, 0);
    });

    test('系统不信任时，三个指定主机的 HTTPS 核验一致才放行，其余交给系统', () async {
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) async {
          calls++;
          return leaf;
        },
      );
      for (final host in [
        'example.com',
        'www.chiphell.com.evil',
        'other.chiphell.com',
        '',
      ]) {
        expect(await ios(verifier, host: host), isNull);
      }
      expect(await ios(verifier, protocol: 'http'), isNull);
      expect(await ios(verifier, protocol: null), isNull);
      expect(await ios(verifier, port: 8443), isNull);
      for (final error in [0, 1, 3, 6, 7]) {
        expect(await ios(verifier, error: error), isNull);
      }
      expect(await ios(verifier, der: null), isNull);
      expect(await ios(verifier, der: []), isNull);
      expect(calls, 0);
      for (final host in chiphellTrustHosts) {
        expect(await ios(verifier, host: host, port: null), proceed);
      }
      expect(calls, 3);
    });

    test('核验失败、异常和 DER 不同都交给系统而不是拒绝，失败不缓存', () async {
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) async {
          calls++;
          if (calls == 1) return null;
          if (calls == 2) throw StateError('CERTIFICATE_VERIFY_FAILED');
          if (calls == 3) return [1, 2, 4];
          return leaf;
        },
      );
      for (var i = 0; i < 3; i++) {
        expect(await ios(verifier), isNull);
      }
      expect(await ios(verifier), proceed);
      expect(await ios(verifier), proceed);
      expect(calls, 4);
    });

    test('核验卡住时限时放弃：iOS 交给系统，Android 拒绝', () async {
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) => Completer<List<int>?>().future,
        verifyTimeout: const Duration(milliseconds: 20),
      );
      expect(await ios(verifier), isNull);
      expect(await evaluate(verifier), cancel);
    });

    test('同一张证书的并发连接只握手一次', () async {
      final gate = Completer<List<int>?>();
      var calls = 0;
      final verifier = WebViewTrustVerifier(
        verifyPeer: (_) {
          calls++;
          return gate.future;
        },
      );
      final first = ios(verifier);
      final second = ios(verifier);
      gate.complete(leaf);
      expect(await first, proceed);
      expect(await second, proceed);
      expect(calls, 1);
    });
  });

  test('主机名单可替换，替换后只认新名单', () async {
    final verifier = WebViewTrustVerifier(
      hosts: {'probe.test'},
      verifyPeer: (_) async => leaf,
    );
    expect(await ios(verifier, host: 'probe.test'), proceed);
    expect(await ios(verifier), isNull);
    expect(await evaluate(verifier, host: 'probe.test'), proceed);
    expect(await evaluate(verifier), cancel);
  });

  group('回调', () {
    final leafDer = base64Decode(_leafDerBase64);

    URLAuthenticationChallenge challenge({
      required int error,
      bool withLeaf = true,
    }) => URLAuthenticationChallenge(
      protectionSpace: URLProtectionSpace(
        host: 'www.chiphell.com',
        protocol: 'https',
        port: 443,
        sslError: SslError(code: SslErrorType.fromNativeValue(error)),
        sslCertificate: withLeaf
            ? SslCertificate(
                x509Certificate: X509Certificate.fromDerData(der: leafDer),
              )
            : null,
      ),
    );

    WebViewTrustVerifier peerReturns(List<int>? der) =>
        WebViewTrustVerifier(verifyPeer: (_) async => der);

    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('iOS 系统信任的连接返回 null，不报告', () async {
      final reasons = <String>[];
      final response = await handleServerTrustChallenge(
        challenge(error: 4),
        onResult: reasons.add,
        verifier: peerReturns(leafDer),
        isAndroid: false,
      );
      expect(response, isNull);
      expect(reasons, isEmpty);
    });

    test('iOS 系统不信任、核验一致时放行并报告', () async {
      final reasons = <String>[];
      final response = await handleServerTrustChallenge(
        challenge(error: 5),
        onResult: reasons.add,
        verifier: peerReturns(leafDer),
        isAndroid: false,
      );
      expect(response?.action, proceed);
      expect(reasons.single, contains('放行'));
    });

    test('iOS 系统不信任、核验不一致时交给系统并报告', () async {
      final reasons = <String>[];
      final response = await handleServerTrustChallenge(
        challenge(error: 5),
        onResult: reasons.add,
        verifier: peerReturns([9]),
        isAndroid: false,
      );
      expect(response, isNull);
      expect(reasons.single, contains('交给系统'));
    });

    test('Android 证书出错时照旧回明确决定', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final reasons = <String>[];
      final response = await handleServerTrustChallenge(
        challenge(error: 3, withLeaf: false),
        onResult: reasons.add,
        verifier: peerReturns(leafDer),
        isAndroid: true,
      );
      expect(response?.action, cancel);
      expect(reasons.single, contains('www.chiphell.com'));
    });

    test('serverTrustHandler 在 iOS 上也挂回调，走同一套规则', () async {
      final handler = serverTrustHandler(
        verifier: peerReturns(leafDer),
        isAndroid: false,
      );
      expect(
        (await handler(_FakeController(), challenge(error: 5)))?.action,
        proceed,
      );
      expect(await handler(_FakeController(), challenge(error: 4)), isNull);
    });
  });
}
