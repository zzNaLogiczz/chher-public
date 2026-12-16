part of 'content_walker.dart';

const _fontScales = [.75, .85, 1.0, 1.12, 1.3, 1.5, 1.75];
const _cssSizeKeywords = [
  'xx-small',
  'x-small',
  'medium',
  'large',
  'x-large',
  'xx-large',
  'xxx-large',
];
final _cssSize = RegExp(r'^([0-9]*\.?[0-9]+)(px|pt|em|rem|%)$');
final _important = RegExp(r'\s*!important\s*$');
final _cssSpaces = RegExp(r'[,/\s]+');
final _rgbFunction = RegExp(r'^rgba?\(([^()]*)\)$');
final _hexColor = RegExp(r'^[0-9a-f]+$');
final _faceQuotes = RegExp(r'''["']''');
const _formatTags = {
  'font',
  'strong',
  'b',
  'i',
  'em',
  'u',
  'strike',
  's',
  'del',
};

Map<String, String> _declarations(String? raw) {
  if (raw == null) return const {};
  final values = <String, String>{};
  for (final declaration in raw.toLowerCase().split(';')) {
    final colon = declaration.indexOf(':');
    if (colon < 0) continue;
    final key = declaration.substring(0, colon).trim();
    final value = declaration.substring(colon + 1).trim();
    if (values[key]?.endsWith('!important') ?? false) {
      if (!value.endsWith('!important')) continue;
    }
    values[key] = value;
  }
  return values.map(
    (key, value) => MapEntry(key, value.replaceFirst(_important, '')),
  );
}

ContentAlignment? _textAlignment(String? value) =>
    switch (value?.trim().toLowerCase()) {
      'center' => ContentAlignment.center,
      'left' || 'start' => ContentAlignment.left,
      'right' || 'end' => ContentAlignment.right,
      'justify' => ContentAlignment.justify,
      _ => null,
    };

ContentFont? _fontFace(String? face) {
  final value = (face ?? '').toLowerCase();
  if (value.contains('楷体') || value.contains('楷體') || value.contains('kaiti')) {
    return ContentFont.kai;
  }
  // 「仿宋体」也含「宋体」，要先认出仿宋。
  if (value.contains('仿宋') || value.contains('fangsong')) {
    return ContentFont.fangsong;
  }
  for (final name in value.split(',')) {
    final family = name.trim().replaceAll(_faceQuotes, '');
    if (family == 'serif' ||
        family.contains('宋体') ||
        family.contains('明朝') ||
        family.contains('simsun') ||
        family.contains('songti')) {
      return ContentFont.serif;
    }
    if (family.contains('monospace') ||
        family.contains('courier') ||
        family.contains('consolas') ||
        family.contains('menlo')) {
      return ContentFont.monospace;
    }
  }
  return null;
}

double? _cssFontScale(String? value, double inherited) {
  if (value == null) return null;
  if (value == 'small') return .85;
  if (value == 'smaller') return (inherited * .85).clamp(.5, 3.0);
  if (value == 'larger') return (inherited * 1.2).clamp(.5, 3.0);
  final keyword = _cssSizeKeywords.indexOf(value);
  if (keyword >= 0) return _fontScales[keyword];
  final match = _cssSize.firstMatch(value);
  if (match == null) return null;
  final length = double.parse(match[1]!);
  if (!length.isFinite || length <= 0) return null;
  // CSS absolute sizes are relative to normal App body text at 17sp.
  final scale = switch (match[2]) {
    'px' => length / 17,
    'pt' => length * 4 / 3 / 17,
    'em' => length * inherited,
    '%' => length / 100 * inherited,
    _ => length,
  };
  return scale.clamp(.5, 3.0);
}

int? _fontWeight(String? value, int? inherited) {
  switch (value) {
    case 'normal':
      return 400;
    case 'bold':
      return 700;
    case 'bolder':
      return (inherited ?? 400) < 600 ? 700 : 900;
    case 'lighter':
      return (inherited ?? 400) > 500 ? 400 : 100;
  }
  final weight = int.tryParse(value ?? '');
  return weight != null && weight >= 1 && weight <= 1000 ? weight : null;
}

