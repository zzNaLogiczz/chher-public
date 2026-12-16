import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';

import '../core/reading_prefs.dart';
import '../design/reading.dart';
import '../design/reading_fonts.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import 'app_button.dart';
import 'picker.dart';
import 'press.dart';
import 'segmented.dart';
import 'sheet_scaffold.dart';

Future<void> showReadingSettingsSheet(BuildContext context) {
  final controller = ReadingScope.maybeOf(context) ?? readingPrefs;
  final t = AppTokens.of(context);
  return showAppSheet<void>(
    context,
    // 换字体要看得到后面的帖子，遮罩比别的面板淡。
    barrierColor: t.scrim.withValues(alpha: t.scrim.a * (t.isDark ? .4 : .25)),
    builder: (_) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final prefs = controller.prefs;
        final metrics = ReadingMetrics.fromPrefs(prefs);
        final t = AppTokens.of(context);
        final fontLabel = const [
          '最小',
          '小',
          '标准',
          '大',
          '最大',
        ][prefs.fontSize.index];
        return SheetScaffold(
          title: '阅读设置',
          body: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.screen,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '字体',
                          style: AppType.headline.copyWith(color: t.text),
                        ),
                      ),
                      Text(
                        metrics.font.label,
                        style: AppType.footnote.copyWith(color: t.text2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ReadingFontStrip(
                  value: prefs.font,
                  onChanged: (font) {
                    if (font == controller.prefs.font) return;
                    HapticFeedback.selectionClick();
                    controller.set(controller.prefs.copyWith(font: font));
                  },
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.screen,
                  ),
                  child: _rest(
                    context,
                    controller,
                    prefs,
                    metrics,
                    t,
                    fontLabel,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Widget _rest(
  BuildContext context,
  ReadingPrefsController controller,
  ReadingPrefs prefs,
  ReadingMetrics metrics,
  AppTokens t,
  String fontLabel,
) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    Row(
      children: [
        Expanded(
          child: Text('字号', style: AppType.headline.copyWith(color: t.text)),
        ),
        Text(
          '$fontLabel ${metrics.nominalBodySize.toInt()}',
          style: AppType.footnote.copyWith(color: t.text2),
        ),
      ],
    ),
    Row(
      children: [
        Text('A', style: AppType.footnote.copyWith(color: t.text2)),
        Expanded(
          child: Slider(
            value: prefs.fontSize.index.toDouble(),
            max: 4,
            divisions: 4,
            label: fontLabel,
            semanticFormatterCallback: (value) =>
                const ['最小', '小', '标准', '大', '最大'][value.round()],
            activeColor: t.accent,
            inactiveColor: t.fill,
            onChanged: (value) {
              final size = ReadingFontSize.values[value.round()];
              if (size == controller.prefs.fontSize) return;
              HapticFeedback.selectionClick();
              controller.set(controller.prefs.copyWith(fontSize: size));
            },
          ),
        ),
        Text('A', style: AppType.title2.copyWith(color: t.text2)),
      ],
    ),
    Text('行距', style: AppType.headline.copyWith(color: t.text)),
    const SizedBox(height: 8),
    AppSegmented<ReadingLineHeight>(
      fallbackTitle: '行距',
      options: const [
        PickerOption(value: ReadingLineHeight.compact, label: '紧凑'),
        PickerOption(value: ReadingLineHeight.standard, label: '标准'),
        PickerOption(value: ReadingLineHeight.loose, label: '宽松'),
      ],
      value: prefs.lineHeight,
      onChanged: (value) =>
          controller.set(controller.prefs.copyWith(lineHeight: value)),
    ),
    const SizedBox(height: 16),
    Text('布局', style: AppType.headline.copyWith(color: t.text)),
    const SizedBox(height: 8),
    AppSegmented<ReadingLayout>(
      fallbackTitle: '布局',
      options: const [
        PickerOption(value: ReadingLayout.comfy, label: '舒适'),
        PickerOption(value: ReadingLayout.compact, label: '紧凑'),
      ],
      value: prefs.layout,
      onChanged: (value) =>
          controller.set(controller.prefs.copyWith(layout: value)),
    ),
    const SizedBox(height: 8),
    AppButton(
      label: '恢复默认',
      variant: AppButtonVariant.plain,
      small: true,
      onPressed: prefs.isDefault ? null : controller.reset,
    ),
    const SizedBox(height: 8),
    Text(
      '帖子和文章通用，字体只改标题和正文',
      textAlign: TextAlign.center,
      style: AppType.footnote.copyWith(color: t.text3),
    ),
    const SizedBox(height: 16),
  ],
);

/// 按风格分组的字体卡片，横向滑动；点一下立刻换，后面的帖子跟着变。
class ReadingFontStrip extends StatefulWidget {
  final ReadingFont value;
  final ValueChanged<ReadingFont> onChanged;

  const ReadingFontStrip({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  State<ReadingFontStrip> createState() => _ReadingFontStripState();
}

class _ReadingFontStripState extends State<ReadingFontStrip> {
  final _selected = GlobalKey();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    // 打开时把当前字体滚进视野，左边留出前一张卡片的一角。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _selected.currentContext?.findRenderObject();
      if (!mounted || box == null || !_scroll.hasClients) return;
      // 只滚卡片带自己，不带动外层面板。
      final offset = RenderAbstractViewport.of(
        box,
      ).getOffsetToReveal(box, .3).offset;
      final position = _scroll.position;
      _scroll.jumpTo(
        offset.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final groups = <String, List<ReadingFont>>{};
    for (final font in ReadingFont.values) {
      (groups[font.spec.group] ??= []).add(font);
    }
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => ReadingFontTokens.fade.createShader(bounds),
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(
            AppSpace.screen,
            0,
            AppSpace.screen + 24,
            2,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, entry) in groups.entries.indexed) ...[
                if (i > 0) const SizedBox(width: ReadingFontTokens.groupGap),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 6),
                      child: Text(
                        entry.key,
                        style: ReadingFontTokens.group.copyWith(color: t.text3),
                      ),
                    ),
                    Row(
                      children: [
                        for (final (j, font) in entry.value.indexed) ...[
                          if (j > 0)
                            const SizedBox(width: ReadingFontTokens.cardGap),
                          _card(t, font),
                        ],
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(AppTokens t, ReadingFont font) {
    final spec = font.spec;
    final selected = font == widget.value;
    return Semantics(
      key: selected ? _selected : null,
      button: true,
      selected: selected,
      label: spec.label,
      excludeSemantics: true,
      child: PressScale(
        onTap: () => widget.onChanged(font),
        child: Container(
          width: ReadingFontTokens.cardWidth,
          height: ReadingFontTokens.cardHeight,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: selected
              ? AppFaces.thumb(t, radius: ReadingFontTokens.radius)
              : AppFaces.well(t, radius: ReadingFontTokens.radius),
          foregroundDecoration: selected
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(ReadingFontTokens.radius),
                  border: Border.all(
                    color: t.accent,
                    width: ReadingFontTokens.ring,
                  ),
                )
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '读帖',
                maxLines: 1,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontFamily: spec.preview,
                  fontSize: ReadingFontTokens.sampleSize * spec.scale,
                  height: 1,
                  color: t.text,
                ),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  spec.label,
                  maxLines: 1,
                  style: ReadingFontTokens.label.copyWith(
                    color: selected ? t.accent : t.text2,
                    fontWeight: selected ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
