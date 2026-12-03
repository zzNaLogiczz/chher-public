import 'package:flutter/material.dart';

import '../design/composer_tokens.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import 'editor_document.dart';
import 'editor_drawer.dart';

/// Lets the writing toolbar change the current paragraph without moving focus.
class ParagraphTypeTool extends StatelessWidget {
  const ParagraphTypeTool({
    super.key,
    required this.type,
    required this.enabled,
    required this.onTypeSelected,
    required this.onTap,
    this.onDrawerOpenedByPress,
  });

  static const _options = [
    (ParagraphType.body, '正文', Icons.notes),
    (ParagraphType.largeHeading, '大标题', Icons.title),
    (ParagraphType.smallHeading, '小标题', Icons.text_fields),
    (ParagraphType.quote, '引用', Icons.format_quote),
    (ParagraphType.unorderedList, '无序', Icons.format_list_bulleted),
    (ParagraphType.orderedList, '有序', Icons.format_list_numbered),
  ];

  final ParagraphType type;
  final bool enabled;
  final ValueChanged<ParagraphType> onTypeSelected;
  final VoidCallback onTap;
  final VoidCallback? onDrawerOpenedByPress;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return SizedBox.square(
      dimension: ComposerTokens.tool,
      child: EditorDrawer(
        label: '排版',
        enabled: enabled,
        radius: ComposerTokens.toolRadius,
        onOpenedByPress: onDrawerOpenedByPress,
        onTap: () {
          onTap();
          return false;
        },
        options: [
          for (final (value, label, icon) in _options)
            EditorDrawerOption(
              id: 'paragraph-type-${value.name}',
              label: label,
              selected: value == type,
              onTap: () => onTypeSelected(value),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: value == type ? tokens.accent : tokens.text,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.caption.copyWith(
                      color: value == type ? tokens.accent : tokens.text2,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Text(
          'Aa',
          style: AppType.body.copyWith(
            fontWeight: FontWeight.w600,
            color: enabled ? tokens.text2 : tokens.text3,
          ),
        ),
      ),
    );
  }
}