InlineStyle? _formattedStyle(
  dom.Element element,
  InlineStyle? inherited,
  Map<String, String> css,
) {
  final tag = element.localName;
  if (css.isEmpty && !_formatTags.contains(tag)) return inherited;
  final font = tag == 'font';
  final legacySize = font
      ? int.tryParse(element.attributes['size'] ?? '')
      : null;
  final scale =
      _cssFontScale(css['font-size'], inherited?.fontScale ?? 1) ??
      (legacySize != null && legacySize >= 1 && legacySize <= 7
          ? _fontScales[legacySize - 1]
          : null);
  final weight =
      _fontWeight(css['font-weight'], inherited?.fontWeight) ??
      (tag == 'strong' || tag == 'b' ? 700 : null);
  final italic = switch (css['font-style']) {
    'normal' => false,
    'italic' || 'oblique' => true,
    _ => tag == 'i' || tag == 'em' ? true : null,
  };
  final decoration = (css['text-decoration-line'] ?? css['text-decoration'])
      ?.split(_space);
  final underline = tag == 'u' || (decoration?.contains('underline') ?? false);
  final strike =
      tag == 'strike' ||
      tag == 's' ||
      tag == 'del' ||
      (decoration?.contains('line-through') ?? false);
  final color =
      _sourceColor(css['color']) ??
      (font ? _sourceColor(element.attributes['color']) : null);
  final background = _sourceColor(css['background-color']);
  final face = font ? _fontFace(element.attributes['face']) : null;
  if (scale == null &&
      weight == null &&
      italic == null &&
      !underline &&
      !strike &&
      color == null &&
      background == null &&
      face == null) {
    return inherited;
  }
  return InlineStyle(
    color: color ?? inherited?.color,
    backgroundColor: background ?? inherited?.backgroundColor,
    fontScale: scale ?? inherited?.fontScale,
    font: face ?? inherited?.font,
    fontWeight: weight ?? inherited?.fontWeight,
    italic: italic ?? inherited?.italic,
    underline: underline || (inherited?.underline ?? false),
    strikeThrough: strike || (inherited?.strikeThrough ?? false),
  );
}

// Legacy HTML color names and common CSS aliases. These are source values,
// independent of the App theme and its color tokens.
const _colorNames = <String, int>{
  'aqua': 0x00ffff,
  'black': 0x000000,
  'blue': 0x0000ff,
  'cyan': 0x00ffff,
  'fuchsia': 0xff00ff,
  'gray': 0x808080,
  'green': 0x008000,
  'grey': 0x808080,
  'lime': 0x00ff00,
  'magenta': 0xff00ff,
  'maroon': 0x800000,
  'navy': 0x000080,
  'olive': 0x808000,
  'orange': 0xffa500,
  'purple': 0x800080,
  'red': 0xff0000,
  'silver': 0xc0c0c0,
  'teal': 0x008080,
  'white': 0xffffff,
  'yellow': 0xffff00,
  'rebeccapurple': 0x663399,
};

int? _sourceColor(String? raw) {
  if (raw == null) return null;
  final value = raw.trim().toLowerCase();
  if (value == 'transparent') return 0;
  final named = _colorNames[value];
  if (named != null) return 0xff000000 | named;

  var hex = value.startsWith('#') ? value.substring(1) : value;
  if ({3, 4, 6, 8}.contains(hex.length) && _hexColor.hasMatch(hex)) {
    if (hex.length <= 4) hex = hex.split('').map((digit) => digit * 2).join();
    final rgb = int.parse(hex, radix: 16);
    return hex.length == 8
        ? ((rgb & 0xff) << 24) | (rgb >> 8)
        : 0xff000000 | rgb;
  }

  final functional = _rgbFunction.firstMatch(value);
  if (functional == null) return null;
  final parts = functional[1]!.trim().split(_cssSpaces);
  if (parts.length != 3 && parts.length != 4) return null;
  int? channel(String input, {bool alpha = false}) {
    final percent = input.endsWith('%');
    final number = double.tryParse(
      percent ? input.substring(0, input.length - 1) : input,
    );
    if (number == null || !number.isFinite) return null;
    return (percent
            ? 255 * number / 100
            : alpha
            ? 255 * number
            : number)
        .clamp(0, 255)
        .round();
  }

  final r = channel(parts[0]);
  final g = channel(parts[1]);
  final b = channel(parts[2]);
  final a = parts.length == 4 ? channel(parts[3], alpha: true) : 255;
  if (r == null || g == null || b == null || a == null) return null;
  return (a << 24) | (r << 16) | (g << 8) | b;
}

