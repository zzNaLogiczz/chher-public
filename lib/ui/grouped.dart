/// 设置类页面的分组零件:分组面、行、危险行、彩色图标、入口方块(规格 §6.6、§6.8)
library;

import 'package:flutter/material.dart';

import '../design/icons.dart';
import '../design/shapes.dart';
import '../design/tokens.dart';
import '../design/surfaces.dart';
import '../design/typography.dart';
import 'chrome_button.dart';
import 'press.dart';

/// One row of a lazy group. Only the two ends paint a shadow.
class GroupedSlice extends StatelessWidget {
  const GroupedSlice({
    super.key,
    required this.first,
    required this.last,
    required this.child,
  });
  final bool first, last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = AppFaces.sheetSlice(
      AppTokens.of(context),
      first: first,
      last: last,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.groupInset),
      child: DecoratedBox(
        decoration: shape,
        child: first || last
            ? ClipRRect(borderRadius: shape.borderRadius!, child: child)
            : child,
      ),
    );
  }
}

/// 分组面：左右外边距 12，行间只用留白。
class GroupedSection extends StatelessWidget {
  final String? header;
  final String? headerTrailing;
  final String? footer;
  final List<Widget> children;

  const GroupedSection({
    super.key,
    this.header,
    this.headerTrailing,
    this.footer,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final caption = AppType.footnote.copyWith(
      color: t.text3,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.groupLabelInset,
                0,
                AppSpace.groupLabelInset,
                7,
              ),
              child: Row(
                children: [
                  Expanded(child: Text(header!, style: caption)),
                  if (headerTrailing != null)
                    Text(headerTrailing!, style: caption),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.groupInset,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final single =
                    children.length == 1 &&
                    _fitsSingleRow(
                      context,
                      children.single,
                      constraints.maxWidth,
                    );
                const radius = 22.0;
                return DecoratedBox(
                  decoration: AppFaces.sheet(t),
                  child: AppClip(
                    radius: radius,
                    child: _GroupedSingleRow(
                      single: single,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: children,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.groupLabelInset,
                6,
                AppSpace.groupLabelInset,
                0,
              ),
              child: Text(
                footer!,
                style: AppType.footnote.copyWith(color: t.text3),
              ),
            ),
        ],
      ),
    );
  }
}

// Only known one-line rows qualify. Custom children and subtitle rows stay cards.
bool _fitsSingleRow(BuildContext context, Widget child, double width) {
  TextStyle resolved(TextStyle style) {
    final inherited = DefaultTextStyle.of(context).style.merge(style);
    return MediaQuery.boldTextOf(context)
        ? inherited.merge(const TextStyle(fontWeight: FontWeight.bold))
        : inherited;
  }

  bool fits(String text, TextStyle style, double available) {
    if (available <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(text: text, style: resolved(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    )..layout(maxWidth: available);
    final result =
        !painter.didExceedMaxLines &&
        painter.height <= AppSizes.singleLineHeight;
    painter.dispose();
    return result;
  }

  if (child is GroupedDestructiveRow) {
    return fits(child.label, AppType.callout, width);
  }
  if (child is! GroupedRow || child.subtitle != null || child.leading != null) {
    return false;
  }
  final contentWidth = width - AppSpace.groupedRowInset - 16;
  final leadingWidth = child.icon == null ? 0 : EntryIconTokens.size + 12;
  final trailingWidth =
      (child.dot ? 8 + DotBadge.size : 0) +
      ((child.chevron ?? child.onTap != null) ? 19 : 0);
  if (child.value == null) {
    return fits(
      child.title,
      AppType.callout,
      contentWidth - leadingWidth - trailingWidth,
    );
  }
  final title = TextPainter(
    text: TextSpan(text: child.title, style: resolved(AppType.callout)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout(maxWidth: contentWidth * .6);
  final titleWidth = title.width;
  title.dispose();
  return fits(child.title, AppType.callout, contentWidth * .6) &&
      fits(
        child.value!,
        AppType.subhead,
        contentWidth - leadingWidth - titleWidth - 12 - trailingWidth,
      );
}

class _GroupedSingleRow extends InheritedWidget {
  final bool single;
  const _GroupedSingleRow({required this.single, required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GroupedSingleRow>()?.single ??
      false;
  @override
  bool updateShouldNotify(_GroupedSingleRow oldWidget) =>
      single != oldWidget.single;
}

/// 分组里的一行。没有 onTap 时是只读行:无箭头、无按压反馈。
class GroupedRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? value;
  final Color? valueColor;
  final int? valueMaxLines;
  final IconTile? icon;

  /// 自定义前置(头像、勋章图等),与 [icon] 二选一
  final Widget? leading;
  final VoidCallback? onTap;
  final bool? chevron;

  /// 箭头前的提示红点(如有新版本)
  final bool dot;

  const GroupedRow({
    super.key,
    required this.title,
    this.subtitle,
    this.value,
    this.valueColor,
    this.valueMaxLines,
    this.icon,
    this.leading,
    this.onTap,
    this.chevron,
    this.dot = false,
  });

  /// 分隔线从文字起点开始:有前置时跳过前置宽度
  double get separatorInset => (icon != null || leading != null)
      ? AppSpace.groupedRowInset + EntryIconTokens.size + 12
      : AppSpace.groupedRowInset;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final single = _GroupedSingleRow.of(context);
    final lead = icon ?? leading;
    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: subtitle != null
              ? AppType.callout.copyWith(
                  color: t.text,
                  fontWeight: FontWeight.w400,
                  height: 1.35,
                )
              : onTap == null && value != null
              ? AppType.subhead.copyWith(color: t.text2)
              : AppType.body.copyWith(color: t.text),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: AppType.footnote.copyWith(color: t.text3, height: 1.35),
          ),
        ],
      ],
    );
    final chevronIcon = [
      if (dot) const SizedBox(width: 8),
      DotBadge(visible: dot),
      if (chevron ?? onTap != null) ...[
        const SizedBox(width: 6),
        Icon(AppIcons.forward, size: 13, color: t.text3),
      ],
    ];
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: single
            ? AppSizes.singleLineHeight
            : onTap != null && lead != null && (chevron ?? true)
            ? AppRowTokens.actionHeight
            : AppRowTokens.valueHeight,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpace.groupedRowInset,
          single ? 0 : 10,
          16,
          single ? 0 : 10,
        ),
        child: value == null
            ? Row(
                children: [
                  if (lead != null) ...[lead, const SizedBox(width: 12)],
                  Expanded(child: titleColumn),
                  ...chevronIcon,
                ],
              )
            // 键值行:标题按自身宽度排(最多 60%),值占满剩余空间并靠右
            : LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    if (lead != null) ...[lead, const SizedBox(width: 12)],
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * .6,
                      ),
                      child: titleColumn,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        value!,
                        maxLines: valueMaxLines,
                        overflow: valueMaxLines == null
                            ? null
                            : TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: AppType.subhead.copyWith(
                          color:
                              valueColor ?? (onTap == null ? t.text : t.text3),
                        ),
                      ),
                    ),
                    ...chevronIcon,
                  ],
                ),
              ),
      ),
    );
    return onTap == null
        ? content
        : PressHighlight(onTap: onTap, semanticLabel: title, child: content);
  }
}

