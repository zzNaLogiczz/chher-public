/// 分区标题:title2 + 右侧"全部 ›"或自定义控件(紧凑分段),左右 28(规格 §6.8 精选)
library;

import 'package:flutter/material.dart';

import '../design/tokens.dart';
import '../design/typography.dart';
import '../design/icons.dart';
import 'press.dart';

class SectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? trailing;

  const SectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.groupLabelInset,
        26,
        AppSpace.groupLabelInset - AppSpace.textButtonInset,
        6,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: AppType.title2.copyWith(color: t.text)),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppSpace.textButtonInset),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(right: AppSpace.textButtonInset),
                child: Align(alignment: Alignment.centerRight, child: trailing),
              ),
            ),
          ] else if (actionLabel != null)
            PressScale(
              onTap: onAction,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.textButtonInset,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        actionLabel!,
                        style: AppType.footnote.copyWith(color: t.text2),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        AppIcons.forward,
                        size: AppType.sizeFootnote,
                        color: t.text2,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
