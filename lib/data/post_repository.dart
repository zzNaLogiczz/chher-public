/// 写操作域:回帖与发主题
///
/// 三条纪律:
///   1. POST 走传输层的统一通道:直连优先、WebView 兜底。安卓 WebView 会被站点
///      防护当成移动端机器人(Chromium 客户端提示改不掉),POST 体在挑战跳转中丢失。
///   2. formhash 每页刷新,所以每次提交前重新取表单,不缓存。
///   3. 正文提交由用户主动触发，每次只提交一次。
library;

import '../core/app_log.dart';
import '../core/chh_urls.dart';
import '../models/models.dart';
import '../network/chh_client.dart';
import '../network/chh_fetcher.dart';
import '../parser/image_dimensions.dart';
import '../parser/post_form_parser.dart';
import '../parser/upload_parser.dart';

class PostRepository {
  final ChhClient client;
  final int Function()? sessionRevision;
  const PostRepository(this.client, {this.sessionRevision});

  static const _sessionChanged = PostResult(
    PostResultKind.failed,
    '账号已切换，请重新打开编辑器',
  );

  /// 取快速回复表单。拿不到表单说明这个帖子当前不可回复(权限、关闭、登录墙)。
  Future<PostForm?> replyForm(int tid, {int page = 1}) async {
    final html = await client.getHtml(
      ChhUrls.thread(tid, page: page),
      refresh: true,
    );
    return parseFastReplyForm(html);
  }

  /// 回帖
  ///
  /// [quotePid] 非空即取该楼的高级引用表单，保留站点生成的引用和通知字段。
  /// [images] 是已上传图片的附件编号:快速回复表单没有附件字段,带图时同样走完整回复表单。
  /// [imagesInMessage] 保留编辑器已写入正文的附件及段落位置。
  Future<PostResult> reply({
    required int tid,
    required int fid,
    required String message,
    int? quotePid,
    int page = 1,
    List<String> images = const [],
    bool imagesInMessage = false,
  }) async {
    final revision = sessionRevision?.call();
    // 引用回复与快速回复用的是两套表单,先按场景取对应的那一套
    final advanced = quotePid != null || images.isNotEmpty;
    final pageUrl = _replyPage(tid: tid, fid: fid, pid: quotePid, page: page);
    final form = advanced
        ? parseAdvancedPostForm(
            await client.getHtml(pageUrl, refresh: true),
            page: pageUrl,
          )
        : await replyForm(tid, page: page);
    if (revision != sessionRevision?.call()) return _sessionChanged;
    if (form == null) {
      return const PostResult(PostResultKind.failed, '当前无法回复这个帖子');
    }

    var body = message;
    if (quotePid != null) {
      final quote = form.hidden['noticetrimstr'] ?? '';
      final initial = form.initialMessage;
      final target = form.hidden['reppid'];
      if ((target != null && target != '$quotePid') ||
          (quote.trim().isEmpty && initial.trim().isEmpty)) {
        return const PostResult(PostResultKind.failed, '引用加载失败，请重试');
      }
      // noticetrimstr 由服务端拼接；正文预填引用则由客户端保留，只发送一次。
      if (initial.trim().isNotEmpty && initial.trim() != quote.trim()) {
        body = '${initial.trimRight()}\n\n$message';
      }
    }

    return _submit(form, page: pageUrl, images: images, replyTid: tid, {
      'message': imagesInMessage ? body : withImages(body, images),
      'subject': form.hidden['subject'] ?? '',
      'usesig': form.hidden['usesig'] ?? '1',
      'replysubmit': 'yes',
      if (advanced || imagesInMessage) ..._plainText,
      ...attachmentFields(images),
    });
  }

  /// 完整回复页。地址形态来自真实楼层的回复链接;[pid] 非空时是引用回复。
  Uri _replyPage({
    required int tid,
    required int fid,
    int? pid,
    int page = 1,
  }) => Uri.parse(
    '${ChhUrls.base}/forum.php?mod=post&action=reply'
    '&fid=$fid&tid=$tid${pid == null ? '' : '&repquote=$pid'}&extra=&page=$page',
  );

