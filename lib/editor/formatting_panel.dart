import 'package:flutter/material.dart';

import '../design/content_element_tokens.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../ui/press.dart';
import 'editor_drawer.dart';
import 'formatting_session.dart';

enum FormatTool {
  heading('标题', [
    FormatChoice.largeHeading,
    FormatChoice.smallHeading,
    FormatChoice.body,
  ], 1),
  list('列表', [FormatChoice.unordered, FormatChoice.ordered, FormatChoice.body]),
  quote('引用', [FormatChoice.quote]),
  alignment('对齐', [FormatChoice.center, FormatChoice.left]),
  divider('分隔线', [FormatChoice.divider]),
  emphasis('字形', [
    FormatChoice.bold,
    FormatChoice.italic,
    FormatChoice.underline,
    FormatChoice.strike,
  ]),
  color('颜色', [
    FormatChoice.red,
    FormatChoice.orange,
    FormatChoice.green,
    FormatChoice.blue,
    FormatChoice.purple,
    FormatChoice.gray,
    FormatChoice.defaultColor,
  ]),
  highlight('高亮', [FormatChoice.highlight]),
  size('字号', [
    FormatChoice.largeSize,
    FormatChoice.defaultSize,
    FormatChoice.smallSize,
  ]),
  font('字体', [
    FormatChoice.serif,
    FormatChoice.kai,
    FormatChoice.monospace,
    FormatChoice.defaultFont,
  ]);

  const FormatTool(this.label, this.choices, [this._initialIndex = 0]);

  final String label;
  final List<FormatChoice> choices;
  final int _initialIndex;

  FormatChoice get initialChoice => choices[_initialIndex];
  bool get hasOptions => choices.length > 1;
  bool get needsSelection => index >= emphasis.index;
}

enum FormatChoice {
  largeHeading('大标题'),
  smallHeading('小标题'),
  body('正文', icon: Icons.notes),
  unordered('无序', icon: Icons.format_list_bulleted),
  ordered('有序', icon: Icons.format_list_numbered),
  quote('引用', icon: Icons.format_quote),
  center('居中', icon: Icons.format_align_center),
  left('靠左', icon: Icons.format_align_left),
  divider('分隔线', icon: Icons.more_horiz),
  bold('加粗', icon: Icons.format_bold),
  italic('斜体', icon: Icons.format_italic),
  underline('下划线', icon: Icons.format_underlined),
  strike('删除线', icon: Icons.format_strikethrough),
  red('红色', color: Radix.red11Light),
  orange('橙色', color: Color(0xFFCC4E00)),
  green('绿色', color: Color(0xFF218358)),
  blue('蓝色', color: Color(0xFF0D74CE)),
  purple('紫色', color: Color(0xFF8145B5)),
  gray('灰色', color: Radix.slate11Light),
  defaultColor('默认'),
  highlight('高亮'),
  largeSize('大'),
  defaultSize('默认'),
  smallSize('小'),
  serif('宋体'),
  kai('楷体'),
  monospace('等宽'),
  defaultFont('默认');

  const FormatChoice(this.label, {this.icon, this.color});

  final String label;
  final IconData? icon;
  final Color? color;
}

class FormattingPanel extends StatefulWidget {
  static const _statusHeight = 48.0;
  static const _tileGap = 8.0;
  static const _insets = EdgeInsets.fromLTRB(12, 4, 12, 18);
  static final height =
      _insets.vertical +
      _statusHeight +
      _tileGap +
      2 * EditorDrawerMetrics.height;

  const FormattingPanel({
    super.key,
    required this.session,
    required this.enabled,
    this.rememberedChoices,
  });

  final FormattingSession session;
  final bool enabled;
  final Map<FormatTool, FormatChoice>? rememberedChoices;

  @override
  State<FormattingPanel> createState() => _FormattingPanelState();
}

class _FormattingPanelState extends State<FormattingPanel> {
  static const _closeSize = 32.0;
  static const _actionFade = Duration(milliseconds: 220);
  static const _tileStagger = Duration(milliseconds: 25);
  static const _tileFade = Duration(milliseconds: 260);
  static const _unselectedOpacity = .42;
  static const _holdHints = {
    FormatTool.heading: '按住，选大标题或正文',
    FormatTool.list: '按住，选有序或无序',
    FormatTool.alignment: '按住，选居中或靠左',
    FormatTool.emphasis: '按住，选斜体、下划线、删除线',
    FormatTool.color: '按住，选其他颜色',
    FormatTool.size: '按住，选大字或小字',
    FormatTool.font: '按住，选宋体、楷体或等宽',
  };

