/// 帖子详情(thread-{tid}-1-1.html)→ 楼层列表
///
/// 结构示例(虚构标识):
/// <div id="post_1001">
///   <table id="pid1001" summary="pid1001">
///     <td class="t_f" id="postmessage_1001">…正文…</td>
///   </table>
/// </div>
/// 作者:<div class="pi"> … <strong><a href="space-uid-1001.html" class="xi2">示例作者</a></strong>
/// 头像:<div class="avatar"><a class="avtm"><img src="./data/avatar/..."></div>
/// 时间:<em id="authorposton1001">发表于 2026-01-01 12:00</em>
/// 楼层:<a id="postnum1001">N#</a>(文本可能为空或"沙发",回退用序号)
/// 说明:<i class="pstatus">本帖最后由 … 编辑</i> / 补充内容
/// 评分:<dl id="ratelog_{pid}" class="rate"> → table.ratl 表头汇总 + tbody.ratl_l 明细
/// 点评:<div id="comment_{pid}" class="cm"> → .pstl 条目中的作者、头像与正文
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../core/chh_urls.dart';
import '../models/models.dart';
import 'content_walker.dart';
import 'poll_parser.dart';
import 'dom_utils.dart';
import 'post_action_parser.dart';
import 'saved_times.dart';

/// [savedAt] 是这页存下的时刻:给了就按它换算相对时间(读馆藏用)。
ThreadDetail parseThread(
  String html, {
  required int tid,
  int fallbackPage = 1,
  DateTime? savedAt,
}) {
  final doc = html_parser.parse(html);
  if (savedAt != null) settleRelativeTimes(doc, savedAt);
  return parseThreadDocument(doc, html, tid: tid, fallbackPage: fallbackPage);
}

ThreadDetail parseThreadDocument(
  dom.Document doc,
  String html, {
  required int tid,
  int fallbackPage = 1,
}) {
  throwIfMessagePage(doc);

  final title =
      (doc.getElementById('thread_subject')?.text.trim().isNotEmpty ?? false)
      ? doc.getElementById('thread_subject')!.text.trim()
      : _titleFromHead(doc);

  final posts = <Post>[];
  final tables = doc.querySelectorAll('table[id]');
  final seen = <int>{};
  for (final table in tables) {
    final pid = int.tryParse((table.id).replaceFirst(RegExp(r'^pid'), ''));
    if (pid == null || !table.id.startsWith('pid') || !seen.add(pid)) continue;

    final authorLink =
        table.querySelector('.authi strong a') ??
        table.querySelectorAll('a[href*="space-uid"]').firstOrNull;
    final author = authorLink?.text.trim() ?? '';
    if (author.isEmpty) continue; // 楼层被删除/隐藏时没有作者,跳过

    final authorUid = ChhUrls.uidFromUrl(authorLink?.attributes['href'] ?? '');

    final avatarRaw = avatarSrcOf(table.querySelector('div.avatar img'));
    final avatarUrl = avatarRaw == null ? null : ChhUrls.absolutize(avatarRaw);

    final timeRaw =
        table
            .querySelector('em[id^="authorposton"]')
            ?.text
            .replaceFirst(RegExp(r'^发表于\s*'), '')
            .trim() ??
        '';

    final floorLabel = (table.querySelector('a[id^="postnum"]')?.text ?? '')
        .replaceAll(RegExp(r'\s+'), '');
    final parsedFloor = floorLabel == '楼主'
        ? 1
        : int.tryParse(
            RegExp(
                  r'^(?:第)?([1-9]\d*)(?:#|楼)?$',
                ).firstMatch(floorLabel)?.group(1) ??
                '',
          );
    final floorIsKnown = parsedFloor != null && parsedFloor > 0;
    final floor = floorIsKnown ? parsedFloor : posts.length + 1;

    final message = table.querySelector('td[id^="postmessage_"]');
    final groupLink = table
        .querySelectorAll('.favatar > p > em > a[href*="ac=usergroup"]')
        .where((link) => _belongsToPost(link, table, exclude: message))
        .firstOrNull;
    final groupUri = Uri.tryParse(groupLink?.attributes['href'] ?? '');
    final groupId = int.tryParse(groupUri?.queryParameters['gid'] ?? '');
    final groupName = groupLink?.text.trim();
    final locked = message == null ? table.querySelector('.pct .locked') : null;
    final notes = <PostNote>[];
    final content = _postContent(table, message, locked, tid, notes);

    posts.add(
      Post(
        pid: pid,
        floor: floor,
        floorIsKnown: floorIsKnown,
        author: author,
        authorUid: authorUid,
        authorGroupId: groupId != null && groupId > 0 ? groupId : null,
        authorGroupName: groupName == null || groupName.isEmpty
            ? null
            : groupName,
        avatarUrl: avatarUrl,
        timeRaw: timeRaw,
        time: ChhUrls.parseTime(timeRaw),
        content: content,
        lock: locked == null
            ? null
            : PostLock(
                text: cleanLockedText(locked),
                needsPassword:
                    locked.querySelector('input[id^="postpw_"]') != null,
              ),
        notes: notes,
        // 评分与点评挂在楼层容器上,不在正文单元格里
        rating: _ratingOf(doc, tid, pid),
        comments: _commentsOf(doc, pid),
        actions: parsePostActionCapabilities(table, tid: tid, pid: pid),
      ),
    );
  }

  return ThreadDetail(
    tid: tid,
    poll: fallbackPage == 1 ? parseThreadPollDocument(doc, tid: tid) : null,
    cookiePrefix: RegExp(
      r"cookiepre\s*=\s*'([^']*)'",
    ).firstMatch(html)?.group(1),
    fid: _forumId(doc, tid),
    forumName: _forumName(doc),
    title: title,
    posts: posts,
    viewCount: _threadCount(doc, '查看'),
    replyCount: _threadCount(doc, '回复'),
    favoriteCount: _favoriteCount(doc, tid),
    page: parsePager(doc, fallbackPage: fallbackPage),
  );
}

