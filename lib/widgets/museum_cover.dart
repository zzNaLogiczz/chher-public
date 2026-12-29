/// 藏品小图:直接读 media 里的文件,按显示尺寸解码。
library;

import 'package:flutter/material.dart';

import '../design/museum_tokens.dart';
import '../design/tokens.dart';
import '../di.dart';
import '../museum/museum_models.dart';

class MuseumCover extends StatelessWidget {
  const MuseumCover({
    super.key,
    required this.entry,
    required this.width,
    required this.height,
    this.radius,
  });

  final BorderRadius? radius;

  final MuseumEntry entry;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final file = museumStore.mediaAt(entry.cover);
    return ClipRRect(
      borderRadius: radius ?? MuseumTokens.thumbRadius,
      child: SizedBox(
        width: width,
        height: height,
        child: ColoredBox(
          color: t.surface2,
          child: file == null
              ? null
              : Image(
                  // 横图按高、竖图按宽都够清晰:短边至少是显示边长的两倍像素。
                  image: ResizeImage(
                    FileImage(file),
                    width: (height * MediaQuery.devicePixelRatioOf(context) * 2)
                        .round(),
                  ),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  color: t.isDark ? MuseumTokens.darkDim : null,
                  colorBlendMode: t.isDark ? BlendMode.modulate : null,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  excludeFromSemantics: true,
                ),
        ),
      ),
    );
  }
}
