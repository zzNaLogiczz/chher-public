/// 「我的」页的馆藏卡。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/icons.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../pages/museum_page.dart';
import '../ui/press.dart';
import 'museum_cover.dart';

class MuseumMeCard extends StatelessWidget {
  const MuseumMeCard({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: museumStore,
    builder: (context, _) {
      if (!museumStore.available) return const SizedBox.shrink();
      final t = AppTokens.of(context);
      final covers = museumStore.recent
          .where((entry) => entry.cover != null)
          .take(3)
          .toList();
      final count = museumStore.length;
      final gone = museumStore.goneCount;
      return Padding(
        // 和快捷入口之间的间距跟着卡片走,没有卡片时不留空。
        padding: const EdgeInsets.only(bottom: MeTokens.cardGap),
        child: PressScale(
          key: const ValueKey('me-museum'),
          scale: AppPressScale.card,
          semanticLabel: '馆藏',
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const MuseumPage())),
          child: DecoratedBox(
            decoration: AppFaces.sheet(t),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
              child: Row(
                children: [
                  if (covers.isNotEmpty) ...[
                    SizedBox(
                      width: 44 + 16 * (covers.length - 1),
                      height: 52,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (final (index, entry) in covers.indexed)
                            Positioned(
                              left: index * 16,
                              child: Transform.rotate(
                                angle: const [-6, 1, 7][index] * math.pi / 180,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: MuseumTokens.thumbRadius,
                                    boxShadow: MuseumTokens.stackShadow(t),
                                  ),
                                  child: MuseumCover(
                                    entry: entry,
                                    width: 44,
                                    height: 52,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '馆藏',
                          style: AppType.headline.copyWith(color: t.text),
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: count == 0 ? '还没有藏品' : '$count 件'),
                              if (gone > 0)
                                TextSpan(
                                  text: ' · $gone 件论坛上已看不到',
                                  style: TextStyle(color: t.text2),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.footnote.copyWith(color: t.text3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Icon(AppIcons.forward, size: 16, color: t.text3),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