int? _favoriteCount(dom.Document doc, int tid) {
  for (final action in doc.querySelectorAll('a#k_favorite')) {
    var inContent = false;
    for (var node = action.parent; node != null; node = node.parent) {
      if (node.id.startsWith('postmessage_') ||
          node.classes.contains('sign') ||
          node.classes.contains('quote')) {
        inContent = true;
        break;
      }
    }
    if (inContent) continue;
    final uri = Uri.tryParse(
      ChhUrls.absolutize(action.attributes['href'] ?? ''),
    );
    final q = uri?.queryParameters;
    if (uri?.host != 'www.chiphell.com' && uri?.host != 'chiphell.com') {
      continue;
    }
    if (uri?.path != '/home.php' ||
        q?['mod'] != 'spacecp' ||
        q?['ac'] != 'favorite' ||
        q?['type'] != 'thread' ||
        q?['id'] != '$tid') {
      continue;
    }
    final raw = action.querySelector('#favoritenumber')?.text.trim();
    if (raw == null) continue;
    if (raw.isEmpty) return 0;
    if (RegExp(r'^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$').hasMatch(raw)) {
      return int.tryParse(raw.replaceAll(',', ''));
    }
  }
  return null;
}

/// Only the thread header may provide totals; post text and rating counts cannot.
int? _threadCount(dom.Document doc, String label) {
  for (final header in doc.querySelectorAll(
    '#postlist .hm, #postlist td.pls.ptn.pbn',
  )) {
    var insidePost = false;
    for (var node = header; node.parent != null; node = node.parent!) {
      if (node.id.startsWith('postmessage_') ||
          (node.localName == 'table' &&
              RegExp(r'^pid\d+$').hasMatch(node.id))) {
        insidePost = true;
        break;
      }
    }
    if (insidePost) continue;
    final match = RegExp(
      '$label\\s*[:：]\\s*([0-9]+(?:,[0-9]{3})*)(?![0-9,.万千wWkK])',
    ).firstMatch(header.text);
    if (match != null) return int.tryParse(match[1]!.replaceAll(',', ''));
  }
  return null;
}

List<ContentBlock> _postContent(
  dom.Element table,
  dom.Element? message,
  dom.Element? locked,
  int tid,
  List<PostNote> notes,
) {
  // 正文先按原顺序解析；整楼锁定时不从正文外补回图片。
  final blocks = message == null
      ? <ContentBlock>[]
      : parseContentBlocks(message, threadId: tid, notes: notes);
  if (locked != null) return blocks;
  final seenUrls = blocks.whereType<ImageBlock>().map((b) => b.url).toSet();
  final seenIds = <int>{};
  // 只让当前楼层已解析且可见的正文图片占用身份，引用和受限节点不参与。
  for (final image
      in message?.querySelectorAll('img[aid], img[id^="aimg_"]') ??
          <dom.Element>[]) {
    if (!_belongsToPost(image, table)) continue;
    final id = _attachmentId(image);
    final block = parseAttachmentImage(image);
    if (id != null && block != null && seenUrls.contains(block.url)) {
      seenIds.add(id);
    }
  }

  // 只取附件图片区，排除附件说明、下载链接及楼层其余装饰图片。
  for (final image in table.querySelectorAll(
    '.pct > .pcb > .t_fsz > .pattl '
    'dl.tattl.attm > dd .savephotop img[id^="aimg_"]',
  )) {
    // 嵌套楼层与正文内附件由各自的解析入口负责。
    if (!_belongsToPost(image, table, exclude: message)) continue;
    final block = parseAttachmentImage(image);
    if (block == null) continue;
    final id = _attachmentId(image);
    // 可见的同一附件可能有多个地址；即使不追加，也登记其身份与地址别名。
    final duplicateId = id != null && !seenIds.add(id);
    final duplicateUrl = !seenUrls.add(block.url);
    // 去重只影响新增部分，不改变正文内刻意重复的图片。
    if (!duplicateId && !duplicateUrl) blocks.add(block);
  }
  return blocks;
}

