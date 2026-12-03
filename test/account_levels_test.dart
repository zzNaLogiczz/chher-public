import 'dart:async';
import 'dart:io';

import 'package:chh_app/core/accounts.dart';
import 'package:chh_app/data/account_levels.dart';
import 'package:chh_app/data/me_profile_cache.dart';
import 'package:chh_app/data/space_repository.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/parser/header_parser.dart';
import 'package:chh_app/parser/space_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _profileHtml(String uid, String group, int gid, int credits) =>
    '''
<div class="u_profile">
  <h2 class="mbn">测试账号<span class="xw0">(UID: $uid)</span></h2>
  <div><h2>活跃概况</h2><ul><li><em>用户组</em>
    <a href="home.php?mod=spacecp&amp;ac=usergroup&amp;gid=$gid">$group</a>
  </li></ul></div>
  <ul id="psts"><li><em>积分</em> $credits</li></ul>
</div>''';

class _ProfileTransport extends ChhFetcher {
  final urls = <Uri>[];
  final response = Completer<String>();

  @override
  String get name => 'fake-profile';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    urls.add(url);
    return ChhResponse(200, await response.future);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'two account levels persist independently and AccountStore removes one',
    () async {
      final dir = await Directory.systemTemp.createTemp('account-levels-test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/levels.json');
      String? active = '101';
      AccountLevels makeLevels() => AccountLevels(
        isActive: (uid) => active == uid,
        fetchProfile: (_) async => throw StateError('unexpected fetch'),
      );
      final levels = makeLevels();
      await levels.attach(file);
      final me = MeProfileCache(accountLevels: levels)..select('101');
      me.put(parseUserProfile(_profileHtml('999', '错页', 51, 1), uid: '101'));
      expect(levels.forUser('101'), isNull);
      me.put(parseUserProfile(_profileHtml('101', '低等级', 59, -5), uid: '101'));
      active = '202';
      me.select('202');
      me.put(
        parseUserProfile(_profileHtml('202', '高等级', 48, 20000), uid: '202'),
      );
      active = null;
      me.put(parseUserProfile(_profileHtml('202', '游客写入', 40, 1), uid: '202'));
      await levels.flush();

      final restored = makeLevels();
      await restored.attach(file);
      expect(restored.forUser('101')?.gid, 59);
      expect(restored.forUser('101')?.credits, -5);
      expect(
        restored.forUser('101')?.updatedAt.millisecondsSinceEpoch,
        levels.forUser('101')?.updatedAt.millisecondsSinceEpoch,
      );
      expect(restored.forUser('202')?.gid, 48);
      expect(restored.forUser('202')?.name, '高等级');

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('chh/accounts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'remove');
        expect(call.arguments, {'uid': '101'});
        return {'accounts': [], 'currentUid': null, 'max': 5};
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final accounts = AccountStore(onRemoved: restored.remove);
      addTearDown(accounts.dispose);
      expect(await accounts.remove('101'), isTrue);
      expect(restored.forUser('101'), isNull);
      final reloaded = makeLevels();
      await reloaded.attach(file);
      expect(reloaded.forUser('101'), isNull);
      expect(reloaded.forUser('202')?.gid, 48);
    },
  );

  test(
    'same-page header promotion invalidates and fetches the profile once',
    () async {
      final transport = _ProfileTransport();
      final space = SpaceRepository(ChhClient(fetchers: [transport]));
      final requests = <String>[];
      final levels = AccountLevels(
        isActive: (uid) => uid == '101',
        fetchProfile: (uid) {
          requests.add(uid);
          return space.profile(uid, refresh: true);
        },
      );
      levels.put(
        parseUserProfile(_profileHtml('101', '旧等级', 40, 10), uid: '101'),
      );
      final header = parseHeaderBadges('''
<div id="um"><strong class="vwmy"><a href="space-uid-101.html">测试账号</a></strong>
<a href="home.php?mod=spacecp&amp;ac=usergroup">用户组: 新等级</a></div>''')!;
      expect(header.uid, '101');
      expect(header.group, '新等级');
      levels.observeHeader(header.uid!, header.group!);
      expect(levels.forUser('101'), isNull);
      levels.observeHeader(header.uid!, header.group!);
      final awaited = levels.load('101');
      transport.response.complete(_profileHtml('101', '新等级', 41, 20));
      expect((await awaited)?.gid, 41);
      expect(levels.forUser('101')?.credits, 20);
      expect(requests, ['101']);
      expect(transport.urls, hasLength(1));
      expect((await levels.load('101'))?.gid, 41);
      expect(transport.urls, hasLength(1));
    },
  );

  test('an in-flight lookup cannot resurrect a removed account', () async {
    final transport = _ProfileTransport();
    final space = SpaceRepository(ChhClient(fetchers: [transport]));
    final levels = AccountLevels(
      isActive: (_) => true,
      fetchProfile: (uid) => space.profile(uid, refresh: true),
    );
    final loading = levels.load('101');
    await Future<void>.delayed(Duration.zero);
    await levels.remove('101');
    transport.response.complete(_profileHtml('101', '旧等级', 40, 10));
    expect(await loading, isNull);
    expect(levels.forUser('101'), isNull);
  });
}