  /// 回帖时上传图片要用的参数,来自完整回复页
  Future<UploadContext?> replyUploadContext({
    required int tid,
    required int fid,
  }) async {
    final page = _replyPage(tid: tid, fid: fid);
    final html = await client.getHtml(page, refresh: true);
    return parseAdvancedPostForm(html, page: page)?.upload;
  }

  static final _defaultUploadPage = Uri.parse('${ChhUrls.base}/');

  int? imageLongEdgeLimit(UploadContext context) =>
      client.imageLongEdgeLimit(context.page ?? _defaultUploadPage);

  /// 上传一张已处理好的图片,成功返回附件编号
  ///
  /// 只上传、不发布:附件要等正文提交时带上 attachnew 字段才归入帖子。
  Future<UploadOutcome> uploadImage(
    UploadContext context, {
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    final page = context.page ?? _defaultUploadPage;
    final fid = page.queryParameters['fid'];
    final url = page
        .resolve('misc.php')
        .replace(
          queryParameters: {
            'mod': 'swfupload',
            'operation': 'upload',
            'fid': ?fid,
            'uid': context.uid,
            'hash': context.hash,
            'simple': '2',
            'type': 'image',
          },
        );
    final resp = await client.postMultipart(
      url,
      {'uid': context.uid, 'hash': context.hash},
      UploadFile(
        field: 'Filedata',
        filename: filename,
        contentType: contentType,
        bytes: bytes,
      ),
    );
    if (resp.status != 413 && resp.rejectedBeforeApp) {
      return UploadFailed(resp.status <= 0 ? '网络不可用，图片没有上传' : '上传请求被拦截，请稍后重试');
    }
    final outcome = parseUploadResponse(
      resp.body,
      status: resp.status,
      maxAttachNum: context.maxAttachNum,
    );
    switch (outcome) {
      case UploadFailed(:final message):
        AppLog.w('UPLOAD', message);
      case UploadSucceeded(relativePath: final path?):
        final attachment = _storedImageUrl(page, context.attachmentBase, path);
        if (attachment == null) break;
        final prefix = await client.readImagePrefix(attachment);
        if (prefix == null) break;
        final source = readImageDimensions(bytes);
        final stored = readImageDimensions(prefix);
        if (source != null &&
            stored != null &&
            stored.longEdge < source.longEdge) {
          client.rememberImageLongEdgeLimit(page, stored.longEdge);
        }
      case UploadSucceeded():
        break;
    }
    return outcome;
  }

  Uri? _storedImageUrl(Uri page, String directory, String path) {
    if (!RegExp(r'^[\w.-]+(?:/[\w.-]+)*$').hasMatch(path) ||
        path.split('/').any((part) => part == '.' || part == '..')) {
      return null;
    }
    final relative = Uri.tryParse(directory);
    if (relative == null) return null;
    final base = page.resolveUri(relative);
    if (!{'http', 'https'}.contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.scheme == 'http' && base.origin != page.origin)) {
      return null;
    }
    final root = base.path.endsWith('/') ? base.path : '${base.path}/';
    return base.replace(path: '${root}forum/$path');
  }

  Uri _newThreadPage(int fid) =>
      Uri.parse('${ChhUrls.base}/forum.php?mod=post&action=newthread&fid=$fid');

  /// 取发主题表单。顺带给出这个版块的分类选项。
  Future<PostForm?> newThreadForm(int fid) async {
    final page = _newThreadPage(fid);
    return parseAdvancedPostForm(
      await client.getHtml(page, refresh: true),
      page: page,
    );
  }

