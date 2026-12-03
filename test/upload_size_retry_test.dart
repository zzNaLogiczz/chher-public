import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:chh_app/data/account_levels.dart';
import 'package:chh_app/data/post_repository.dart';
import 'package:chh_app/data/space_repository.dart';
import 'package:chh_app/data/user_group_levels.dart';
import 'package:chh_app/di.dart' show loadUploadGroupPermissions;
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:flutter_test/flutter_test.dart';

const _targetBytes = 1536 * 1024;
const _secondAccountBytes = 1024 * 1024;
const _retryBytes = 512 * 1024;
const _source = 'content://original';
const _groupSize = ChhResponse(200, 'DISCUZUPLOAD|1|3|0|1||image.jpg|524288');
const _extensionSize = ChhResponse(200, 'DISCUZUPLOAD|5|0|1|524288');
const _accepted = ChhResponse(200, 'DISCUZUPLOAD|0|9|1|0');

class _Transport extends ChhFetcher {
  _Transport(
    this.responses, {
    this.formLimit = 1536,
    this.rules = '',
    this.uploadControl = true,
  });

  final List<ChhResponse> responses;
  int? formLimit;
  final String rules;
  final bool uploadControl;
  var uid = '42';
  var formRequests = 0;
  final profileRequests = <String>[];
  final groupRequests = <String>[];
  final uploadUids = <String?>[];
  final uploads = <UploadFile>[];

  @override
  String get name => 'fake';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    if (url.queryParameters['ac'] == 'usergroup') {
      final gid = url.queryParameters['gid']!;
      groupRequests.add(gid);
      return ChhResponse(
        200,
        File('test/fixtures/user_groups/gid-$gid.html').readAsStringSync(),
      );
    }
    if (url.path.startsWith('/space-uid-')) {
      profileRequests.add(url.path);
      return ChhResponse(200, '''
<div class="u_profile">
  <h2 class="mbn">测试账号<span class="xw0">(UID: $uid)</span></h2>
  <div><h2>活跃概况</h2><ul><li><em>用户组</em>
    <a href="home.php?mod=spacecp&amp;ac=usergroup&amp;gid=41">能天使</a>
  </li></ul></div>
</div>''');
    }
    formRequests++;
    return ChhResponse(200, '''
<form id="postform" action="forum.php?mod=post&amp;replysubmit=yes">
  <input name="formhash" value="fresh" type="hidden">
  ${uploadControl ? '<input name="hash" value="hash" type="hidden">' : ''}
</form>
<script>var discuz_uid = '$uid';
var imgUpload = new SWFUpload({
  ${formLimit == null ? '' : 'file_size_limit: "$formLimit",'}
  custom_settings: {$rules}
});
</script>
''');
  }

  @override
  Future<ChhResponse> postMultipart(
    Uri url,
    Map<String, String> fields,
    UploadFile file,
  ) async {
    final attempt = uploads.length;
    uploads.add(file);
    uploadUids.add(fields['uid']);
    return responses[attempt];
  }
}

class _Encoder extends ImagePlatform {
  _Encoder(this.temp);

  final Directory temp;
  final opened = <String>[];
  final pickedMax = <int>[];
  int _encoded = 0;

  @override
  Future<SourceImage> open(String uri) async {
    opened.add(uri);
    final gif = uri.endsWith('.gif');
    return SourceImage(
      handle: gif ? 2 : 1,
      width: 2048,
      height: 1152,
      format: gif ? SourceFormat.gif : SourceFormat.jpeg,
      size: gif ? _targetBytes : 2000000,
    );
  }

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) async {
    final size = switch (quality) {
      100 => _targetBytes,
      99 => _secondAccountBytes,
      98 => _retryBytes + 1,
      _ => _retryBytes - (97 - quality),
    };
    final file = await File(
      '${temp.path}/${_encoded++}.jpg',
    ).writeAsBytes(Uint8List(size));
    return EncodedImage(file.path, size);
  }

  @override
  Future<void> discard(String path) async => File(path).deleteSync();

  @override
  Future<void> close(int handle) async {}

  @override
  Future<EncodedImage> original(int handle) async {
    final file = await File(
      '${temp.path}/${_encoded++}.gif',
    ).writeAsBytes(Uint8List(_targetBytes));
    return EncodedImage(file.path, _targetBytes);
  }

  @override
  Future<List<String>> pick(int max) async {
    pickedMax.add(max);
    return [];
  }
}

class _GifPipeline extends ImagePipeline {
  _GifPipeline(_Encoder super.platform);

  @override
  Future<PreparedImage> prepare(
    String uri, {
    int? maxBytes,
    int? Function(String extension)? maxBytesForExtension,
    int? maxLongEdge,
    Set<String> allowed = const {},
    bool Function(String extension)? allowsExtension,
    bool forceJpeg = false,
  }) {
    final budget = maxBytesForExtension?.call('gif');
    expect(budget, _targetBytes);
    return _gif('capture.gif', budget!);
  }

