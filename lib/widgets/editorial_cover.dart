import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../design/display_text.dart';
import '../design/home_tokens.dart';
import '../design/shapes.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../models/models.dart';
import '../ui/balanced_title.dart';
import 'net_image.dart';

/// Only the image flies. The caption remains in its own layout on each page.
class EditorialCover extends StatelessWidget {
  final PortalArticle article;
  final String heroTag;
  final bool expanded;
  final String? eyebrow;
  final BoxFit fit;
  final bool showText;

  /// A sharper picture from the article itself, when one is known.
  final String? imageUrl;

  const EditorialCover({
    super.key,
    required this.article,
    required this.heroTag,
    this.expanded = false,
    this.eyebrow,
    this.fit = BoxFit.cover,
    this.showText = true,
    this.imageUrl,
  });

  static final _linkedSummary = RegExp(
    r'https?://|bilibili|youtube|youtu\.be',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final url = imageUrl ?? article.coverUrl;
    final feature = fit == BoxFit.contain;
    final framedPhoto = feature || expanded;
    Widget photo = url == null || url.isEmpty
        ? const SizedBox.expand()
        : NetImage(
            key: ValueKey(url),
            url: url,
            width: double.infinity,
            height: double.infinity,
            dimInDark: true,
            alignment: framedPhoto
                ? HomeFeatureTokens.imageAlignment
                : Alignment.center,
            decodeWidth: boundedImageDecodeWidth(
              MediaQuery.sizeOf(context).width,
              MediaQuery.devicePixelRatioOf(context),
            ),
          );
    if (framedPhoto) {
      // The article's own photo is decoded before it replaces the banner.
      photo = AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : HomeFeatureTokens.photoFade,
        layoutBuilder: (current, previous) =>
            Stack(fit: StackFit.expand, children: [...previous, ?current]),
        child: photo,
      );
    }
    final image = AppClip(
      radius: HomeTokens.shelfImageRadius,
      child: ColoredBox(
        key: feature ? const ValueKey('editorial-feature-photo') : null,
        color: t.fill,
        child: photo,
      ),
    );
    final hero = MediaQuery.disableAnimationsOf(context)
        ? image
        : Hero(
            tag: heroTag,
            transitionOnUserGestures: true,
            createRectTween: (begin, end) => RectTween(begin: begin, end: end),
            child: image,
          );
    if (!showText) return hero;
    final framed = AspectRatio(
      aspectRatio: HomeFeatureTokens.imageRatio,
      child: DecoratedBox(decoration: AppFaces.ring(t), child: hero),
    );
    if (expanded) return framed;
    final title = normalizeDisplayText(article.title);
    final category = article.categoryName?.trim();
    final raw = article.summary?.trim();
    final summary =
        raw != null && raw.isNotEmpty && !_linkedSummary.hasMatch(raw)
        ? normalizeDisplayText(raw)
        : null;
    final label =
        eyebrow ?? (category?.isNotEmpty == true ? category! : 'CHH 精选');
    if (!feature) return _articleTile(hero, title, label, category, summary);
    return Semantics(
      image: true,
      label: title,
      excludeSemantics: true,
      child: DecoratedBox(
        key: const ValueKey('editorial-feature-panel'),
        decoration: AppFaces.sheet(t),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: framed,
            ),
            Padding(
              padding: HomeFeatureTokens.padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      Text(
                        label,
                        style: AppType.footnote.copyWith(
                          color: t.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (category?.isNotEmpty == true && category != label)
                        Text(
                          '· $category',
                          style: AppType.footnote.copyWith(color: t.text3),
                        ),
                    ],
                  ),
                  const SizedBox(height: HomeFeatureTokens.titleGap),
                  BalancedTitle(
                    title,
                    key: const ValueKey('editorial-balanced-title'),
                    orphanMinLength: 2,
                    maxLines: 3,
                    style: HomeFeatureTokens.title.copyWith(color: t.text),
                  ),
                  if (summary != null) ...[
                    const SizedBox(height: HomeFeatureTokens.summaryGap),
                    Text(
                      summary,
                      style: HomeFeatureTokens.summary.copyWith(color: t.text2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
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

  // 独立文章列表保留原有图上标题和摘要。
  Widget _articleTile(
    Widget photo,
    String title,
    String label,
    String? category,
    String? summary,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final prominence = ((constraints.maxHeight - 260) / 160).clamp(0.0, 1.0);
      final inset = lerpDouble(20, 24, prominence)!;
      const ink = ImageColors.foreground;
      return Semantics(
        image: true,
        label: title,
        excludeSemantics: true,
        child: AppClip(
          radius: AppRadii.lg,
          child: Stack(
            fit: StackFit.expand,
            children: [
              photo,
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .28, .48, 1],
                    colors: [
                      for (final alpha in [.34, .02, .12, .92])
                        ImageColors.shade.withValues(alpha: alpha),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: inset,
                top: inset,
                right: 64,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.footnote.copyWith(
                    color: ink.withValues(alpha: .9),
                    fontWeight: FontWeight.w600,
                    letterSpacing: .6,
                  ),
                ),
              ),
              Positioned(
                left: inset,
                right: inset,
                bottom: inset,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BalancedTitle(
                      title,
                      maxLines: 3,
                      style: TextStyle(
                        color: ink,
                        fontSize: lerpDouble(
                          AppType.sizeTitle2,
                          AppType.sizeLargeTitle,
                          prominence,
                        ),
                        height: 1.22,
                        letterSpacing: -.55,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (summary != null &&
                        MediaQuery.textScalerOf(context).scale(1) < 1.4) ...[
                      const SizedBox(height: 12),
                      Text(
                        summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.footnote.copyWith(
                          color: ink.withValues(alpha: .84),
                          height: 1.6,
                        ),
                      ),
                    ] else if (category?.isNotEmpty == true &&
                        category != label) ...[
                      const SizedBox(height: 10),
                      Text(
                        category!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.footnote.copyWith(
                          color: ink.withValues(alpha: .82),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
