import 'dart:async';

import 'package:chh_app/attachments/attachment_controller.dart';
import 'package:chh_app/attachments/image_pipeline.dart';
import 'package:chh_app/attachments/image_platform.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter_test/flutter_test.dart';

class _Platform implements ImagePlatform {
  _Platform({this.onOpen, this.encodedPath});

  final void Function(int)? onOpen;
  final String? encodedPath;
  final discarded = <String>[];
  var opened = 0;

  @override
  Future<List<String>> pick(int max) async => ['picked://a', 'picked://b'];

  @override
  Future<SourceImage> open(String uri) async {
    opened++;
    onOpen?.call(opened);
    return const SourceImage(
      handle: 1,
      width: 800,
      height: 600,
      format: SourceFormat.jpeg,
      size: 1000,
    );
  }

  @override
  Future<EncodedImage> encode(
    int handle, {
    required int maxSide,
    required int quality,
    bool png = false,
  }) async => EncodedImage(encodedPath ?? 'file-$opened', 1000);

  @override
  Future<EncodedImage> original(int handle) async =>
      EncodedImage('file-$opened', 1000);

  @override
  Future<void> close(int handle) async {}

  @override
  Future<void> discard(String path) async => discarded.add(path);
}

const _context = UploadContext(uid: '42', hash: 'h', maxBytes: 1024 * 1024);