  @override
  Future<PreparedImage> reencodeGif(
    PreparedImage image, {
    required int maxBytes,
  }) {
    expect(image.filename, 'capture.gif');
    expect(maxBytes, _retryBytes);
    return _gif('retry.gif', maxBytes);
  }

  Future<PreparedImage> _gif(String name, int bytes) async {
    final folder = (platform as _Encoder).temp;
    final file = await File(
      '${folder.path}/$name',
    ).writeAsBytes(Uint8List(bytes));
    return PreparedImage(
      path: file.path,
      size: bytes,
      filename: name,
      contentType: 'image/gif',
    );
  }
}

void main() {
  late Directory temp;
  late _Encoder encoder;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phase6-upload-test-');
    encoder = _Encoder(temp);
  });

  tearDown(() => temp.deleteSync(recursive: true));

  AttachmentController attachments(
    _Transport transport, {
    ImagePipeline? pipeline,
    Future<UserGroupPermissions?> Function(String uid)? group,
  }) {
    final repo = PostRepository(ChhClient(fetchers: [transport]));
    final controller = AttachmentController(
      currentUid: () => transport.uid,
      loadContext: () => repo.replyUploadContext(tid: 123, fid: 7),
      upload: uploaderFor(repo, currentUid: () => transport.uid),
      loadGroupPermissions: group,
      pipeline: pipeline ?? ImagePipeline(encoder),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> waitForUpload(AttachmentController controller) async {
    await controller.uploadRendition(_source, forceJpeg: false);
  }

  test('form cap and GIF threshold follow the active credential UID', () async {
    final transport = _Transport(List.filled(5, _accepted));
    final controller = attachments(
      transport,
      group: (_) async {
        fail('A complete form must not request group permissions');
      },
    );
    await waitForUpload(controller);
    await controller.uploadRendition(
      'content://original.gif',
      forceJpeg: false,
    );
    expect(transport.formRequests, 1);
    transport
      ..uid = '43'
      ..formLimit = 1024;
    await waitForUpload(controller);
    await expectLater(
      controller.uploadRendition('content://original.gif', forceJpeg: false),
      throwsA(
        isA<ImagePrepException>().having(
          (error) => error.message,
          'message',
          '动图超过 1 MB，压缩会丢掉动画，请换一张',
        ),
      ),
    );
    expect(transport.formRequests, 2);
    transport
      ..uid = '42'
      ..formLimit = 1536;
    await waitForUpload(controller);
    await controller.uploadRendition(
      'content://original.gif',
      forceJpeg: false,
    );
    expect(transport.formRequests, 3);
    expect(transport.uploadUids, ['42', '42', '43', '42', '42']);
    expect(transport.uploads.map((file) => file.bytes.length), [
      _targetBytes,
      _targetBytes,
      _secondAccountBytes,
      _targetBytes,
      _targetBytes,
    ]);
  });

  test('missing form budget loads the account and group once', () async {
    final transport = _Transport([_accepted, _accepted], formLimit: null);
    final client = ChhClient(fetchers: [transport]);
    final profiles = SpaceRepository(client);
    final accounts = AccountLevels(
      fetchProfile: (uid) => profiles.profile(uid, refresh: true),
      isActive: (uid) => uid == transport.uid,
    );
    final groups = UserGroupLevels(client);
    addTearDown(accounts.dispose);
    final controller = attachments(
      transport,
      group: (uid) =>
          loadUploadGroupPermissions(uid, accounts: accounts, groups: groups),
    );
    await waitForUpload(controller);
    await waitForUpload(controller);
    expect(transport.formRequests, 1);
    expect(transport.profileRequests, ['/space-uid-42.html']);
    expect(transport.groupRequests, ['41']);
    expect(transport.uploads.map((file) => file.bytes.length), [
      _targetBytes,
      _targetBytes,
    ]);
  });

  test(
    'missing form cap consults permissions by UID and accepts known unlimited',
    () async {
      final transport = _Transport([_accepted, _accepted], formLimit: null);
      final calls = <String>[];
      final controller = attachments(
        transport,
        group: (uid) async {
          calls.add(uid);
          return UserGroupPermissions(
            name: '测试组',
            hasAttachmentSizeInfo: true,
            maxAttachmentBytes: uid == '42' ? _secondAccountBytes : null,
          );
        },
      );
      await waitForUpload(controller);
      transport.uid = '43';
      await waitForUpload(controller);
      expect(calls, ['42', '43']);
      expect(transport.uploads.map((file) => file.bytes.length), [
        _secondAccountBytes,
        _targetBytes,
      ]);
    },
  );

  test('unknown form and group budget never prepares or uploads', () async {
    final transport = _Transport([], formLimit: null);
    final groupRequests = <String>[];
    final controller = attachments(
      transport,
      group: (uid) async {
        groupRequests.add(uid);
        return const UserGroupPermissions(name: '无尺寸字段');
      },
    );
    await expectLater(
      waitForUpload(controller),
      throwsA(
        isA<ImagePrepException>().having(
          (error) => error.message,
          'message',
          '没取到图片大小上限，请重试',
        ),
      ),
    );
    expect(groupRequests, ['42']);
    expect(encoder.opened, isEmpty);
    expect(transport.uploads, isEmpty);
  });

  test(
    'a group explicitly denied uploads explains a missing control',
    () async {
      final transport = _Transport([], uploadControl: false);
      final controller = attachments(
        transport,
        group: (uid) async {
          expect(uid, '42');
          return const UserGroupPermissions(
            name: '测试组',
            canUploadImages: false,
          );
        },
      );
      await expectLater(
        controller.pick(),
        throwsA(
          isA<ImagePrepException>().having(
            (error) => error.message,
            'message',
            '当前等级不能上传图片',
          ),
        ),
      );
      expect(encoder.pickedMax, isEmpty);
      expect(transport.formRequests, 1);
    },
  );

  test(
    'camera and album share credential, with extension and daily caps',
    () async {
      final transport = _Transport(
        [_accepted],
        formLimit: 4096,
        rules:
            "filterType: {'jpg': 524288, 'gif': 3145728}, "
            'maxSizePerDay: 2097152, maxAttachNum: 2',
      );
      final controller = attachments(transport);
      final options = await controller.cameraUploadOptions();
      expect(options.gifBytes, 2097152);
      expect(options.limit, 2);
      await controller.pick();
      await waitForUpload(controller);
      await controller.pick();
      expect(encoder.pickedMax, [2, 1]);
      expect(transport.formRequests, 1);
      expect(transport.uploads.single.bytes.length, _retryBytes);
    },
  );

  for (final (rule, message) in [
    ('maxAttachNum: -1', '今天的图片上传数量已用完'),
    ('maxSizePerDay: -1', '今天的图片上传总量已用完'),
  ]) {
    test('album shows exhausted quota from $rule', () async {
      final transport = _Transport([], rules: rule);
      final controller = attachments(transport);
      await expectLater(
        controller.pick(),
        throwsA(
          isA<ImagePrepException>().having(
            (e) => e.message,
            'message',
            message,
          ),
        ),
      );
      expect(encoder.pickedMax, isEmpty);
      expect(transport.uploads, isEmpty);
    });
  }

  test(
    'group rejection reencodes the queued source without a failed state',
    () async {
      final transport = _Transport([_groupSize, _accepted]);
      final controller = attachments(transport);
      final done = Completer<void>();
      final states = <AttachmentState>[];
      controller.addListener(() {
        if (controller.items.isEmpty) return;
        final state = controller.items.single.state;
        states.add(state);
        if (state == AttachmentState.done || state == AttachmentState.failed) {
          done.complete();
        }
      });
      controller.add([_source]);
      await done.future;
      expect(states, isNot(contains(AttachmentState.failed)));
      expect(controller.aids, ['9']);
      expect(transport.uploads.map((file) => file.bytes.length), [
        _targetBytes,
        _retryBytes,
      ]);
      expect(transport.formRequests, 1);
      expect(encoder.opened, [_source, _source]);
      expect(temp.listSync().map((file) => file.path), [
        controller.items.single.path,
      ]);
    },
  );

  test('extension rejection on a rendition retries only once', () async {
    final transport = _Transport([_extensionSize, _groupSize]);
    final controller = attachments(transport);
    await expectLater(
      controller.uploadRendition(_source, forceJpeg: true),
      throwsA(
        isA<ImagePrepException>().having(
          (e) => e.message,
          'message',
          contains('3'),
        ),
      ),
    );
    expect(transport.uploads.map((file) => file.bytes.length), [
      _targetBytes,
      _retryBytes,
    ]);
    expect(temp.listSync(), isEmpty);
  });

  test('HTTP 413 keeps the existing message and does not retry', () async {
    final transport = _Transport([const ChhResponse(413, 'Invalid Request')]);
    await expectLater(
      waitForUpload(attachments(transport)),
      throwsA(
        isA<ImagePrepException>().having(
          (e) => e.message,
          'message',
          '图片超过站点允许的大小',
        ),
      ),
    );
    expect(transport.uploads.single.bytes.length, _targetBytes);
    expect(transport.formRequests, 1);
    expect(encoder.opened, [_source]);
  });

  test('a daily quota rejection never retries', () async {
    final transport = _Transport([
      const ChhResponse(200, 'DISCUZUPLOAD|1|11|0|1||image.jpg|perday|524288'),
    ]);
    await expectLater(
      waitForUpload(attachments(transport)),
      throwsA(isA<ImagePrepException>()),
    );
    expect(transport.uploads.single.bytes.length, _targetBytes);
    expect(encoder.opened, [_source]);
  });

  test(
    'a rejected camera GIF is resent as an animation at the response cap',
    () async {
      final transport = _Transport([_groupSize, _accepted]);
      final controller = attachments(
        transport,
        pipeline: _GifPipeline(encoder),
      );
      await waitForUpload(controller);
      expect(
        transport.uploads.map((file) => (file.contentType, file.bytes.length)),
        [('image/gif', _targetBytes), ('image/gif', _retryBytes)],
      );
    },
  );
}