/// 危险操作:单独一组,居中红字,无箭头
class GroupedDestructiveRow extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const GroupedDestructiveRow({
    super.key,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: _GroupedSingleRow.of(context)
              ? AppSizes.singleLineHeight
              : 50,
        ),
        child: Center(
          child: Text(
            label,
            style: AppType.callout.copyWith(
              color: t.red,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

/// 功能入口用次级色线条图标。
class IconTile extends StatelessWidget {
  final IconData icon;
  const IconTile({super.key, required this.icon});

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return SizedBox.square(
      dimension: EntryIconTokens.size,
      child: Icon(icon, size: 24, color: t.text2),
    );
  }
}

/// "我的"页的入口方块:白色卡片 + 左上主题色图标 + 粗标签,
/// 按下弹性缩放。薄雾白与推送路由沿用此入口形态;朱漆红首页使用漆面凹槽。
class EntryTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const EntryTile({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return PressScale(
      onTap: onTap,
      semanticLabel: label,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: t.surface,
          shape: appShape(AppRadii.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(icon: icon),
              const SizedBox(height: 18),
              Text(
                label,
                style: AppType.subhead.copyWith(
                  color: t.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 入口方块两列排布;1.5 倍及以上字号改为单列,保证名称完整
class EntryGrid extends StatelessWidget {
  static const double _gap = 10;
  final List<EntryTile> tiles;
  const EntryGrid({super.key, required this.tiles});

  @override
  Widget build(BuildContext context) {
    final single = MediaQuery.textScalerOf(context).scale(1) >= 1.5;
    final rows = <Widget>[];
    final perRow = single ? 1 : 2;
    for (var i = 0; i < tiles.length; i += perRow) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: _gap));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = i; j < i + perRow; j++) ...[
                if (j > i) const SizedBox(width: _gap),
                Expanded(child: j < tiles.length ? tiles[j] : const SizedBox()),
              ],
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.groupInset),
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}
