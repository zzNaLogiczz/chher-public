import 'dart:async';
import 'dart:typed_data';

import 'package:chh_app/data/post_repository.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/direct_fetcher.dart';
import 'package:chh_app/parser/image_dimensions.dart';
import 'package:chh_app/parser/post_form_parser.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _jpeg(int width, int height, {int marker = 0xc2}) => [
  0xff, 0xd8, // SOI
  0xff, 0xe1, 0, 4, 1, 2, // APP1
  0xff, 0xff, marker, // marker with fill byte
  0, 11, 8,
  height >> 8, height & 0xff, width >> 8, width & 0xff,
  1, 1, 0x11, 0,
];

List<int> _png(int width, int height) => [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
  0, 0, width >> 8, width & 0xff,
  0, 0, height >> 8, height & 0xff,
  8, 2, 0, 0, 0, // IHDR properties
  0, 0, 0, 0, // dimension reader stops at IHDR and does not decode pixels
];

List<int> _gif(int width, int height) => [
  ...'GIF89a'.codeUnits,
  width & 0xff,
  width >> 8,
  height & 0xff,
  height >> 8,
  0,
  0,
  0,
];

const _simple2 = 'DISCUZUPLOAD|1|0|778899|1|202611/30/picture.jpg|camera.jpg|0';