InlineStyle? _inlineStyle(InlineNode node) => switch (node) {
  InlineText(:final style) || InlineLink(:final style) => style,
  InlineSmiley() => null,
};

void _normalizeFontSizes(List<ContentBlock> blocks, String? quoteSource) {
  if (!blocks.whereType<TextBlock>().any(
    (block) => block.nodes.any((node) => _inlineStyle(node)?.fontScale != null),
  )) {
    return;
  }
  final visible = quoteSource == null
      ? blocks
      : quoteForDisplay(QuoteBlock(blocks, source: quoteSource)).children;
  final counts = <double, int>{};
  var total = 0;
  void count(String text, double scale) {
    final length = text.replaceAll(_space, '').runes.length;
    if (length == 0) return;
    counts.update(scale, (count) => count + length, ifAbsent: () => length);
    total += length;
  }

  for (var i = 0; i < visible.length; i++) {
    final block = visible[i];
    if (block is! TextBlock || _isImageCaption(visible, i, block)) continue;
    // 只有站内链接的一段原本是卡片，不参与判断正文字号
    if (_siteLinksOnly(block)) continue;
    if (!block.hasInline) {
      count(block.text, 1);
      continue;
    }
    for (final node in block.nodes) {
      final text = _inlineText(node);
      if (text != null) count(text, _inlineStyle(node)?.fontScale ?? 1);
    }
  }
  final mainScale =
      counts.entries
          .where((entry) => entry.value * 5 >= total * 4)
          .firstOrNull
          ?.key ??
      1.0;

  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    if (block is! TextBlock || _isImageCaption(blocks, i, block)) continue;
    if (mainScale == 1 && !block.hasInline) continue;
    final heading = block.listDepth == 0
        ? _heading(block.nodes, mainScale)
        : null;
    final nodes = block.hasInline ? block.nodes : [InlineText(block.text)];
    blocks[i] = TextBlock(
      block.text,
      nodes: [for (final node in nodes) _resize(node, mainScale, heading)],
      alignment: block.alignment,
      heading: heading,
      listMarker: block.listMarker,
      listDepth: block.listDepth,
      listStart: block.listStart,
    );
  }
}

/// 一楼八成以上的字都包在同一种字体里，是编辑器的习惯而不是排版，
/// 交给读者选的阅读字体。等宽字体靠对齐表达内容，始终保留。
void _normalizeFontFaces(List<ContentBlock> blocks, String? quoteSource) {
  bool styled(InlineNode node) {
    final font = _inlineStyle(node)?.font;
    return font != null && font != ContentFont.monospace;
  }

  if (!blocks.whereType<TextBlock>().any(
    (block) => block.hasInline && block.nodes.any(styled),
  )) {
    return;
  }
  final visible = quoteSource == null
      ? blocks
      : quoteForDisplay(QuoteBlock(blocks, source: quoteSource)).children;
  final counts = <ContentFont?, int>{};
  var total = 0;
  void count(String text, ContentFont? font) {
    final length = text.replaceAll(_space, '').runes.length;
    if (length == 0) return;
    counts.update(font, (count) => count + length, ifAbsent: () => length);
    total += length;
  }

  for (var i = 0; i < visible.length; i++) {
    final block = visible[i];
    if (block is! TextBlock || _isImageCaption(visible, i, block)) continue;
    if (_siteLinksOnly(block)) continue;
    if (!block.hasInline) {
      count(block.text, null);
      continue;
    }
    for (final node in block.nodes) {
      final text = _inlineText(node);
      if (text != null) count(text, _inlineStyle(node)?.font);
    }
  }
  final habit = counts.entries
      .where(
        (entry) =>
            entry.key != null &&
            entry.key != ContentFont.monospace &&
            entry.value * 5 >= total * 4,
      )
      .firstOrNull
      ?.key;
  if (habit == null) return;

  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    if (block is! TextBlock ||
        !block.hasInline ||
        !block.nodes.any((node) => _inlineStyle(node)?.font == habit)) {
      continue;
    }
    blocks[i] = TextBlock(
      block.text,
      nodes: [
        for (final node in block.nodes)
          _inlineStyle(node)?.font == habit ? _withoutFont(node) : node,
      ],
      alignment: block.alignment,
      heading: block.heading,
      listMarker: block.listMarker,
      listDepth: block.listDepth,
      listStart: block.listStart,
    );
  }
}