  /// 发主题。调用者已把附件标记写进 BBCode 时，通过 [imagesInMessage] 保留段落边界。
  Future<PostResult> createThread({
    required int fid,
    required String subject,
    required String message,
    int? typeid,
    List<String> images = const [],
    bool imagesInMessage = false,
  }) async {
    final revision = sessionRevision?.call();
    final form = await newThreadForm(fid);
    if (revision != sessionRevision?.call()) return _sessionChanged;
    if (form == null) {
      return const PostResult(PostResultKind.failed, '当前版块无法发表主题');
    }

    return _submit(form, page: _newThreadPage(fid), images: images, {
      'subject': subject,
      'message': imagesInMessage ? message : withImages(message, images),
      if (typeid != null && typeid > 0) 'typeid': '$typeid',
      'topicsubmit': 'yes',
      ..._plainText,
      ...attachmentFields(images),
    });
  }

  /// 正文是纯文本 BBCode,不是编辑器的所见即所得 HTML;否则站点会按 HTML 转换,换行丢失
  static const _plainText = {'wysiwyg': '0'};

  /// 统一提交路径
  ///
  /// [entered] 是用户填写的字段,其余隐藏字段照表单原样回传。
  /// 需要验证码时不直连提交:腾讯滑块的票据离开验证页面就失效,只能在站点真实页面
  /// [page] 里填好这些字段、由用户完成验证后提交,结果里带上这次提交交给界面层。
  Future<PostResult> _submit(
    PostForm form,
    Map<String, String> entered, {
    required Uri page,
    required List<String> images,
    int? replyTid,
  }) async {
    final unused = form.unusedAttachmentAids;
    if (unused != null && images.isNotEmpty) {
      final missing = images.toSet().difference(unused);
      if (missing.isNotEmpty) {
        return PostResult(
          PostResultKind.failed,
          '图片上传失败，请重试',
          missingAttachmentAids: Set.unmodifiable(missing),
          upload: form.upload,
        );
      }
    }
    if (form.hasCaptcha) {
      return PostResult(
        PostResultKind.needCaptcha,
        '需要完成人机验证',
        web: WebSubmission(page, entered),
      );
    }

    final resp = await client.postForm(Uri.parse(form.action), {
      ...form.hidden,
      ...entered,
      'formhash': form.formhash,
    });
    if (resp.rejectedBeforeApp) {
      AppLog.e(
        'POST',
        '被拦 ${AppLog.response(resp.status, resp.body)} err=${resp.error ?? '-'}',
      );
      return const PostResult(PostResultKind.failed, '请求被拦截,详情见运行日志');
    }

    // 提交成功会改变帖子内容,清掉缓存避免用户看到旧页面
    final result = parsePostResult(
      resp.body,
      status: resp.status,
      attachmentAids: images.toSet(),
      redirectTarget: resp.redirectTarget,
      landedAt: resp.landedAt,
      replyTid: replyTid,
      subject: entered['subject'],
    );
    if (result.unboundAttachmentCount > 0) {
      AppLog.w(
        'POST',
        '已发布但缺少 ${result.unboundAttachmentCount} 张图片 '
            'tid=${result.tid} pid=${result.pid}',
      );
    }
    AppLog.i('POST', '结果 ${result.kind.name} ${result.message}');
    if (result.isSuccess) client.clearCache();
    // 表单里没认出验证码、站点却要求验证:这次没有发出去,同样改到真实页面完成
    if (result.kind == PostResultKind.needCaptcha) {
      return PostResult(
        PostResultKind.needCaptcha,
        result.message,
        web: WebSubmission(page, entered),
      );
    }
    return result;
  }
}

/// 把已上传的图片接在正文后面,按选择顺序排列
String withImages(String message, List<String> aids) {
  if (aids.isEmpty) return message;
  final tags = aids.map((aid) => '[attachimg]$aid[/attachimg]').join('\n');
  final text = message.trimRight();
  return text.isEmpty ? tags : '$text\n\n$tags';
}

/// 提交正文时声明这些附件归入本帖
Map<String, String> attachmentFields(List<String> aids) => {
  for (final aid in aids) 'attachnew[$aid][description]': '',
};