void main() {
  test('逐张上传,附件编号按选择顺序', () async {
    final order = <String>[];
    var inFlight = 0;
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => _context,
      pipeline: ImagePipeline(_Platform()),
      upload: (context, image) async {
        inFlight++;
        expect(inFlight, 1);
        order.add(image.path);
        await Future<void>.delayed(Duration.zero);
        inFlight--;
        return UploadSucceeded('${order.length}0');
      },
    );
    await controller.pick();
    expect(controller.busy, isTrue);
    await pumpEventQueue();
    expect(controller.busy, isFalse);
    expect(controller.aids, ['10', '20']);
    expect(order, ['file-1', 'file-2']);
  });

  test('失败可以重试,重试时复用已压缩的文件', () async {
    final platform = _Platform();
    var attempts = 0;
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => _context,
      pipeline: ImagePipeline(platform),
      upload: (context, image) async => ++attempts == 1
          ? const UploadFailed('图片上传失败（站点返回 9）')
          : const UploadSucceeded('7'),
    );
    controller.add(['content://x']);
    await pumpEventQueue();
    final item = controller.items.single;
    expect(item.state, AttachmentState.failed);
    expect(item.error, '图片上传失败（站点返回 9）');
    expect(controller.hasFailed, isTrue);

    controller.retry(item.id);
    await pumpEventQueue();
    expect(controller.aids, ['7']);
    expect(platform.opened, 1);
  });

  test('拼图接管等待中的原图，切回逐张后继续原上传队列', () async {
    final context = Completer<UploadContext?>();
    final platform = _Platform();
    var uploads = 0;
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () => context.future,
      pipeline: ImagePipeline(platform),
      upload: (_, _) async => UploadSucceeded('${++uploads}'),
    );
    addTearDown(controller.dispose);
    controller.add(['picked://a', 'picked://b']);
    controller.deferSources({0, 1});
    context.complete(_context);
    await pumpEventQueue();
    expect(controller.busy, isFalse);
    expect(controller.aids, isEmpty);
    expect(platform.opened, 0);

    controller.deferSources({});
    await pumpEventQueue();
    expect(controller.aids, ['1', '2']);
  });

  test('上传途中移除:结果不再计入,文件删掉', () async {
    final platform = _Platform();
    final gate = Completer<UploadOutcome>();
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => _context,
      pipeline: ImagePipeline(platform),
      upload: (context, image) => gate.future,
    );
    controller.add(['content://x']);
    await pumpEventQueue();
    final item = controller.items.single;
    expect(item.state, AttachmentState.uploading);
    controller.remove(item.id);
    gate.complete(const UploadSucceeded('1'));
    await pumpEventQueue();
    expect(controller.items, isEmpty);
    expect(controller.aids, isEmpty);
    expect(platform.discarded, ['file-1']);
  });

  test('拿不到上传参数时每张图都标失败,说明原因', () async {
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => null,
      pipeline: ImagePipeline(_Platform()),
      upload: (context, image) async => const UploadSucceeded('1'),
    );
    controller.add(['content://x']);
    await pumpEventQueue();
    expect(controller.items.single.error, contains('登录'));
  });

  test('同一控制器切换账号后为队列和裁剪图重新取凭据', () async {
    var uid = '42';
    final loads = <String>[];
    final uploads = <(String, String)>[];
    final controller = AttachmentController(
      currentUid: () => uid,
      loadContext: () async {
        loads.add(uid);
        return UploadContext(
          uid: uid,
          hash: 'hash-$uid',
          maxBytes: 1024 * 1024,
        );
      },
      pipeline: ImagePipeline(_Platform()),
      upload: (context, _) async {
        uploads.add((context.uid, context.hash));
        return UploadSucceeded('${uploads.length}');
      },
    );
    addTearDown(controller.dispose);
    controller.add(['content://a']);
    await pumpEventQueue();
    uid = '43';
    controller.add(['content://b', 'content://b2']);
    await pumpEventQueue();
    uid = '44';
    await controller.uploadRendition('content://c', forceJpeg: true);

    expect(loads, ['42', '43', '44']);
    expect(uploads, [
      ('42', 'hash-42'),
      ('43', 'hash-43'),
      ('43', 'hash-43'),
      ('44', 'hash-44'),
    ]);
  });

  test('重新取得的凭据与当前账号不符或当前无账号时不上传', () async {
    String? uid = _context.uid;
    var loads = 0;
    final controller = AttachmentController(
      currentUid: () => uid,
      loadContext: () async {
        loads++;
        return _context;
      },
      pipeline: ImagePipeline(_Platform()),
      upload: (_, _) async => const UploadSucceeded('1'),
    );
    addTearDown(controller.dispose);
    controller.add(['content://a']);
    await pumpEventQueue();
    for (final nextUid in ['43', null]) {
      uid = nextUid;
      await expectLater(
        controller.uploadRendition('content://b', forceJpeg: true),
        throwsA(
          isA<ImagePrepException>().having(
            (error) => error.message,
            'message',
            '当前无法上传图片，请确认已登录',
          ),
        ),
      );
    }
    expect(loads, 2);
    expect(controller.aids, isEmpty);
  });

  test('尺寸重传重新核对压缩期间切换的账号', () async {
    var uid = '42';
    final uploads = <String>[];
    final platform = _Platform(
      onOpen: (count) {
        if (count == 2) uid = '43';
      },
    );
    final controller = AttachmentController(
      currentUid: () => uid,
      loadContext: () async =>
          UploadContext(uid: uid, hash: 'hash-$uid', maxBytes: 1024 * 1024),
      pipeline: ImagePipeline(platform),
      upload: (context, _) async {
        uploads.add(context.uid);
        return uploads.length == 1
            ? const UploadFailed('图片过大', sizeLimitBytes: 1000)
            : const UploadSucceeded('2');
      },
    );
    addTearDown(controller.dispose);
    controller.add(['content://a']);
    await pumpEventQueue();
    expect(controller.aids, isEmpty);
    expect(controller.items.single.error, contains('登录'));
    expect(uploads, ['42']);
  });

  test('补传用表单的新凭据和原图，只替换缺失的编号', () async {
    final platform = _Platform();
    final hashes = <String>[];
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => _context,
      pipeline: ImagePipeline(platform),
      upload: (context, _) async {
        hashes.add(context.hash);
        return UploadSucceeded('${hashes.length}');
      },
    );
    addTearDown(controller.dispose);
    controller.add(['content://first', 'content://second']);
    await pumpEventQueue();
    expect(
      await controller.reuploadMissing({
        '1',
      }, const UploadContext(uid: '42', hash: 'fresh', maxBytes: 1024 * 1024)),
      isTrue,
    );
    expect(controller.aids, ['3', '2']);
    expect(hashes, ['h', 'h', 'fresh']);
    expect(platform.opened, 3);
    expect(platform.discarded, ['file-1']);
    expect(controller.items.first.uri, 'content://first');
  });

  test('补传失败时保留平台原地处理的原图', () async {
    final uri = Uri.file('/fixture/photo.jpg');
    final platform = _Platform(encodedPath: uri.toFilePath());
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => _context,
      pipeline: ImagePipeline(platform),
      upload: (context, _) async => context.hash == 'fresh'
          ? const UploadFailed('图片上传失败，请重试')
          : const UploadSucceeded('1'),
    );
    addTearDown(controller.dispose);
    controller.add(['$uri']);
    await pumpEventQueue();
    expect(
      await controller.reuploadMissing({
        '1',
      }, const UploadContext(uid: '42', hash: 'fresh', maxBytes: 1024 * 1024)),
      isFalse,
    );
    expect(controller.hasFailed, isTrue);
    expect(controller.aids, isEmpty);
    expect(controller.items.single.uri, '$uri');
    expect(platform.discarded, isEmpty);
  });

  test('超过张数上限的选择被截断', () async {
    final controller = AttachmentController(
      currentUid: () => _context.uid,
      loadContext: () async => _context,
      pipeline: ImagePipeline(_Platform()),
      upload: (context, image) async => const UploadSucceeded('1'),
      limit: 3,
    );
    controller.add(['1', '2', '3', '4', '5']);
    expect(controller.items, hasLength(3));
    expect(controller.remaining, 0);
  });
}