bool _belongsToPost(
  dom.Element image,
  dom.Element table, {
  dom.Element? exclude,
}) {
  // 先确认最近的楼层归属，避免嵌套楼层占用外层楼层的附件身份。
  for (var parent = image.parent; parent != null; parent = parent.parent) {
    if (parent == table) return true;
    if (parent == exclude ||
        (parent.localName == 'table' && parent.id.startsWith('pid'))) {
      return false;
    }
  }
  return false;
}

int? _attachmentId(dom.Element image) {
  // 仅接受正十进制身份；两种有效标记互相冲突时不推断同一附件。
  int? positiveId(String raw) {
    if (!RegExp(r'^[0-9]+$').hasMatch(raw)) return null;
    final value = int.tryParse(raw);
    return value != null && value > 0 ? value : null;
  }

  final aid = positiveId((image.attributes['aid'] ?? '').trim());
  final id = positiveId(
    RegExp(r'^aimg_([0-9]+)$').firstMatch(image.id)?.group(1) ?? '',
  );
  if (aid != null && id != null && aid != id) return null;
  return aid ?? id;
}

/// 回复表单比导航更具体：必须是当前帖子的 reply action，避免误取正文
/// 里其他版块或其他帖子的链接。游客页没有可用表单时再读面包屑。
int? _forumId(dom.Document doc, int tid) {
  final base = Uri.parse(ChhUrls.base);
  for (final form in doc.querySelectorAll(
    '#fastpostform[action], #postform[action]',
  )) {
    final action = Uri.tryParse(form.attributes['action'] ?? '');
    if (action == null) continue;
    final url = base.resolveUri(action);
    final query = url.queryParameters;
    if (url.host != base.host ||
        !url.path.endsWith('/forum.php') ||
        query['mod'] != 'post' ||
        query['action'] != 'reply' ||
        int.tryParse(query['tid'] ?? '') != tid) {
      continue;
    }
    final fid = int.tryParse(query['fid'] ?? '');
    if (fid != null && fid > 0) return fid;
  }

  // 嵌套版块取最深的一项；只看站点导航，不扫描用户发布的正文。
  for (final link in doc.querySelectorAll('#pt a[href]').reversed) {
    final href = Uri.tryParse(link.attributes['href'] ?? '');
    if (href == null) continue;
    final url = base.resolveUri(href);
    if (url.host != base.host) continue;
    final isForum =
        RegExp(r'/forum-\d+-\d+\.html$').hasMatch(url.path) ||
        (url.path.endsWith('/forum.php') &&
            url.queryParameters['mod'] == 'forumdisplay');
    if (!isForum) continue;
    final fid = ChhUrls.fidFromUrl(url.toString());
    if (fid != null && fid > 0) return fid;
  }
  return null;
}

/// 面包屑里最深的版块链接文字:嵌套版块显示子版块,不显示分区
String? _forumName(dom.Document doc) {
  for (final link in doc.querySelectorAll('#pt a[href]').reversed) {
    final href = link.attributes['href'] ?? '';
    if (!RegExp(r'(^|/)forum-\d+-\d+\.html$').hasMatch(href) &&
        !(href.contains('mod=forumdisplay') && href.contains('fid='))) {
      continue;
    }
    final name = cleanText(link.text);
    if (name.isNotEmpty) return name;
  }
  return null;
}