class _Adapter implements HttpClientAdapter {
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  _Adapter(this.respond);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'simple=2 provides path and filename, legacy succeeds with aid only',
    () {
      final result = parseUploadResponse(_simple2) as UploadSucceeded;
      expect(result.aid, '778899');
      expect(result.relativePath, '202611/30/picture.jpg');
      expect(result.filename, 'camera.jpg');
      final legacy =
          parseUploadResponse('DISCUZUPLOAD|0|12|1|0') as UploadSucceeded;
      expect(legacy.aid, '12');
      expect(legacy.relativePath, isNull);
      expect(legacy.filename, isNull);
      final error =
          parseUploadResponse(
                'DISCUZUPLOAD|1|13|0|1|202611/30/picture.jpg|camera.jpg|0',
              )
              as UploadFailed;
      expect(error.message, contains('13'));
      expect(
        parseUploadResponse(_simple2.replaceFirst('778899', '0')),
        isA<UploadFailed>(),
      );
    },
  );

  test('template provides attachment base and retains the forum page URL', () {
    final page = Uri.parse('https://forum.test/sub/forum.php?action=newthread');
    final form = parseAdvancedPostForm('''
      <form id="postform" action="forum.php">
        <input type="hidden" name="formhash" value="post-token">
        <input type="hidden" name="hash" value="upload-token">
      </form>
      <script>var discuz_uid = '12', attachurl = "media/uploads/";
      var uploader = {file_size_limit : "1536"};</script>
    ''', page: page);
    expect(form?.upload?.page, page);
    expect(form?.upload?.attachmentBase, 'media/uploads/');
    expect(form?.upload?.maxBytes, 1536 * 1024);
  });

  test(
    'dimensions are read from JPEG SOF, PNG IHDR and GIF logical screen',
    () {
      const expected = (width: 1600, height: 1060);
      final headers = [
        _jpeg(1600, 1060, marker: 0xc0),
        _jpeg(1600, 1060),
        _png(1600, 1060),
        _gif(1600, 1060),
      ];
      for (final header in headers) {
        expect(readImageDimensions(header), expected);
        for (var cutoff = 0; cutoff < header.length; cutoff++) {
          expect(readImageDimensions(header.sublist(0, cutoff)), isNull);
        }
      }
      expect(readImageDimensions(_jpeg(10, 10, marker: 0xc4)), isNull);
      expect(readImageDimensions(_gif(0, 10)), isNull);
    },
  );

  test('Range GET stops at 64 KiB even when the server answers 200', () async {
    final cancelled = Completer<void>();
    final stream = StreamController<Uint8List>(
      onCancel: cancelled.complete,
    );
    final adapter = _Adapter((_) => ResponseBody(stream.stream, 200));
    final fetcher = DirectFetcher(dio: Dio()..httpClientAdapter = adapter);
    addTearDown(fetcher.dispose);
    final url = Uri.parse('https://media.test/forum/picture.jpg');
    final pending = fetcher.readImagePrefix(url);
    stream.add(Uint8List(32000));
    stream.add(Uint8List(48000)..fillRange(0, 48000, 1));
    final prefix = (await pending)!;
    expect(prefix.length, 65536);
    expect(prefix.last, 1);
    await cancelled.future.timeout(const Duration(seconds: 1));
    await stream.close();
    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri, url);
    expect(request.headers['Range'], 'bytes=0-65535');
    expect(request.headers['Accept-Encoding'], 'identity');
    expect(request.followRedirects, isFalse);
  });

  test(
    'upload retains aid on probe failure, cap is shared but scoped to site',
    () async {
      var stored = _jpeg(1280, 900);
      var probeStatus = 206;
      var probeFails = false;
      var uploadResponse = _simple2;
      final adapter = _Adapter((options) {
        if (options.method == 'POST') {
          return ResponseBody.fromString(uploadResponse, 200);
        }
        if (probeFails) throw StateError('fake network failure');
        return ResponseBody.fromBytes(
          stored,
          probeStatus,
          headers: {
            'content-range': ['bytes 0-${stored.length - 1}/500'],
          },
        );
      });
      final fetcher = DirectFetcher(dio: Dio()..httpClientAdapter = adapter)
        ..sessionCookies = {'testCookie': 'kept-on-post'};
      addTearDown(fetcher.dispose);
      final client = ChhClient(fetchers: [fetcher]);
      final repo = PostRepository(client);
      final site = UploadContext(
        uid: '12',
        hash: 'test',
        page: Uri.parse('https://forum.test/discuz/forum.php?mod=post'),
        attachmentBase: 'https://media.test/uploads',
      );
      final other = UploadContext(
        uid: '12',
        hash: 'test',
        page: Uri.parse('https://other-forum.test/discuz/forum.php'),
        attachmentBase: site.attachmentBase,
      );
      Future<UploadOutcome> upload(UploadContext context) => repo.uploadImage(
        context,
        bytes: _jpeg(1600, 1060),
        filename: 'camera.jpg',
        contentType: 'image/jpeg',
      );

      expect(await upload(site), isA<UploadSucceeded>());
      expect(adapter.requests[0].uri.path, '/discuz/misc.php');
      expect(adapter.requests[0].uri.queryParameters['simple'], '2');
      expect(
        adapter.requests[1].uri.toString(),
        'https://media.test/uploads/forum/202611/30/picture.jpg',
      );
      expect(adapter.requests[1].headers['Cookie'], isNull);
      expect(PostRepository(client).imageLongEdgeLimit(site), 1280);
      expect(repo.imageLongEdgeLimit(other), isNull);

      stored = _jpeg(1500, 900);
      expect(await upload(site), isA<UploadSucceeded>());
      expect(repo.imageLongEdgeLimit(site), 1280);

      stored = _jpeg(900, 800).sublist(0, 13);
      expect(await upload(site), isA<UploadSucceeded>());
      expect(repo.imageLongEdgeLimit(site), 1280);

      stored = _png(800, 600);
      probeStatus = 404;
      expect(await upload(site), isA<UploadSucceeded>());
      expect(repo.imageLongEdgeLimit(site), 1280);

      probeFails = true;
      final result = await upload(site) as UploadSucceeded;
      expect(result.aid, '778899');
      expect(repo.imageLongEdgeLimit(site), 1280);

      uploadResponse = _simple2.replaceFirst(
        '202611/30/picture.jpg',
        '../secret',
      );
      final before = adapter.requests.length;
      expect(await upload(site), isA<UploadSucceeded>());
      expect(adapter.requests.length, before + 1);
    },
  );
}
