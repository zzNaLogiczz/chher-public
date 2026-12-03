/// 图片上传的回包判定
///
/// simple=2 还返回附件相对路径和文件名。正文通过数字 aid 引用附件。
library;

import 'package:html/parser.dart' as html_parser;

import 'dom_utils.dart';

sealed class UploadOutcome {
  const UploadOutcome();
}

class UploadSucceeded extends UploadOutcome {
  final String aid;
  final String? relativePath;
  final String? filename;
  const UploadSucceeded(this.aid, {this.relativePath, this.filename});
}

class UploadFailed extends UploadOutcome {
  final String message;
  final bool sizeRejected;
  final int? sizeLimitBytes;
  const UploadFailed(
    this.message, {
    this.sizeRejected = false,
    this.sizeLimitBytes,
  });
}

UploadOutcome parseUploadResponse(
  String body, {
  int status = 200,
  int? maxAttachNum,
}) {
  if (status == 413) {
    return const UploadFailed('图片超过站点允许的大小', sizeRejected: true);
  }
  if (status < 200 || status >= 300) {
    return UploadFailed('图片上传失败（HTTP $status）');
  }
  final text = body.trim();
  final simple = RegExp(
    r'DISCUZ_?UPLOAD\|',
    caseSensitive: false,
  ).firstMatch(text);
  if (simple != null) {
    final fields = text.substring(simple.end).split('|');
    final extended =
        fields.length >= 7 && (fields.first == '0' || fields.first == '1');
    final offset = extended ? 1 : 0;
    if (fields.length < offset + 3 ||
        !RegExp(r'^\d+$').hasMatch(fields[offset])) {
      return const UploadFailed('图片上传失败，站点没有返回结果');
    }
    if (fields[offset] != '0') {
      final code = fields[offset];
      final sizeRejected = code == '3' || code == '5';
      final sizeIndex = extended ? 6 : 3;
      final limit = sizeRejected && fields.length > sizeIndex
          ? int.tryParse(fields[sizeIndex].trim(), radix: 10)
          : null;
      return UploadFailed(
        switch (code) {
          '4' => '这个版块不能上传这种格式的图片',
          '6' when maxAttachNum != null && maxAttachNum <= 0 => '今天的图片上传数量已用完',
          '6' => '当前账号不能上传图片',
          '11' => '今天的图片上传总量已用完',
          _ => '图片上传失败（站点返回 $code）',
        },
        sizeRejected: sizeRejected,
        sizeLimitBytes: limit != null && limit > 0 ? limit : null,
      );
    }
    final aid = fields[offset + 1];
    if (!_validAid(aid)) {
      return const UploadFailed('图片上传失败，站点没有返回附件编号');
    }
    return UploadSucceeded(
      aid,
      relativePath: extended && fields[3] == '1' ? fields[4] : null,
      filename: extended ? fields[5] : null,
    );
  }
  final json = RegExp(
    r'''["']?aid["']?\s*:\s*["']?(\d+)["']?''',
  ).firstMatch(text)?.group(1);
  if (json != null && _validAid(json)) return UploadSucceeded(json);
  if (text.isEmpty) return const UploadFailed('图片上传失败，站点没有返回结果');
  // 其余形态多是站点提示页;只取可读文字,不把脚本和标签带给用户
  final doc = html_parser.parse(text);
  for (final e in doc.querySelectorAll('script, style')) {
    e.remove();
  }
  final readable = cleanText(
    doc.querySelector('#messagetext')?.text ?? doc.body?.text ?? '',
  );
  return UploadFailed(
    readable.isEmpty
        ? '图片上传失败'
        : '图片上传失败：${readable.length > 60 ? '${readable.substring(0, 60)}…' : readable}',
  );
}

bool _validAid(String value) =>
    RegExp(r'^\d+$').hasMatch(value) && (int.tryParse(value) ?? 0) > 0;