InlineNode _withoutFont(InlineNode node) {
  final style = _inlineStyle(node);
  if (style == null) return node;
  final plain = InlineStyle(
    color: style.color,
    backgroundColor: style.backgroundColor,
    fontScale: style.fontScale,
    fontWeight: style.fontWeight,
    italic: style.italic,
    underline: style.underline,
    strikeThrough: style.strikeThrough,
  );
  return switch (node) {
    InlineText(:final text) => InlineText(text, style: plain),
    InlineLink(:final text, :final target) => InlineLink(
      text,
      target,
      style: plain,
    ),
    InlineSmiley() => node,
  };
}

// The editor marks its attachment captions with centered size-2 gray text.
bool _isImageCaption(List<ContentBlock> blocks, int index, TextBlock block) =>
    index > 0 &&
    blocks[index - 1] is ImageBlock &&
    block.alignment == ContentAlignment.center &&
    block.hasInline &&
    block.nodes.every((node) {
      final style = _inlineStyle(node);
      return style?.fontScale == .85 && style?.color == 0xff8b8d98;
    });

InlineNode _resize(InlineNode node, double mainScale, ContentHeading? heading) {
  if (node is InlineSmiley) return node;
  final style = _inlineStyle(node);
  final sourceScale = style?.fontScale ?? 1;
  final normalized = sourceScale / mainScale;
  final scale = heading == null ? normalized.clamp(.85, 1.12) : normalized;
  if (scale == sourceScale) return node;
  final resized = InlineStyle(
    color: style?.color,
    backgroundColor: style?.backgroundColor,
    fontScale: scale,
    font: style?.font,
    fontWeight: style?.fontWeight,
    italic: style?.italic,
    underline: style?.underline ?? false,
    strikeThrough: style?.strikeThrough ?? false,
  );
  return switch (node) {
    InlineText(:final text) => InlineText(text, style: resized),
    InlineLink(:final text, :final target) => InlineLink(
      text,
      target,
      style: resized,
    ),
    InlineSmiley() => node,
  };
}

ContentHeading? _heading(List<InlineNode> nodes, double mainScale) {
  var heading = ContentHeading.large;
  var hasText = false;
  for (final node in nodes) {
    final text = _inlineText(node);
    if (text == null) return null;
    if (text.trim().isEmpty) continue;
    hasText = true;
    final style = _inlineStyle(node);
    final scale = (style?.fontScale ?? 1) / mainScale;
    if (scale < 1.12 || (style?.fontWeight ?? 400) < 700) return null;
    if (scale < 1.3) heading = ContentHeading.small;
  }
  return hasText ? heading : null;
}

bool _siteLinksOnly(TextBlock block) =>
    block.hasInline &&
    block.nodes.any((node) => node is InlineLink) &&
    block.nodes.every(
      (node) => switch (node) {
        InlineLink(:final target) =>
          target is ThreadLink ||
              target is ArticleLink ||
              target is BilibiliVideo,
        InlineText(:final text) => text.trim().isEmpty,
        InlineSmiley() => false,
      },
    );
