import 'dart:io';

import 'package:chh_app/core/app_log.dart';
import 'package:chh_app/core/chh_urls.dart';
import 'package:chh_app/data/post_repository.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/network/chh_fetcher.dart';
import 'package:chh_app/parser/post_form_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const _marker = "ATTACHNUM['attachused'] = 0;";
const _subject = '示例主题';
const _tid = 123;
const _pid = 125;

class _Transport extends ChhFetcher {
  _Transport(this.formHtml, {this.response = const ChhResponse(302, '')});

  final String formHtml;
  ChhResponse response;
  void Function()? onRead;
  int readCount = 0;
  final posts = <Map<String, String>>[];

  @override
  String get name => 'fake';

  @override
  Future<ChhResponse> getHtml(Uri url, {Map<String, String>? headers}) async {
    readCount++;
    onRead?.call();
    return ChhResponse(200, formHtml);
  }

  @override
  Future<ChhResponse> postForm(Uri url, Map<String, String> form) async {
    posts.add(Map.of(form));
    return response;
  }
}

String _fixture(String action) =>
    File('test/fixtures/post_image_bind_$action.html').readAsStringSync();

String _result({required bool reply, required String images}) =>
    '''
<html><body class="pg_viewthread">
<span id="thread_subject">$_subject</span>
<div id="postlist">
  <div id="post_$_pid">
    <a id="postnum$_pid">${reply ? '2#' : '1#'}</a>
    <div id="postmessage_$_pid">正文 $images</div>
  </div>
</div>
</body></html>''';

void main() {
  for (final action in ['newthread', 'reply']) {
    group(action, () {
      final reply = action == 'reply';
      final formHtml = _fixture(action);
      Future<PostResult> submit(PostRepository repository, List<String> aids) =>
          reply
          ? repository.reply(tid: _tid, fid: 7, message: '正文', images: aids)
          : repository.createThread(
              fid: 7,
              subject: _subject,
              message: '正文',
              images: aids,
            );

      ChhResponse redirectedResponse(String body, {Uri? landedAt}) =>
          ChhResponse(
            200,
            body,
            redirectTarget: Uri.parse(
              '${ChhUrls.base}/forum.php?mod=viewthread&tid=$_tid'
              '${reply ? '&pid=$_pid&page=2#pid$_pid' : ''}',
            ),
            landedAt: landedAt ?? ChhUrls.thread(_tid, page: reply ? 2 : 1),
          );

      test('脱敏表单解析三张未使用图片与同页上传凭据', () {
        final form = parseAdvancedPostForm(formHtml)!;
        expect(form.unusedAttachmentAids, {'101', '102', '103'});
        expect(form.upload!.maxBytes, 1536 * 1024);
        expect(form.upload!.uid, '1001');
      });

      test('表单没有可信标记时仍按原路径提交', () async {
        final unknown = formHtml.replaceAll(_marker, '');
        expect(parseAdvancedPostForm(unknown)!.unusedAttachmentAids, isNull);
        final transport = _Transport(unknown);
        final result = await submit(
          PostRepository(ChhClient(fetchers: [transport])),
          ['901'],
        );
        expect(result.isSuccess, isTrue);
        expect(transport.readCount, 1);
        expect(transport.posts.single['attachnew[901][description]'], '');
      });

      test('缺失附件时拒绝提交，返回缺失 aid 与本次表单的凭据', () async {
        final transport = _Transport(formHtml);
        final result = await submit(
          PostRepository(ChhClient(fetchers: [transport])),
          ['101', '901'],
        );
        expect(result.isSuccess, isFalse);
        expect(result.missingAttachmentAids, {'901'});
        expect(result.upload!.uid, '1001');
        expect(result.upload!.hash, 'placeholder-upload-hash');
        expect(result.upload!.page!.queryParameters['action'], action);
        expect(transport.readCount, 1);
        expect(transport.posts, isEmpty);
      });

      test('获取表单期间切换账号时不提交', () async {
        var revision = 0;
        final transport = _Transport(formHtml)..onRead = () => revision++;
        final result = await submit(
          PostRepository(
            ChhClient(fetchers: [transport]),
            sessionRevision: () => revision,
          ),
          ['101'],
        );
        expect(result.isSuccess, isFalse);
        expect(transport.posts, isEmpty);
      });

      test('结果楼层含 aimg_ 与 aid 图片标记时无警告', () async {
        final transport = _Transport(
          formHtml,
          response: redirectedResponse(
            _result(reply: reply, images: '<img id="aimg_101"><img aid="102">'),
          ),
        );
        final result = await submit(
          PostRepository(ChhClient(fetchers: [transport])),
          ['101', '102'],
        );
        expect(result.isSuccess, isTrue);
        expect(result.unboundAttachmentCount, 0);
        expect(transport.readCount, 1);
        expect(transport.posts, hasLength(1));
      });

      test('结果楼层缺图时发出成功提示与 POST 告警', () async {
        final transport = _Transport(
          formHtml,
          response: redirectedResponse(
            _result(
              reply: reply,
              images: '<img id="aimg_101"><img aid="1021"> aimg_102',
            ),
          ),
        );
        final result = await submit(
          PostRepository(ChhClient(fetchers: [transport])),
          ['101', '102'],
        );
        expect(result.isSuccess, isTrue);
        expect(result.unboundAttachmentCount, 1);
        expect(result.message, '已发布，但有 1 张图片没有附上');
        expect(result.pid, _pid);
        expect(
          AppLog.instance.entries.where(
            (entry) => entry.level == LogLevel.warn,
          ),
          contains(
            isA<LogEntry>()
                .having((entry) => entry.tag, 'tag', 'POST')
                .having(
                  (entry) => entry.message,
                  'message',
                  contains('缺少 1 张图片'),
                ),
          ),
        );
      });

      test('提示页、其他帖子和没有跳转信息的回包不报缺图', () async {
        final body = _result(reply: reply, images: '');
        final transport = _Transport(formHtml);
        final repository = PostRepository(ChhClient(fetchers: [transport]));
        for (final response in [
          redirectedResponse('<div id="messagetext">发布成功</div>'),
          redirectedResponse(body, landedAt: ChhUrls.thread(999)),
          ChhResponse(200, body),
          if (reply) redirectedResponse(body.replaceAll('$_pid', '126')),
        ]) {
          transport.response = response;
          final result = await submit(repository, ['101']);
          expect(result.isSuccess, isTrue);
          expect(result.unboundAttachmentCount, 0);
        }
      });
    });
  }

  test('可信的空集合和文件附件也能解析', () {
    final html = _fixture(
      'newthread',
    ).replaceAll(RegExp(r'IMGUNUSEDAID[^;]+;'), '');
    expect(parseAdvancedPostForm(html)!.unusedAttachmentAids, isEmpty);
    expect(
      parseAdvancedPostForm(
        html.replaceAll(_marker, "$_marker ATTACHUNUSEDAID[201] = '201';"),
      )!.unusedAttachmentAids,
      {'201'},
    );
  });
}
