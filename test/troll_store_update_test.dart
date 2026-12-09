import 'dart:convert';
import 'dart:io';

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/update/troll_store_update_platform.dart';
import 'package:chh_app/update/update_client.dart';
import 'package:chh_app/update/update_controller.dart';
import 'package:chh_app/update/update_store.dart';
import 'package:chh_app/widgets/update_sheet.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _endpoint = 'https://updates.example.invalid';
const _sha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _ipa = '$_endpoint/chhers-90.1.0.ipa?token=x%2By&expires=2000';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('chh/update');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late bool canLaunch;
  late bool managed;
  late bool acceptsLaunch;
  late List<MethodCall> nativeCalls;
  late List<Uri> launched;
  late List<Uri> requests;
  late _MemoryStore store;

  setUp(() {
    canLaunch = true;
    managed = true;
    acceptsLaunch = true;
    nativeCalls = [];
    launched = [];
    requests = [];
    store = _MemoryStore();
    messenger.setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call);
      return switch (call.method) {
        'isTrollStoreManaged' => managed,
        'appInfo' => {
          'packageName': 'com.chhreader.chhApp.preview',
          'versionName': '90.0.99',
          'versionCode': 900099,
          'abi': 'arm64',
          'filesDir': '/unused',
          'cacheDir': '/unused',
        },
        'verifySignature' => true,
        _ => throw StateError('Unexpected native call ${call.method}'),
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  UpdateController controller({
    int latest = 900100,
    String versionName = '90.1.0',
    String? ipa = _ipa,
    int? releaseCode,
    List<String>? ipas,
    bool Function(int call)? failRelease,
  }) {
    var releaseCalls = 0;
    final platform = TrollStoreUpdatePlatform(
      canLaunch: (uri) async {
        expect(uri.toString(), 'apple-magnifier://install');
        return canLaunch;
      },
      launch: (uri) async {
        launched.add(uri);
        return acceptsLaunch;
      },
    );
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options.uri);
          var served = ipa;
          if (options.uri.path == '/v1/releases/$latest') {
            final call = releaseCalls++;
            if (failRelease?.call(call) ?? false) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            if (ipas != null) {
              served = call < ipas.length ? ipas[call] : ipas.last;
            }
          }
          final payload = switch (options.uri.path) {
            '/v1/check' => {
              'type': 'check',
              'issuedAt': 1000,
              'versionCode': 900099,
              'update': true,
              'force': false,
              'latest': {'versionCode': latest, 'versionName': versionName},
            },
            final path when path == '/v1/releases/$latest' => {
              'type': 'release',
              'versionCode': releaseCode ?? latest,
              'versionName': versionName,
              'notes': '更新说明',
              'ipa_url': ?served,
              if (served != null) 'ipa_sha256': _sha,
              'file': {
                'abi': 'arm64-v8a',
                'size': 1048576,
                'sha256': _sha,
                'path': '/v1/download/$latest/arm64-v8a',
                'expiresAt': 2000,
              },
            },
            _ => throw StateError(
              'Unexpected HTTP request ${options.uri.path}',
            ),
          };
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode({
                'kid': 'k1',
                'payload': base64Encode(utf8.encode(jsonEncode(payload))),
                'sig': base64Encode([1]),
              }),
            ),
          );
        },
      ),
    );
    final result = UpdateController(
      platform: platform,
      client: UpdateClient(platform: platform, dio: dio),
      injectedEndpoints: const [_endpoint],
      storeFor: (_) => store,
    );
    addTearDown(result.dispose);
    return result;
  }

  test(
    'compares integer build numbers and hands off a nested IPA URL once',
    () async {
      final c = controller();
      final phases = <UpdatePhase>[];
      c.addListener(() => phases.add(c.phase));
      final installed = 90 * 10000 + 99;
      final offered = 90 * 10000 + 1 * 100;

      await c.checkManually();
      expect(c.identity?.versionName, '90.0.99');
      expect(c.identity?.versionCode, installed);
      expect(c.release?.versionName, '90.1.0');
      expect(c.release?.versionCode, offered);
      expect(requests.first.queryParameters, containsPair('vc', '$installed'));
      expect(
        requests.every((uri) => uri.queryParameters['abi'] == 'arm64'),
        isTrue,
      );
      expect(c.phase, UpdatePhase.available);
      expect(c.hasUpdate, isTrue);
      expect(store.state.knownLatestVersionCode, offered);

      await Future.wait([c.install(), c.install()]);
      expect(c.phase, UpdatePhase.handedOff);
      expect(c.busy, isFalse);
      expect(phases, [
        UpdatePhase.idle,
        UpdatePhase.checking,
        UpdatePhase.available,
        UpdatePhase.handedOff,
      ]);
      expect(launched.single.scheme, 'apple-magnifier');
      expect(launched.single.host, 'install');
      expect(launched.single.queryParameters, {'url': _ipa});
      // 交给 TrollStore 前重新取一次版本信息，换一条新的签名链接
      expect(requests.map((uri) => uri.path), [
        '/v1/check',
        '/v1/releases/$offered',
        '/v1/releases/$offered',
      ]);
      expect(nativeCalls.map((call) => call.method), [
        'isTrollStoreManaged',
        'appInfo',
        'verifySignature',
        'verifySignature',
        'verifySignature',
      ]);
    },
  );

  for (final (code, name) in [(900098, '90.0.98'), (900099, '90.0.99')]) {
    test('does not offer the same or an older build ($name)', () async {
      final c = controller(latest: code, versionName: name);
      await c.checkManually();
      expect(c.phase, UpdatePhase.upToDate);
      expect(c.hasUpdate, isFalse);
      expect(requests.single.path, '/v1/check');
    });
  }

  test('a newer release without an IPA clears the saved update dot', () async {
    store.state = store.state.copyWith(knownLatestVersionCode: 900100);
    final c = controller(ipa: null);
    await c.takeJustUpdated();
    expect(c.hasUpdate, isTrue);
    expect(await c.checkOnLaunch(), isFalse);
    expect(c.phase, UpdatePhase.upToDate);
    expect(c.release, isNull);
    expect(c.hasUpdate, isFalse);
    expect(store.state.knownLatestVersionCode, 0);
    expect(launched, isEmpty);
  });

  test('never offers a release with a different build number', () async {
    final c = controller(releaseCode: 900099);
    await c.checkManually();
    expect(c.phase, UpdatePhase.upToDate);
    expect(c.hasUpdate, isFalse);
  });

  test('failed launch remains retryable without downloading', () async {
    acceptsLaunch = false;
    final c = controller();
    await c.checkManually();
    await c.install();
    expect(c.phase, UpdatePhase.failed);
    expect(c.failure, UpdateFailure.install);
    acceptsLaunch = true;
    await c.retry();
    expect(c.phase, UpdatePhase.handedOff);
    expect(launched, hasLength(2));
    expect(requests.map((uri) => uri.path), [
      '/v1/check',
      '/v1/releases/900100',
      '/v1/releases/900100',
      '/v1/releases/900100',
    ]);
  });

  test('hands TrollStore a freshly signed link', () async {
    const stale = '$_endpoint/v1/download/900100/arm64?e=1000&s=old';
    const fresh = '$_endpoint/v1/download/900100/arm64?e=4600&s=new';
    final c = controller(ipas: const [stale, fresh]);
    await c.checkManually();
    expect('${c.release?.ipaUrl}', stale);
    await c.install();
    expect(c.phase, UpdatePhase.handedOff);
    expect(launched.single.queryParameters, {'url': fresh});
    expect('${c.release?.ipaUrl}', fresh);
  });

  test('a failed link refresh launches nothing and stays retryable', () async {
    final c = controller(failRelease: (call) => call == 1);
    await c.checkManually();
    await c.install();
    expect(c.phase, UpdatePhase.failed);
    expect(c.failure, UpdateFailure.network);
    expect(launched, isEmpty);
    await c.retry();
    expect(c.phase, UpdatePhase.handedOff);
    expect(launched.single.queryParameters, {'url': _ipa});
  });

  for (final reachable in [false, true]) {
    testWidgets(
      reachable
          ? 'Magnifier alone keeps updates hidden'
          : 'no URL handler keeps updates hidden',
      (tester) async {
        canLaunch = reachable;
        managed = false;
        final c = controller();
        await tester.runAsync(() async {
          expect(await c.checkOnLaunch(), isFalse);
          await c.checkManually();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: UpdateCheckLink(controller: c)),
          ),
        );
        expect(find.byKey(const ValueKey('update-check-link')), findsNothing);
        expect(c.available, isFalse);
        expect(c.hasUpdate, isFalse);
        expect(c.phase, UpdatePhase.idle);
        expect(requests, isEmpty);
        expect(launched, isEmpty);
      },
    );
  }

  testWidgets('update entry opens the sheet and displays the handoff', (
    tester,
  ) async {
    final c = controller();
    await c.takeJustUpdated();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(body: UpdateCheckLink(controller: c)),
      ),
    );
    expect(find.text('检查更新'), findsOneWidget);
    await tester.runAsync(c.checkManually);
    await tester.pump();
    await tester.tap(find.text('有新版本'));
    await tester.pumpAndSettle();
    expect(find.text('90.1.0'), findsOneWidget);
    expect(find.textContaining('1.0 MB'), findsNothing);
    expect(find.textContaining(_sha), findsOneWidget);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(c.phase, UpdatePhase.handedOff);
    expect(find.text('将在 TrollStore 中安装'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}

class _MemoryStore extends UpdateStore {
  _MemoryStore() : super(File('/unused'));

  UpdateState state = const UpdateState(installId: 'test-install');

  @override
  Future<UpdateState> load() async => state;

  @override
  Future<void> save(UpdateState next) async => state = next;
}
