import 'dart:io';

import 'package:chh_app/parser/post_form_parser.dart';
import 'package:chh_app/parser/upload_parser.dart';
import 'package:flutter_test/flutter_test.dart';

String _form(String settings) =>
    '''
<form id="postform" action="forum.php?mod=post&amp;replysubmit=yes">
  <input name="formhash" value="fixture-post-token" type="hidden">
  <input name="hash" value="fixture-upload-token" type="hidden">
</form>
<script>
  var discuz_uid = '42';
  $settings
</script>
''';

void main() {
  for (final action in ['newthread', 'reply']) {
    test('X5 $action 样例保留表单给出的完整字节上限', () {
      final html = File(
        'test/fixtures/upload_limit_${action}_x5.html',
      ).readAsStringSync();
      final upload = parseAdvancedPostForm(html)!.upload!;
      expect(upload.uid, '42');
      expect(upload.hash, 'fixture-upload-token');
      expect(upload.maxBytes, 1536 * 1024);
      expect(upload.extensions, {'jpg', 'jpeg', 'gif', 'png'});
      expect(upload.extensionMaxBytes, isEmpty);
      expect(upload.maxSizePerDay, isNull);
      expect(upload.maxAttachNum, isNull);
    });
  }

  test('读取图片控件的格式限制、当日余量和精确字节', () {
    final form = parseAdvancedPostForm(
      _form('''
      var imgexts = 'jpg, jpeg, gif, png';
      var upload = new SWFUpload({ file_size_limit: '1024' });
      var imgUpload = new SWFUpload({
        file_size_limit: "51200.000976562",
        file_types: "*.jpg;*.gif;*.png",
        custom_settings: {
          maxSizePerDay: 647798,
          maxAttachNum: 2,
          filterType: {'JPG': 345678, "png": 234567}
        }
      });
    '''),
    )!;
    final upload = form.upload!;
    expect(upload.maxBytes, 50 * 1024 * 1024 + 1);
    expect(upload.extensionMaxBytes, {'jpg': 345678, 'png': 234567});
    expect(upload.maxSizePerDay, 647798);
    expect(upload.maxAttachNum, 2);
    expect(upload.allows('jpeg'), isFalse);
    expect(upload.allows('gif'), isTrue);
  });

  test('缺少单张上限仍保留已耗尽标记和明确的格式权限', () {
    final upload = parseAdvancedPostForm(
      _form('''
      var imgexts = 'jpg, gif';
      var upload = {
        maxSizePerDay: -1,
        maxAttachNum: -1,
        filterType: {'gif': 0}
      };
    '''),
    )!.upload!;
    expect(upload.maxBytes, isNull);
    expect(upload.maxSizePerDay, -1);
    expect(upload.maxAttachNum, -1);
    expect(upload.allows('gif'), isFalse);
    expect(upload.allows('jpg'), isTrue);
    expect(
      parseAdvancedPostForm(_form("var imgexts = '';"))!.upload!.allows('jpg'),
      isFalse,
    );
    expect(parseAdvancedPostForm(_form(''))!.upload!.allows('jpg'), isTrue);
  });

  test('只允许普通附件时不返回图片上传凭据', () {
    for (final disabled in ['', '0']) {
      final form = parseAdvancedPostForm(
        _form('''
          var allowpostimg = parseInt('$disabled');
          var upload = new SWFUpload({ file_size_limit: '1024' });
        '''),
      )!;
      expect(form.upload, isNull);
    }
  });

  test('两种回包格式都保留站点返回的精确字节上限', () {
    final group =
        parseUploadResponse('DISCUZUPLOAD|1|3|0|1||image.jpg|197231')
            as UploadFailed;
    final format =
        parseUploadResponse('DISCUZUPLOAD|5|0|1|103417') as UploadFailed;
    expect(group.sizeLimitBytes, 197231);
    expect(format.sizeLimitBytes, 103417);
    for (final response in [
      parseUploadResponse('DISCUZUPLOAD|1|3|0|1||image.jpg|'),
      parseUploadResponse('DISCUZUPLOAD|5|0|1|0'),
      parseUploadResponse('DISCUZUPLOAD|5|0|1|0x10'),
      parseUploadResponse('', status: 413),
    ]) {
      expect((response as UploadFailed).sizeLimitBytes, isNull);
    }
  });

  test('格式、数量和总量拒绝显示对应文案', () {
    expect(
      (parseUploadResponse('DISCUZUPLOAD|1|4|0|1||a.gif|ban') as UploadFailed)
          .message,
      '这个版块不能上传这种格式的图片',
    );
    expect(
      (parseUploadResponse('DISCUZUPLOAD|6|0|1|0', maxAttachNum: -1)
              as UploadFailed)
          .message,
      '今天的图片上传数量已用完',
    );
    expect(
      (parseUploadResponse('DISCUZUPLOAD|6|0|1|0') as UploadFailed).message,
      '当前账号不能上传图片',
    );
    final total =
        parseUploadResponse('DISCUZUPLOAD|1|11|0|1||a.gif|perday|647798')
            as UploadFailed;
    expect(total.message, '今天的图片上传总量已用完');
    expect(total.sizeLimitBytes, isNull);
  });
}