/// 评分:表头是汇总项,tbody.ratl_l 每行一条明细
PostRating? _ratingOf(dom.Document doc, int tid, int pid) {
  final box = doc.querySelector('#ratelog_$pid');
  if (box == null) return null;

  final summary = <String>[];
  for (final th in box.querySelectorAll('table.ratl th')) {
    final text = th.text.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trim();
    // 「收起 理由」是操作列,不是汇总
    if (text.isEmpty || text.contains('收起') || text == '理由') continue;
    summary.add(text);
  }

  final entries = <RatingEntry>[];
  for (final tr in box.querySelectorAll('tbody.ratl_l tr')) {
    final cells = tr.querySelectorAll('td');
    if (cells.length < 2) continue;
    // 这一格里有两个指向同一用户的链接,第一个包的是头像图片、没有文字,
    // 直接取 querySelector 会得到空名字
    final link =
        cells[0]
            .querySelectorAll('a[href*="space-uid"]')
            .where((a) => a.text.trim().isNotEmpty)
            .firstOrNull ??
        cells[0].querySelector('a[href*="space-uid"]');
    final user = link?.text.trim().isNotEmpty == true
        ? link!.text.trim()
        : cells[0].text.trim();
    if (user.isEmpty) continue;
    final avatarRaw = avatarSrcOf(
      cells[0].querySelector('img.user_avatar') ??
          cells[0].querySelector('img'),
    );
    entries.add(
      RatingEntry(
        user: user,
        uid: ChhUrls.uidFromUrl(link?.attributes['href'] ?? ''),
        avatarUrl: avatarRaw == null ? null : ChhUrls.absolutize(avatarRaw),
        // 分值保留站点原文,不自行解析正负与单位
        score: cells[1].text.replaceAll(RegExp(r'\s+'), ' ').trim(),
        reason: cells.length > 2
            ? cells[2].text.replaceAll(RegExp(r'\s+'), ' ').trim()
            : null,
      ),
    );
  }

  Uri? detailsUrl;
  final scope = doc.getElementById('post_$pid') ?? box.parent ?? box;
  for (final link in [
    ...box.querySelectorAll('a[href]'),
    ...scope.querySelectorAll('a[href]'),
  ]) {
    final href = Uri.tryParse(link.attributes['href'] ?? '');
    if (href == null) continue;
    final uri = Uri.parse('${ChhUrls.base}/').resolveUri(href);
    if (ChhUrls.isViewRatings(uri, tid: tid, pid: pid)) {
      detailsUrl = uri;
      break;
    }
  }
  final rating = PostRating(
    summary: summary,
    entries: entries,
    tid: tid,
    pid: pid,
    detailsUrl: detailsUrl ?? ChhUrls.viewRatings(tid, pid),
  );
  return rating.isEmpty ? null : rating;
}

/// 点评
///
/// 作者链接前可能有无文字的头像链接,优先选有文字的用户链接。
List<PostComment> _commentsOf(dom.Document doc, int pid) {
  final box = doc.querySelector('#comment_$pid');
  if (box == null) return const [];

  final out = <PostComment>[];
  for (final item in box.children) {
    final action = item.querySelector('a.cm-act[href]');
    final rpid = Uri.tryParse(
      action?.attributes['href'] ?? '',
    )?.queryParameters['rpid'];
    final replyLink = item.querySelector('.cm-to a[href]');
    final replyUid = ChhUrls.uidFromUrl(replyLink?.attributes['href'] ?? '');
    final replyTitle = replyLink?.attributes['title']?.trim();
    final replyText = replyLink?.text.trim() ?? '';
    final replyAuthor =
        (replyTitle?.isNotEmpty == true ? replyTitle! : replyText)
            .replaceFirst(RegExp(r'^@'), '')
            .trim();
    final links = item.querySelectorAll(
      'a[href*="space-uid"], a[href*="uid="]',
    );
    final link =
        links.where((a) => a.text.trim().isNotEmpty).firstOrNull ??
        links.firstOrNull;
    if (link == null) continue;

    final avatarRaw = avatarSrcOf(
      item.querySelector('img.user_avatar') ?? item.querySelector('img'),
    );
    final time = item.querySelectorAll('.xg1').lastOrNull;
    final timeText = time?.nodes
        .where((node) => node.nodeType != dom.Node.ELEMENT_NODE)
        .map((node) => node.text ?? '')
        .join(' ');
    final clone = item.clone(true);
    for (final drop in clone.querySelectorAll(
      'a[href*="space-uid"], a[href*="uid="], .cm-to, .xg1',
    )) {
      drop.remove();
    }
    final text = clone.text.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trim();
    if (text.isEmpty) continue;

    out.add(
      PostComment(
        author: link.text.trim(),
        uid: ChhUrls.uidFromUrl(link.attributes['href'] ?? ''),
        avatarUrl: avatarRaw == null ? null : ChhUrls.absolutize(avatarRaw),
        text: text,
        timeRaw: (timeText ?? time?.text.trim() ?? '')
            .trim()
            .replaceFirst(RegExp(r'^发表于\s*'), '')
            .trim(),
        id: rpid,
        replyToAuthor: replyAuthor.isEmpty ? null : replyAuthor,
        replyToUid: replyUid,
      ),
    );
  }
  return out;
}

String _titleFromHead(dom.Document doc) {
  final t = doc.head?.querySelector('title')?.text ?? '';
  // "标题 - Chiphell - 分享与交流用户体验"
  final i = t.indexOf(' - Chiphell');
  return (i > 0 ? t.substring(0, i) : t).trim();
}
