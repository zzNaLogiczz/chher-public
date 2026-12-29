/// 导出前把存下的页面里和当前账号有关的东西剥掉。
///
/// 只留解析器读内容要用的 '#wp':顶栏账号区、页脚、脚本、回复框都不带走,
/// formhash 和附件地址里的账号 UID 抹掉。
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

final _formhash = RegExp(r'formhash(?:=|%3[Dd])[0-9A-Za-z]+');
// 只有解出来是那五段的才改,图片用的数字 aid 原样。
final _attachment = RegExp(r'([?&](?:amp;)?aid=)([A-Za-z0-9+/=%_-]+)');

/// 附件的 aid 是 base64 的「aid|校验|时间|当前账号 uid|tid」:只留 aid 和 tid。
String _cleanAid(String value) {
  try {
    final plain = utf8.decode(
      base64.decode(base64.normalize(Uri.decodeComponent(value))),
    );
    final parts = plain.split('|');
    if (parts.length != 5) return value;
    return Uri.encodeComponent(
      base64.encode(utf8.encode('${parts[0]}|||0|${parts[4]}')),
    );
  } catch (_) {
    return value;
  }
}

/// 网址、正文里出现的账号参数。页面和清单里的网址用同一条规则,图才对得上。
String museumCleanText(String text) => text
    .replaceAll(_formhash, 'formhash=')
    .replaceAllMapped(_attachment, (m) => '${m[1]}${_cleanAid(m[2]!)}');

String museumSanitizePage(String html) {
  final doc = html_parser.parse(html);
  final wrap = doc.querySelector('#wp');
  final body = wrap ?? doc.body!;
  for (final node in body.querySelectorAll(
    'script, noscript, style, #f_pst, #fastpostform, #toptb, #hd, #um, #ft, '
    '#qmenu_menu, #append_parent, input[name="formhash"], input[name="hash"]',
  )) {
    node.remove();
  }
  // 账号自己的下拉菜单(积分、提醒)有时挂在楼层列表外面。
  final posts = body.querySelector('#postlist');
  for (final menu in body.querySelectorAll(r'[id$="_menu"]')) {
    var parent = menu.parent;
    while (parent != null && parent != posts) {
      parent = parent.parent;
    }
    if (parent == null) menu.remove();
  }
  final out = dom.Document.html(
    '<!DOCTYPE html><html><head><meta charset="utf-8"><title></title></head>'
    '<body></body></html>',
  );
  out.querySelector('title')!.text = doc.querySelector('title')?.text ?? '';
  if (wrap != null) {
    out.body!.append(wrap);
  } else {
    out.body!.nodes.addAll(List.of(body.nodes));
  }
  return museumCleanText(out.outerHtml);
}
