/// 存下的页面里的相对时间(「20 分钟前」「昨天 21:14」),按存下的时刻落成日期。
///
/// 只给馆藏用:论坛页面在线读的时候,相对时间本来就是对的。
library;

import 'package:html/dom.dart' as dom;

import '../core/display_time.dart';

const _token =
    r'(?:刚刚|半小时前|\d+[\s\u00a0]*(?:秒|分钟|小时|天)前'
    r'|(?:今天|昨天|前天)[\s\u00a0]+\d{1,2}:\d{2}(?::\d{2})?)';
final _relative = RegExp(_token);
final _whole = RegExp('^$_token\$');
// 编辑记录里只认「于 … 编辑」那一处,用户名里的字样不动。
final _editedAt = RegExp('$_token(?=[\\s\\u00a0]*编辑)');
final _absolute = RegExp(
  r'^(\d{4}-\d{1,2}-\d{1,2}(?: \d{1,2}:\d{2})?)(?::\d{2})?$',
);

void settleRelativeTimes(dom.Document doc, DateTime savedAt) {
  // Discuz 把绝对时间放在外层 span 的 title 里,有就直接用。
  for (final span in doc.querySelectorAll('span[title]')) {
    final title = _absolute.firstMatch(span.attributes['title']!.trim())?[1];
    // 换成文字节点:点评的时间只认直接写在里面的字。
    if (title != null && _whole.hasMatch(span.text.trim())) {
      span.replaceWith(dom.Text(title));
    }
  }
  String settle(Match match) {
    final at = parseSiteTime(
      match[0]!.replaceAll(RegExp(r'[\s\u00a0]+'), ' '),
      now: savedAt,
    );
    if (at == null) return match[0]!;
    String two(int n) => '$n'.padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }

  void rewrite(dom.Node node, RegExp pattern) {
    if (node is dom.Text) {
      final text = node.data.replaceAllMapped(pattern, settle);
      if (text != node.data) node.data = text;
      return;
    }
    for (final child in node.nodes) {
      rewrite(child, pattern);
    }
  }

  // 没有 title 的时间节点。
  for (final node in doc.querySelectorAll(
    'em[id^="authorposton"], [id^="comment_"] .xg1',
  )) {
    rewrite(node, _relative);
  }
  for (final node in doc.querySelectorAll('.pstatus')) {
    rewrite(node, _editedAt);
  }
}
