/// 正文 DOM → ContentBlock 列表
///
/// Discuz 正文(td#postmessage_XXX)的关键形态:
/// - 图片:<img zoomfile="..." file="..." src="占位图"> —— 真实地址优先取 zoomfile/file
/// - 引用:<div class="quote"><blockquote>...</blockquote></div>,首部有 <blockquote>xxx 发表于 ...
/// - 段落边界:p / br / div / li / tr;论坛表情留在行内,站点图标丢弃
/// - 链接:帖子、文章、B 站视频变成段落后的卡片,其余留在句子里可点(规则见 link_target.dart)
library;

import 'package:html/dom.dart' as dom;

import '../core/chh_urls.dart';
import '../core/link_target.dart';
import '../models/models.dart';
import '../models/quote_presentation.dart';
import '../data/thread_quote_matcher.dart';
import 'dom_utils.dart';
import 'post_note_parser.dart';

part 'content_formatting.dart';

const _skipTags = {'script', 'style', 'svg', 'button'};
const _skipClasses = {
  'fico-image', 'fico-thread', 'showcontent', 'tdpre', 'jammer',
  // 附件说明挂在图片的悬浮提示里(文件名、大小、下载次数、上传时间),
  // 页面上本来就是 display:none,不该出现在正文
  'aimg_tip', 'tip_horn', 'attach_nopermission', 'attach_tips',
};
const _paragraphTags = {
  'p',
  'br',
  'div',
  'li',
  'tr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'table',
};

/// [threadId] 限定论坛正文解析上下文，不用于补造引文缺失的目标 TID。
/// 显式跨帖引用仍保留原目标，聚合层需另行校验是否属于当前主题。
/// 门户沿用原有的纯文段落规则，可通过 [richText] 关闭论坛排版。
List<ContentBlock> parseContentBlocks(
  dom.Element root, {
  int? threadId,
  List<PostNote>? notes,
  bool richText = true,
}) => _BlockWalker(
  threadId: threadId,
  insideQuote: false,
  notes: notes,
  richText: richText,
).run(root);

/// 只用于正文外附件；在原 DOM 上检查祖先，避免复制节点后丢失权限边界。
ImageBlock? parseAttachmentImage(dom.Element image) {
  if (image.localName != 'img') return null;
  const excluded = {'locked', 'quote', 'avatar', 'medal', 'sign', 'rate', 'cm'};
  for (dom.Element? node = image; node != null; node = node.parent) {
    final style = (node.attributes['style'] ?? '')
        .replaceAll(RegExp(r'\s+'), '')
        .toLowerCase();
    if (_skipTags.contains(node.localName) ||
        node.classes.any(_skipClasses.contains) ||
        node.classes.any(excluded.contains) ||
        _isQuote(node) ||
        _isHidden(node) ||
        node.attributes.containsKey('hidden') ||
        node.attributes['aria-hidden'] == 'true' ||
        style.contains('display:none') ||
        style.contains('visibility:hidden')) {
      return null;
    }
  }
  if (smileyUrl(image) != null) return null;
  // 与正文共用懒加载优先级及地址标准化，不把文件类型图标当成附件图。
  final url = _imageUrl(image);
  if (url == null ||
      url.contains('static/image/filetype/') ||
      url.contains('static/image/smiley/')) {
    return null;
  }
  return _imageBlock(image, url);
}

