import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design/composer_tokens.dart';
import '../../design/icons.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/typography.dart';
import '../../design/voice_tokens.dart';
import '../../editor/editor_drawer.dart';
import '../../ui/press.dart';
import 'voice_bar.dart';

class ComposerToolStrip extends StatelessWidget {
  final Widget? formatting;
  final Widget? leading;
  final Widget? image;
  final Widget? send;
  final Widget? voice;
  final bool voiceActive;

  const ComposerToolStrip({
    super.key,
    this.formatting,
    this.leading,
    this.image,
    this.send,
    this.voice,
    this.voiceActive = false,
  });

  @override
  Widget build(BuildContext context) {
    final left = formatting == null
        ? leading
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [formatting!, ?leading],
          );
    return SizedBox(
      width: double.infinity,
      height: ComposerTokens.strip,
      child: CustomMultiChildLayout(
        delegate: _ToolStripLayout(
          hasImage: image != null,
          hasSend: send != null,
          hasLeading: left != null,
          voiceActive: voiceActive,
          minimumVoiceWidth: VoiceCapsule.minimumWidthOf(context),
        ),
        children: [
          if (voice != null) LayoutId(id: _ToolSlot.voice, child: voice!),
          if (left != null)
            LayoutId(id: _ToolSlot.leading, child: _side(context, left)),
          LayoutId(
            id: _ToolSlot.trailing,
            child: _side(
              context,
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?image,
                  if (image != null && send != null)
                    const SizedBox(width: ComposerTokens.rightGap),
                  if (send != null) Flexible(child: send!),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _side(BuildContext context, Widget child) => AnimatedOpacity(
    opacity: voiceActive ? 0 : 1,
    duration: VoiceTokens.toolsFade,
    curve: AppMotion.contentFadeCurve,
    child: ExcludeFocus(
      excluding: voiceActive,
      child: ExcludeSemantics(
        excluding: voiceActive,
        child: IgnorePointer(ignoring: voiceActive, child: child),
      ),
    ),
  );
}

enum _ToolSlot { leading, voice, trailing }

class _ToolStripLayout extends MultiChildLayoutDelegate {
  final bool hasImage;
  final bool hasSend;
  final bool hasLeading;
  final bool voiceActive;
  final double minimumVoiceWidth;

  _ToolStripLayout({
    required this.hasImage,
    required this.hasSend,
    required this.hasLeading,
    required this.voiceActive,
    required this.minimumVoiceWidth,
  });

  @override
  void performLayout(Size size) {
    final width = math.max(0.0, size.width - 2 * ComposerTokens.stripInset);
    final hasVoice = hasChild(_ToolSlot.voice);
    final leading = hasLeading
        ? layoutChild(_ToolSlot.leading, BoxConstraints(maxWidth: width / 2))
        : Size.zero;
    final trailingMinimum =
        (hasImage ? ComposerTokens.tool : 0.0) +
        (hasSend ? ComposerTokens.tool : 0.0) +
        (hasImage && hasSend ? ComposerTokens.rightGap : 0.0);
    final trailingMaximum = math.max(0.0, width - leading.width);
    final middleMaximum = math.max(0.0, trailingMaximum - trailingMinimum);
    final minimumSideGap = math.min(
      ComposerTokens.capsuleMinSideGap,
      middleMaximum / 2,
    );
    final voiceMinimum = math.min(
      minimumVoiceWidth,
      middleMaximum - 2 * minimumSideGap,
    );
    final sideGap = ((middleMaximum - voiceMinimum) / 2).clamp(
      minimumSideGap,
      ComposerTokens.capsuleSideGap,
    );
    // Reserve the voice prompt and its gaps before allowing send to grow.
    final trailing = layoutChild(
      _ToolSlot.trailing,
      BoxConstraints(
        maxWidth: math.min(
          trailingMaximum,
          trailingMinimum +
              math.max(0.0, middleMaximum - voiceMinimum - 2 * sideGap),
        ),
      ),
    );
    positionChild(
      _ToolSlot.trailing,
      Offset(
        size.width - ComposerTokens.stripInset - trailing.width,
        (size.height - trailing.height) / 2,
      ),
    );
    if (hasVoice) {
      final middleWidth = math.max(0.0, width - leading.width - trailing.width);
      final voiceWidth = voiceActive
          ? width
          : (middleWidth - 2 * sideGap)
                .clamp(
                  voiceMinimum,
                  math.max(voiceMinimum, ComposerTokens.capsuleWidth),
                )
                .toDouble();
      final voice = layoutChild(
        _ToolSlot.voice,
        BoxConstraints.tightFor(width: voiceWidth),
      );
      final middleOffset = (middleWidth - voice.width) / 2;
      final desiredCenter = (width - voice.width) / 2;
      final double left;
      if (voiceActive) {
        left = 0;
      } else if (!hasSend && middleOffset >= sideGap) {
        // On the post editor, keep the voice control centered on the strip.
        left = desiredCenter.clamp(
          leading.width + sideGap,
          leading.width + 2 * middleOffset - sideGap,
        );
      } else {
        left = leading.width + middleOffset;
      }
      positionChild(
        _ToolSlot.voice,
        Offset(
          ComposerTokens.stripInset + left,
          (size.height - voice.height) / 2,
        ),
      );
    }
    if (hasLeading) {
      positionChild(
        _ToolSlot.leading,
        Offset(ComposerTokens.stripInset, (size.height - leading.height) / 2),
      );
    }
  }

  @override
  bool shouldRelayout(_ToolStripLayout oldDelegate) =>
      oldDelegate.hasImage != hasImage ||
      oldDelegate.hasSend != hasSend ||
      oldDelegate.hasLeading != hasLeading ||
      oldDelegate.voiceActive != voiceActive ||
      oldDelegate.minimumVoiceWidth != minimumVoiceWidth;
}

class ComposerImageTool extends StatelessWidget {
  final VoidCallback? onPressed;
  final VoidCallback? onCamera;
  final String semanticLabel;

  const ComposerImageTool({
    super.key,
    required this.onPressed,
    this.onCamera,
    this.semanticLabel = '添加图片',
  });

  @override
  Widget build(BuildContext context) {
    final camera = onCamera;
    if (camera == null) {
      return _ComposerTool(
        icon: AppIcons.image,
        onPressed: onPressed,
        label: semanticLabel,
      );
    }
    final t = AppTokens.of(context);
    return SizedBox.square(
      dimension: ComposerTokens.tool,
      child: EditorDrawer.tapMenu(
        label: semanticLabel,
        enabled: onPressed != null,
        width: ComposerTokens.imageMenuWidth,
        radius: ComposerTokens.toolRadius,
        options: [
          _imageOption(t, 'attachment-camera', '拍照', AppIcons.camera, camera),
          _imageOption(
            t,
            'attachment-gallery',
            '从相册选择',
            AppIcons.image,
            () => onPressed?.call(),
          ),
        ],
        child: Icon(
          AppIcons.image,
          size: ComposerTokens.imageIcon,
          color: onPressed == null ? t.text3 : t.text2,
        ),
      ),
    );
  }

  EditorDrawerOption _imageOption(
    AppTokens t,
    String key,
    String label,
    IconData icon,
    VoidCallback onTap,
  ) => EditorDrawerOption(
    id: key,
    label: label,
    selected: false,
    onTap: onTap,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: ComposerTokens.imageIcon, color: t.text),
        const SizedBox(height: ComposerTokens.rightGap),
        Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: AppType.caption.copyWith(color: t.text2, height: 1.15),
        ),
      ],
    ),
  );
}

class ComposerEmojiTool extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool selected;

  const ComposerEmojiTool({
    super.key,
    required this.onPressed,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: _ComposerTool(
      icon: AppIcons.smile,
      onPressed: onPressed,
      label: '表情',
      selected: selected,
    ),
  );
}

class _ComposerTool extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String label;
  final bool selected;

  const _ComposerTool({
    required this.icon,
    required this.onPressed,
    required this.label,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final radius = BorderRadius.circular(ComposerTokens.toolRadius);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? t.accentFill : null,
        borderRadius: radius,
      ),
      child: PressHighlight(
        onTap: onPressed,
        semanticLabel: label,
        color: t.fill,
        borderRadius: radius,
        child: SizedBox.square(
          dimension: ComposerTokens.tool,
          child: Icon(
            icon,
            size: icon == AppIcons.image
                ? ComposerTokens.imageIcon
                : ComposerTokens.icon,
            color: selected
                ? t.accent
                : onPressed == null
                ? t.text3
                : t.text2,
          ),
        ),
      ),
    );
  }
}