  final _panel = GlobalKey();
  final _fallbackChoices = <FormatTool, FormatChoice>{};
  final _demonstrated = <FormatTool>{};
  FormatTool? _pressHint;

  FormattingSession get _session => widget.session;
  Map<FormatTool, FormatChoice> get _choices =>
      widget.rememberedChoices ?? _fallbackChoices;
  bool get _selected => _session.selection != null;
  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _session.addListener(_keepOneDemo);
  }

  @override
  void didUpdateWidget(covariant FormattingPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == _session) return;
    oldWidget.session.removeListener(_keepOneDemo);
    _session.addListener(_keepOneDemo);
  }

  @override
  void dispose() {
    _session.removeListener(_keepOneDemo);
    super.dispose();
  }

  void _keepOneDemo() {
    if (_pressHint != null && _session.swipeDemoActive) {
      _session.stopSwipeDemo();
    }
  }

  bool _swipeInstead(FormatTool tool) {
    if (!tool.needsSelection || _selected) return false;
    _session.playSwipeDemo();
    return true;
  }

  bool _tap(FormatTool tool) {
    if (_swipeInstead(tool)) return false;
    final changed = _apply(tool, _choices[tool] ?? tool.initialChoice);
    if (!tool.hasOptions) return false;
    if (!changed) return true;
    return !_session.tutorial.pressLearned &&
        _demonstrated.length < 2 &&
        _demonstrated.add(tool);
  }

  bool _open(FormatTool tool) {
    if (_swipeInstead(tool)) return false;
    _session.stopSwipeDemo();
    _session.tutorial.markPressLearned();
    return true;
  }

  void _demoChanged(FormatTool tool, bool showing) {
    if (showing) {
      _session.stopSwipeDemo();
      setState(() => _pressHint = tool);
    } else if (_pressHint == tool) {
      setState(() => _pressHint = null);
    }
  }

  bool _apply(FormatTool tool, FormatChoice choice) => _session.apply(
    tool,
    choice,
    toggle: switch (tool) {
      FormatTool.heading ||
      FormatTool.list ||
      FormatTool.quote ||
      FormatTool.emphasis ||
      FormatTool.highlight => true,
      _ => false,
    },
  );

  void _pick(FormatTool tool, FormatChoice choice) {
    setState(() => _choices[tool] = choice);
    _apply(tool, choice);
  }

  Widget _face(
    FormatTool tool,
    FormatChoice choice,
    AppTokens tokens, {
    required bool active,
    bool option = false,
  }) {
    final color = active ? tokens.accent : tokens.text;
    final icon = choice.icon;
    final source = choice.color;
    final Widget glyph;
    if (icon != null) {
      glyph = Icon(icon, size: 22, color: color);
    } else if (tool == FormatTool.color) {
      final swatch = source == null || !tokens.isDark
          ? source ?? tokens.text
          : ContentElementTokens.readingColorsDark[source.toARGB32()] ?? source;
      glyph = Container(
        width: option ? 17 : 19,
        height: option ? 17 : 19,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: swatch,
          border: Border.all(color: tokens.separator, width: AppSpace.hairline),
        ),
      );
    } else if (choice == FormatChoice.highlight) {
      glyph = DecoratedBox(
        decoration: BoxDecoration(
          color: ContentElementTokens.readingHighlightLight,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            'A',
            style: AppType.caption.copyWith(color: Radix.slate12Light),
          ),
        ),
      );
    } else {
      final (String letter, TextStyle style) = switch (choice) {
        FormatChoice.largeHeading => ('标', AppType.title2),
        FormatChoice.smallHeading => ('标', AppType.headline),
        FormatChoice.largeSize => ('大', AppType.title2),
        FormatChoice.smallSize => ('小', AppType.filter),
        FormatChoice.defaultSize => ('中', AppType.headline),
        FormatChoice.serif => (
          '宋',
          AppType.headline.copyWith(fontFamily: 'serif'),
        ),
        FormatChoice.kai => (
          '楷',
          AppType.headline.copyWith(
            fontFamily: AppType.kaiFontFamily,
            fontWeight: FontWeight.w400,
          ),
        ),
        FormatChoice.monospace => (
          'Mo',
          AppType.headline.copyWith(fontFamily: 'monospace'),
        ),
        _ => ('A', AppType.headline),
      };
      glyph = Text(letter, style: style.copyWith(color: color, height: 1));
    }
    final label = option && source != null
        ? choice.label.substring(0, 1)
        : !option &&
              (choice == FormatChoice.largeSize ||
                  choice == FormatChoice.smallSize)
        ? '${choice.label}字'
        : choice.label;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          height: 24,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: option ? glyph : editorChoiceGlyph(context, choice, glyph),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.caption.copyWith(
              color: active ? tokens.accent : tokens.text2,
              fontWeight: FontWeight.w500,
              height: 1.15,
            ),
          ),
        ),
      ],
    );
  }

  Widget _tile(FormatTool tool, AppTokens tokens) {
    final choice = _choices[tool] ?? tool.initialChoice;
    final active = _session.isActive(tool, choice);
    final background = active ? tokens.accentFill : tokens.surface2;
    final label = choice.label == tool.label
        ? tool.label
        : '${tool.label}，${choice.label}';
    final radius = BorderRadius.circular(EditorDrawerMetrics.radius);
    final face = _face(tool, choice, tokens, active: active);

    Widget tile = tool.hasOptions
        ? EditorDrawer(
            label: label,
            selected: active,
            enabled: widget.enabled,
            above: _panel,
            background: background,
            onOpen: () => _open(tool),
            onTap: () => _tap(tool),
            onDemoChanged: (showing) => _demoChanged(tool, showing),
            options: [
              for (final item in tool.choices)
                EditorDrawerOption(
                  id: 'format-choice-${item.name}',
                  label: item.label,
                  selected: _session.isActive(tool, item),
                  onTap: () => _pick(tool, item),
                  child: Builder(
                    builder: (_) => _face(
                      tool,
                      item,
                      tokens,
                      active: _session.isActive(tool, item),
                      option: true,
                    ),
                  ),
                ),
            ],
            child: face,
          )
        : DecoratedBox(
            decoration: BoxDecoration(color: background, borderRadius: radius),
            child: Semantics(
              selected: active,
              child: PressHighlight(
                semanticLabel: label,
                onTap: widget.enabled ? () => _tap(tool) : null,
                borderRadius: radius,
                child: ExcludeSemantics(child: face),
              ),
            ),
          );
    if (!widget.enabled || tool.needsSelection) {
      final dimmed = !widget.enabled || !_selected;
      tile = _TileOpacity(
        dimmed: dimmed,
        delay:
            _tileStagger * (tool.index - FormatTool.emphasis.index).clamp(0, 4),
        child: tile,
      );
    }
    return Expanded(
      child: SizedBox(
        key: ValueKey('format-${tool.name}'),
        height: EditorDrawerMetrics.height,
        child: tile,
      ),
    );
  }

  Widget _action({
    required String label,
    required VoidCallback onTap,
    required AppTokens tokens,
    bool close = false,
  }) {
    final radius = BorderRadius.circular(AppRadii.full);
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.fill, borderRadius: radius),
      child: PressHighlight(
        semanticLabel: label,
        onTap: widget.enabled ? onTap : null,
        borderRadius: radius,
        child: SizedBox(
          width: close ? _closeSize : null,
          height: _closeSize,
          child: Center(
            child: close
                ? Icon(Icons.close, color: tokens.text2, size: 14)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: ExcludeSemantics(
                      child: Text(
                        label,
                        maxLines: 1,
                        style: AppType.footnote.copyWith(color: tokens.text),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _status(AppTokens tokens) {
    final dragging = _session.isDragging;
    final holdHint = _holdHints[_pressHint];
    final showHold = holdHint != null && !dragging;
    final showSwipe =
        !_selected &&
        _session.tutorial.ready &&
        !_session.tutorial.selectionLearned;
    final count =
        _session.selectedText?.characters.where((c) => c != '\n').length ?? 0;

    return SizedBox(
      height: FormattingPanel._statusHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 2),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: showHold || showSwipe
                  ? Row(
                      key: ValueKey(
                        showHold ? 'format-press-hint' : 'format-swipe-hint',
                      ),
                      spacing: 7,
                      children: [
                        _HintMark(hold: showHold),
                        Expanded(
                          child: Semantics(
                            liveRegion: showHold,
                            child: Text(
                              showHold ? holdHint : '横着划过文字，就能选中',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.footnote.copyWith(
                                color: showHold ? tokens.accent : tokens.text2,
                                fontWeight: showHold ? FontWeight.w600 : null,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : _selected
                  ? Text(
                      '已选 $count 字',
                      key: const ValueKey('format-selection-count'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.footnote.copyWith(color: tokens.text2),
                    )
                  : const SizedBox.shrink(),
            ),
            if (!dragging)
              TweenAnimationBuilder<double>(
                key: ValueKey((_selected, _session.canClear)),
                tween: Tween(begin: 0, end: 1),
                duration: _reduced ? AppMotion.reducedFade : _actionFade,
                curve: Curves.easeOut,
                builder: (_, opacity, child) =>
                    Opacity(opacity: opacity, child: child),
                child: Row(
                  spacing: 6,
                  children: [
                    if (!_selected) ...[
                      _action(
                        label: '选整句',
                        onTap: () => _session.selectAround(paragraph: false),
                        tokens: tokens,
                      ),
                      _action(
                        label: '选整段',
                        onTap: () => _session.selectAround(paragraph: true),
                        tokens: tokens,
                      ),
                    ] else ...[
                      if (_session.canClear)
                        _action(
                          label: '清除格式',
                          onTap: _session.clear,
                          tokens: tokens,
                        ),
                      _action(
                        label: '取消选择',
                        onTap: _session.cancelSelection,
                        tokens: tokens,
                        close: true,
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return ListenableBuilder(
      listenable: _session,
      builder: (_, _) => DecoratedBox(
        key: _panel,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(
            top: BorderSide(color: tokens.separator, width: AppSpace.hairline),
          ),
        ),
        child: Padding(
          padding: FormattingPanel._insets,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _status(tokens),
              for (final offset in [0, 5]) ...[
                if (offset != 0)
                  const SizedBox(height: FormattingPanel._tileGap),
                Row(
                  spacing: FormattingPanel._tileGap,
                  children: [
                    for (final tool in FormatTool.values.skip(offset).take(5))
                      _tile(tool, tokens),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TileOpacity extends StatefulWidget {
  const _TileOpacity({
    required this.dimmed,
    required this.delay,
    required this.child,
  });

  final bool dimmed;
  final Duration delay;
  final Widget child;

  @override
  State<_TileOpacity> createState() => _TileOpacityState();
}

class _TileOpacityState extends State<_TileOpacity>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    value: widget.dimmed ? 0 : 1,
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void didUpdateWidget(_TileOpacity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.dimmed == oldWidget.dimmed) return;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final fade = reduced
        ? AppMotion.reducedFade
        : _FormattingPanelState._tileFade;
    final delay = reduced || widget.dimmed ? Duration.zero : widget.delay;
    final duration = fade + delay;
    final start = delay.inMicroseconds / duration.inMicroseconds;
    _motion.animateTo(
      widget.dimmed ? 0 : 1,
      duration: duration,
      curve: Interval(start, 1, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _motion.drive(
      Tween(begin: _FormattingPanelState._unselectedOpacity, end: 1.0),
    ),
    child: widget.child,
  );
}

class _HintMark extends StatefulWidget {
  const _HintMark({required this.hold});

  final bool hold;

  @override
  State<_HintMark> createState() => _HintMarkState();
}

class _HintMarkState extends State<_HintMark>
    with SingleTickerProviderStateMixin {
  late final _loop = AnimationController(vsync: this);
  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateLoop();
  }

  @override
  void didUpdateWidget(_HintMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hold != oldWidget.hold) _updateLoop();
  }

  void _updateLoop() {
    if (_reduced) {
      _loop.value = 1;
    } else {
      _loop.repeat(period: Duration(milliseconds: widget.hold ? 1600 : 1900));
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final hold = widget.hold;
    final radius = BorderRadius.circular(hold ? 2 : 3);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          width: 18,
          height: hold ? 3 : 9,
          child: DecoratedBox(
            decoration: BoxDecoration(color: tokens.fill, borderRadius: radius),
            child: AnimatedBuilder(
              animation: _loop,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.accent.withValues(alpha: hold ? 1 : .55),
                  borderRadius: radius,
                ),
              ),
              builder: (_, child) {
                final clock = _loop.value;
                final progress = _reduced
                    ? 1.0
                    : Curves.easeInOut.transform((clock / .55).clamp(0.0, 1.0));
                return Opacity(
                  opacity: _reduced ? 1 : ((1 - clock) / .18).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scaleX: progress,
                    alignment: hold ? Alignment.center : Alignment.centerLeft,
                    child: child,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