// zoomfile/file select the source URL; dimensions must come from explicit metadata.
ImageBlock _imageBlock(dom.Element image, String url) {
  double? dimension(String name) {
    final raw = image.attributes[name] ?? image.attributes['data-$name'];
    final attribute = double.tryParse(raw ?? '');
    if (attribute != null && attribute.isFinite && attribute > 0) {
      return attribute;
    }
    final css = RegExp(
      '(?:^|;)\\s*$name\\s*:\\s*([0-9.]+)px(?:\\s*;|\\s*\$)',
      caseSensitive: false,
    ).firstMatch(image.attributes['style'] ?? '');
    final value = double.tryParse(css?.group(1) ?? '');
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  var width = dimension('width');
  var height = dimension('height');
  if (width == null || height == null) {
    final id = image.id;
    var root = image;
    while (root.parent != null) {
      root = root.parent!;
    }
    final menu = RegExp(r'^aimg_[0-9]+$').hasMatch(id)
        ? root.querySelector('#${id}_menu')
        : null;
    final size = RegExp(r'(\d+)\s*[x×]\s*(\d+)').firstMatch(menu?.text ?? '');
    if (size != null) {
      width = double.parse(size.group(1)!);
      height = double.parse(size.group(2)!);
    }
  }
  return ImageBlock(url, width: width, height: height);
}

/// 裸网址只取 RFC 3986 允许的 ASCII 字符,紧跟的中文不会被吞进去
final _bareUrl = RegExp(r"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+");

/// 句末标点和不成对的右括号属于句子,不属于网址
String _trimUrl(String url) {
  var out = url;
  while (out.isNotEmpty) {
    final last = out[out.length - 1];
    final unpaired =
        last == ')' && '('.allMatches(out).length < ')'.allMatches(out).length;
    if (!'.,;:!?\''.contains(last) && !unpaired) break;
    out = out.substring(0, out.length - 1);
  }
  return out;
}

final _urlText = RegExp(r'^(?:https?://|www\.)\S+$');
final _space = RegExp(r'[\s\u00a0]+');

class _ContentList {
  final bool ordered;
  final int depth;
  int next;
  bool started = false;

  _ContentList({
    required this.ordered,
    required this.depth,
    required this.next,
  });
}

class _BlockWalker {
  final int? threadId;

  /// 引用是摘录:里面的链接只留文字,不出卡片也不可点
  final bool insideQuote;

  final List<PostNote>? notes;
  final bool richText;

  _BlockWalker({
    required this.threadId,
    required this.insideQuote,
    required this.richText,
    this.notes,
  });

  final out = <ContentBlock>[];
  final _buf = StringBuffer();
  // 表情、链接与文字是穿插的,所以按内联片段收集,不能像图片那样单独成块
  final _inline = <InlineNode>[];
  var _hasInline = false;
  InlineStyle? _style;
  ContentAlignment? _alignment;
  _ContentList? _list;
  int _listDepth = 0;
  String? _listMarker;
  LinkTarget? _anchor;
  bool _cardLabel = false;

  /// 本段有没有卡片之外的内容;只有卡片链接的段落整段由卡片替代
  var _hasOther = false;

  /// 本段结束时追加在段落后面的卡片
  ///
  /// inline 的来自正文里的站内链接:这一楼只要还有别的文字，它们就留在文字里
  /// 可点，不再另出卡片;整楼只有链接时才换成卡片。B 站嵌入播放器始终是卡片。
  final _cards = <({ContentBlock block, String key, bool inline})>[];

  /// 本楼(引用之外)有没有链接以外的文字
  var _postHasText = false;

  /// 只有站内链接的段落在 [out] 里的位置，及整楼无文字时换上的卡片
  final _linkParagraphs =
      <int, List<({ContentBlock block, String key, bool inline})>>{};

  /// 同一楼层同一目标只出一张卡片
  final _seen = <String>{};

  List<ContentBlock> run(dom.Element root, {String? quoteSource}) {
    if (richText) {
      final css = _declarations(root.attributes['style']);
      _style = _formattedStyle(root, null, css);
      _alignment =
          _textAlignment(css['text-align']) ??
          _textAlignment(root.attributes['align']);
    }
    _walkChildren(root);
    _flush();
    _cardsForLinkOnlyPost();
    if (richText) {
      _normalizeFontSizes(out, quoteSource);
      _normalizeFontFaces(out, quoteSource);
    }
    return out;
  }

  void _walkChildren(dom.Element parent) {
    for (var i = 0; i < parent.nodes.length; i++) {
      final supplement = notes != null && !insideQuote
          ? parseSupplementSiblings(parent.nodes, i)
          : null;
      if (supplement != null) {
        _flush();
        notes!.add(supplement.note);
        i = supplement.end;
      } else {
        _walk(parent.nodes[i]);
      }
    }
  }

  void _pushText() {
    final t = _buf.toString();
    if (t.isNotEmpty) {
      final anchor = _anchor;
      if (anchor != null) {
        _inline.add(InlineLink(t, anchor, style: _style));
        _hasInline = true;
      } else {
        _inline.add(InlineText(t, style: _style));
        _hasInline |= _style != null;
      }
    }
    _buf.clear();
  }

  void _write(String text, {bool other = true}) {
    _buf.write(text);
    if (other && text.trim().isNotEmpty) _hasOther = true;
  }

  void _flush() {
    _pushText();
    final inlineCards = [
      for (final card in _cards)
        if (card.inline) card,
    ];
    // 只有站内链接的段落先留成可点的文字，整楼读完再决定是否换成卡片
    final linkOnly = !_hasOther && inlineCards.isNotEmpty;
    var linkParagraph = false;
    if (_hasOther || linkOnly) {
      final nodes = _hasInline ? _trimInline(_inline) : const <InlineNode>[];
      final text = _normalize(
        (_hasInline ? nodes : _inline)
            .map(
              (e) => switch (e) {
                InlineText(:final text) => text,
                InlineLink(:final text) => text,
                InlineSmiley() => '',
              },
            )
            .join(),
      );
      // Empty paragraphs (including consecutive br) do not produce blocks.
      if (text.isNotEmpty || nodes.isNotEmpty) {
        final list = _list;
        final listStart = _listDepth > 0 && list != null && !list.started;
        out.add(
          TextBlock(
            text,
            nodes: nodes,
            alignment: _alignment,
            listMarker: _listMarker,
            listDepth: _listDepth,
            listStart: listStart,
          ),
        );
        if (listStart) list.started = true;
        _listMarker = null;
        if (linkOnly) {
          _linkParagraphs[out.length - 1] = inlineCards;
          linkParagraph = true;
        }
      }
      if (_hasOther) _postHasText = true;
    }
    for (final card in _cards) {
      if (card.inline && (_hasOther || linkParagraph)) continue;
      if (_seen.add(card.key)) out.add(card.block);
    }
    _cards.clear();
    _inline.clear();
    _hasInline = false;
    _hasOther = false;
  }

  /// 整楼没有别的文字、只有站内链接时，链接段落换回卡片
  void _cardsForLinkOnlyPost() {
    if (_postHasText || _linkParagraphs.isEmpty) return;
    final rebuilt = <ContentBlock>[];
    for (var i = 0; i < out.length; i++) {
      final cards = _linkParagraphs[i];
      if (cards == null) {
        rebuilt.add(out[i]);
        continue;
      }
      for (final card in cards) {
        if (_seen.add(card.key)) rebuilt.add(card.block);
      }
    }
    out
      ..clear()
      ..addAll(rebuilt);
  }

  /// 帖子、文章、视频变成段落后的卡片;重复目标只保留第一张
  void _addCard(LinkTarget target, String label, {bool inline = false}) {
    _cards.add((
      block: switch (target) {
        BilibiliVideo() => BilibiliBlock(target),
        _ => SiteLinkBlock(target, label: label),
      },
      key: target.key,
      inline: inline,
    ));
  }

  /// [other] 为假时链接本身不算段落里的文字,单独成段仍可换成卡片
  void _addInlineLink(String text, LinkTarget target, {bool other = true}) {
    _pushText();
    _inline.add(InlineLink(text, target, style: _style));
    _hasInline = true;
    if (other) _hasOther = true;
  }

  void _walk(dom.Node node) {
    if (node is dom.Text) {
      if (insideQuote || _anchor != null || _cardLabel) {
        _write(node.text, other: !_cardLabel);
      } else {
        _walkText(node.text);
      }
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName?.toLowerCase() ?? '';
    // 站点把 B 站视频渲染成一段写入播放器 iframe 的脚本,其余脚本照旧丢弃
    if ((tag == 'script' || tag == 'iframe') && !insideQuote) {
      final video = bilibiliFromEmbed(
        tag == 'script' ? node.text : node.attributes['src'] ?? '',
      );
      if (video != null) _addCard(video, '');
      return;
    }
    if (_skipTags.contains(tag)) return;
    if (node.classes.any(_skipClasses.contains)) return;
    // 页面上隐藏的内容一律不进正文
    if (_isHidden(node)) return;

    if (node.classes.contains('locked')) {
      _flush();
      final text = cleanLockedText(node);
      if (text.isNotEmpty) {
        out.add(QuoteBlock([TextBlock(text)], isNotice: true));
      }
      return;
    }
    if (notes != null && !insideQuote && !_isQuote(node)) {
      final note = parsePostNoteElement(node);
      if (note != null) {
        _flush();
        notes!.add(note);
        return;
      }
    }
    if (tag == 'img') return _walkImage(node);
    if (_isQuote(node)) return _walkQuote(node, tag);
    if (richText && tag == 'hr') {
      _flush();
      out.add(const DividerBlock());
      return;
    }
    final css = richText
        ? _declarations(node.attributes['style'])
        : const <String, String>{};
    final alignment = richText
        ? _textAlignment(css['text-align']) ??
              (_paragraphTags.contains(tag)
                  ? _textAlignment(node.attributes['align'])
                  : null)
        : null;
    final isList = richText && (tag == 'ul' || tag == 'ol');
    final paragraph =
        _paragraphTags.contains(tag) || alignment != null || isList;
    if (paragraph) _flush();
    if (tag == 'br') return;
    final previousStyle = _style;
    final previousAlignment = _alignment;
    final style = richText ? _formattedStyle(node, previousStyle, css) : null;
    final styleChanged = !identical(style, previousStyle);
    if (styleChanged) {
      _pushText();
      _style = style;
    }
    if (alignment != null) _alignment = alignment;

    final list = _list;
    if (isList) {
      final ordered =
          tag == 'ol' ||
          node.attributes['type']?.trim() == '1' ||
          node.classes.contains('litype_1');
      _list = _ContentList(
        ordered: ordered,
        depth: (list?.depth ?? 0) + 1,
        next: int.tryParse(node.attributes['start'] ?? '') ?? 1,
      );
      // X5 inserts whitespace and br directly under ul, including before li.
      _walkChildren(node);
      _flush();
      _list = list;
    } else if (tag == 'li' && list != null) {
      final previousMarker = _listMarker;
      final previousDepth = _listDepth;
      _listDepth = list.depth;
      if (list.ordered) {
        list.next = int.tryParse(node.attributes['value'] ?? '') ?? list.next;
        _listMarker = '${list.next++}.';
      } else {
        _listMarker = '•';
      }
      _walkChildren(node);
      _flush();
      _listMarker = previousMarker;
      _listDepth = previousDepth;
    } else if (tag != 'a' || insideQuote || !_walkAnchor(node)) {
      _walkChildren(node);
    }

    if (paragraph) _flush();
    if (styleChanged) {
      _pushText();
      _style = previousStyle;
    }
    _alignment = previousAlignment;
  }

  void _walkImage(dom.Element node) {
    // 表情留在行内,不能当成独立图片块,否则一句话会被表情切碎
    final smiley = smileyUrl(node);
    if (smiley != null) {
      _pushText();
      _inline.add(InlineSmiley(smiley));
      _hasInline = true;
      _hasOther = true;
      return;
    }
    _flush();
    final url = _imageUrl(node);
    if (url != null) out.add(_imageBlock(node, url));
  }

  /// 引用块:整块转 QuoteBlock,内部递归解析
  void _walkQuote(dom.Element node, String tag) {
    _flush();
    final inner = tag == 'blockquote'
        ? node
        : (node.children
                  .where((child) => child.localName == 'blockquote')
                  .firstOrNull ??
              node);
    final source = _quoteSource(node);
    final children = _BlockWalker(
      threadId: threadId,
      insideQuote: true,
      richText: richText,
    ).run(inner, quoteSource: source);
    // 外框只能包住这一段引用，不能丢弃其他片段后把多引用当成唯一证据。
    final singleQuote =
        identical(node, inner) ||
        node.nodes.every(
          (child) =>
              identical(child, inner) ||
              child is dom.Element && child.localName == 'br' ||
              child is dom.Text && child.text.trim().isEmpty,
        );
    out.add(
      QuoteBlock(
        children,
        source: source,
        reference: insideQuote || threadId == null
            ? null
            : _quoteReference(inner),
        unlinkedEvidence:
            insideQuote ||
                !singleQuote ||
                threadId == null ||
                node.querySelector('a') != null
            ? null
            : _unlinkedQuoteEvidence(inner, children, threadId!),
      ),
    );
  }

  /// 处理了返回 true;包着图片或不是可打开的链接时返回 false,按普通元素继续走
  bool _walkAnchor(dom.Element node) {
    if (node.querySelector('img') != null) return false;
    final target = classifyLink(node.attributes['href'] ?? '');
    if (target == null) return false;
    final text = _normalize(
      richText && node.children.isNotEmpty
          ? _visibleAnchorText(node)
          : node.text,
    );
    final isUrlText = _urlText.hasMatch(text);
    switch (target) {
      case ThreadLink() || ArticleLink() || BilibiliVideo():
        // 作者自己写了链接文字时按文字显示，算正文，不换卡片；
        // 只有网址或没有文字的链接，整楼只有链接时才换成卡片
        final titled = text.isNotEmpty && !isUrlText;
        if (richText && node.children.isNotEmpty && !isUrlText) {
          _pushText();
          _anchor = target;
          _cardLabel = !titled;
          _walkChildren(node);
          _cardLabel = false;
          _pushText();
          _anchor = null;
        } else if (text.isNotEmpty) {
          _addInlineLink(text, target, other: titled);
        }
        if (!titled) _addCard(target, '', inline: true);
      case OtherSiteLink() || ExternalLink():
        if (text.isEmpty) return false;
        if (richText && node.children.isNotEmpty) {
          _pushText();
          _anchor = target;
          _walkChildren(node);
          _pushText();
          _anchor = null;
        } else {
          _addInlineLink(text, target);
        }
    }
    return true;
  }

  /// 文字里没被 <a> 包住的网址同样识别
  void _walkText(String text) {
    var last = 0;
    for (final m in _bareUrl.allMatches(text)) {
      _write(text.substring(last, m.start));
      final url = _trimUrl(m.group(0)!);
      last = m.start + url.length;
      final target = classifyLink(url);
      if (target == null) {
        _write(url);
        continue;
      }
      switch (target) {
        case ThreadLink() || ArticleLink() || BilibiliVideo():
          _addInlineLink(url, target, other: false);
          _addCard(target, '', inline: true);
        case OtherSiteLink() || ExternalLink():
          _addInlineLink(url, target);
      }
    }
    _write(text.substring(last));
  }
}

String _visibleAnchorText(dom.Element anchor) {
  final text = StringBuffer();
  void collect(dom.Node node) {
    if (node is dom.Text) {
      text.write(node.text);
    } else if (node is dom.Element &&
        !_skipTags.contains(node.localName) &&
        !node.classes.any(_skipClasses.contains) &&
        !_isHidden(node)) {
      for (final child in node.nodes) {
        collect(child);
      }
    }
  }

  collect(anchor);
  return text.toString();
}

bool _isQuote(dom.Element element) =>
    element.localName == 'blockquote' ||
    (element.localName == 'div' &&
        element.className.split(RegExp(r'\s+')).contains('quote'));

/// 只接受完整独立署名行；任何链接、嵌套引文或不可读内容都阻止文本回退。
UnlinkedQuoteEvidence? _unlinkedQuoteEvidence(
  dom.Element quote,
  List<ContentBlock> children,
  int tid,
) {
  const textTags = {
    'font',
    'span',
    'b',
    'strong',
    'i',
    'em',
    'u',
    's',
    'br',
    'p',
    'div',
  };
  if (quote
          .querySelectorAll('*')
          .any(
            (node) =>
                !textTags.contains(node.localName) ||
                _isQuote(node) ||
                node.classes.contains('locked') ||
                _isHidden(node) ||
                node.classes.contains('pstatus') ||
                node.classes.any(_skipClasses.contains),
          ) ||
      children.length < 2 ||
      children.any((block) => block is! TextBlock)) {
    return null;
  }
  // 从 DOM 取完整署名，作者内部空白不能经正文归一后变成另一个名字。
  final header = quote.nodes
      .where(
        (node) =>
            node is dom.Element ||
            node is dom.Text && node.text.trim().isNotEmpty,
      )
      .firstOrNull;
  final signature = header?.text?.trim() ?? '';
  if (normalizeQuoteText(signature) != (children.first as TextBlock).text) {
    return null;
  }
  final match = RegExp(
    r'^(.{1,60}?) +发表于 +(\d{4}-\d{1,2}-\d{1,2} +\d{1,2}:\d{2})$',
  ).firstMatch(signature);
  if (match == null) return null;
  final author = match.group(1)!;
  final minute = quoteMinute(match.group(2)!);
  if (author.trim() != author || minute == null) return null;
  var excerpt = normalizeQuoteText(
    children.skip(1).cast<TextBlock>().map((block) => block.text).join(' '),
  );
  final ending = RegExp(r'(?:\.{3}|…+)$').firstMatch(excerpt);
  if (ending != null) excerpt = excerpt.substring(0, ending.start).trimRight();
  // 短句和纯标点缺少辨识度，不足以证明同一段正文。
  if (excerpt.replaceAll(RegExp(r'\s'), '').runes.length < 12 ||
      !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(excerpt)) {
    return null;
  }
  return UnlinkedQuoteEvidence(
    tid: tid,
    author: author,
    minute: minute,
    excerpt: excerpt,
    truncated: ending != null,
  );
}

/// 只检查引用第一行署名；不扫描摘录正文或嵌套旧引文中的地址。
/// 引用可被手工编辑，因此即便成功也仅是 claimed reference。
PostReference? _quoteReference(dom.Element quote) {
  final signature = StringBuffer();
  final links = <dom.Element>[];
  var stopped = false;

  void readHeader(dom.Node node) {
    if (stopped) return;
    if (node is dom.Text) {
      signature.write(node.text);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName ?? '';
    if (_isQuote(node) || tag == 'br') {
      stopped = true;
      return;
    }
    if (_skipTags.contains(tag) || _isHidden(node)) return;
    final block = _paragraphTags.contains(tag);
    if (block && signature.toString().trim().isNotEmpty) {
      stopped = true;
      return;
    }
    if (tag == 'a' && node.attributes.containsKey('href')) links.add(node);
    for (final child in node.nodes) {
      readHeader(child);
    }
    if (block) stopped = true;
  }

  for (final child in quote.nodes) {
    readHeader(child);
  }
  // 仅接受上游引用表单的作者 + 发表时间形态。普通文章引文降级为原文。
  final signaturePattern = RegExp(r'^.{1,60}?发表于\s*\d{4}-\d{1,2}-\d{1,2}');
  if (!signaturePattern.hasMatch(_normalize(signature.toString()))) {
    return null;
  }

  final base = Uri.parse(ChhUrls.base);
  final candidates = <Uri>[];
  final candidateLabels = <String>[];
  for (final link in links) {
    final raw = link.attributes['href'] ?? '';
    final parsed = Uri.tryParse(raw);
    if (parsed == null) continue;
    final url = base.resolveUri(parsed);
    // 统计所有声明 findpost 的链接，包括外域/冲突参数；混合目标不能选一条猜。
    if (url.queryParametersAll['goto']?.contains('findpost') ?? false) {
      candidates.add(url);
      candidateLabels.add(_normalize(link.text));
    }
  }
  if (candidates.length != 1 ||
      !signaturePattern.hasMatch(candidateLabels.single)) {
    return null;
  }
  final url = candidates.single;
  if (url.scheme != 'https' ||
      url.host != base.host ||
      url.port != base.port ||
      url.userInfo.isNotEmpty ||
      url.path != '/forum.php') {
    return null;
  }
  final query = url.queryParametersAll;
  // 重复参数即使值相同也不取；tid 与 ptid 并存同样保守降级。
  if (query.values.any((values) => values.length != 1) ||
      query['mod']?.single != 'redirect' ||
      query['goto']?.single != 'findpost' ||
      (query.containsKey('tid') && query.containsKey('ptid'))) {
    return null;
  }
  int? positiveId(String? raw) {
    if (raw == null || !RegExp(r'^[1-9]\d*$').hasMatch(raw)) return null;
    return int.tryParse(raw);
  }

  final pid = positiveId(query['pid']?.single);
  final tid = positiveId(query['ptid']?.single ?? query['tid']?.single);
  if (pid == null || tid == null) return null;
  return PostReference(tid: tid, pid: pid, url: url.toString());
}

/// 引用块的署名行("xxx 发表于 ..." / "引用:xxx")
String? _quoteSource(dom.Element quoteDiv) {
  final bq = quoteDiv.localName == 'blockquote'
      ? quoteDiv
      : quoteDiv.children
            .where((child) => child.localName == 'blockquote')
            .firstOrNull;
  if (bq == null) return null;
  final first = bq.nodes
      .whereType<dom.Element>()
      .where((e) => e.localName != 'div' || !e.className.contains('quote'))
      .firstOrNull;
  // Discuz 惯例:署名在 blockquote 首行 <div><blockquote>xxx 发表于 ... </blockquote></div> 或纯文本
  final text = _normalize(bq.text);
  final m = RegExp(r'^(.{1,30}?发表于.{0,20})').firstMatch(text);
  return m?.group(1) ?? first?.text.trim();
}

/// 论坛表情
///
/// 站点形态:<img src="static/image/smiley/diy/fd.gif" smilieid="390">
/// 以 smilieid 为准,路径作兜底 —— 属性比路径稳。
String? smileyUrl(dom.Element img) {
  final src = img.attributes['src']?.trim() ?? '';
  if (src.isEmpty) return null;
  final isSmiley =
      img.attributes.containsKey('smilieid') ||
      src.contains('static/image/smiley');
  return isSmiley ? ChhUrls.absolutize(src) : null;
}

/// 去掉内联序列首尾的空白片段,中间的空格要留着
List<InlineNode> _trimInline(List<InlineNode> nodes) {
  final out = <InlineNode>[];
  var atSpace = true;
  for (final n in nodes) {
    final text = _inlineText(n);
    if (text == null) {
      out.add(n);
      atSpace = false;
      continue;
    }
    var normalized = text.replaceAll(_space, ' ');
    if (atSpace) normalized = normalized.trimLeft();
    if (normalized.isEmpty) continue;
    out.add(_withInlineText(n, normalized));
    atSpace = normalized.endsWith(' ');
  }
  if (out.isNotEmpty && atSpace) {
    final last = out.removeLast();
    final text = _inlineText(last)!.trimRight();
    if (text.isNotEmpty) out.add(_withInlineText(last, text));
  }
  return out;
}

String? _inlineText(InlineNode node) => switch (node) {
  InlineText(:final text) || InlineLink(:final text) => text,
  InlineSmiley() => null,
};

InlineNode _withInlineText(InlineNode node, String text) => switch (node) {
  InlineText(:final style) => InlineText(text, style: style),
  InlineLink(:final target, :final style) => InlineLink(
    text,
    target,
    style: style,
  ),
  InlineSmiley() => node,
};

String? _imageUrl(dom.Element img) {
  final candidates = [
    img.attributes['zoomfile'],
    img.attributes['file'],
    img.attributes['data-src'],
    img.attributes['data-original'],
    img.attributes['src'],
  ];
  for (final raw in candidates) {
    final u = raw?.trim() ?? '';
    if (u.isEmpty) continue;
    if (u.contains('static/image/common')) continue; // 站点图标
    return ChhUrls.absolutize(u);
  }
  return null;
}

String _normalize(String s) => s.replaceAll(_space, ' ').trim();

/// 不可见节点不进入正文或附属说明，避免跨过权限和隐藏边界。
bool _isHidden(dom.Element el) {
  final style = (el.attributes['style'] ?? '')
      .replaceAll(RegExp(r'\s'), '')
      .toLowerCase();
  return el.attributes.containsKey('hidden') ||
      el.attributes['aria-hidden'] == 'true' ||
      style.contains('display:none') ||
      style.contains('visibility:hidden');
}
