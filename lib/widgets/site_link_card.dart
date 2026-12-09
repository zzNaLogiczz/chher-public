/// Shared previews for adjacent in-site links; metadata uses the existing cache.
library;

import 'package:flutter/material.dart';

import '../core/link_target.dart';
import '../data/link_preview_repository.dart';
import '../design/display_text.dart';
import '../design/shapes.dart';
import '../design/link_card_tokens.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../di.dart';
import '../models/models.dart';
import '../ui/feedback.dart' show SkeletonPulse;
import '../ui/press.dart';
import 'link_opener.dart';

typedef SiteLinkOpener = void Function(LinkTarget target, String title);

bool _urlLabel(String label) =>
    label.trim().isEmpty ||
    RegExp(
      r'^(?:https?://|/|www\.|(?:thread|article)-\d|(?:forum|portal)\.php|(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?(?:[/?#]|$))',
      caseSensitive: false,
    ).hasMatch(label.trim());

String siteLinkFallbackTitle(SiteLinkBlock block) => _urlLabel(block.label)
    ? (block.target is ThreadLink ? '站内帖子' : '站内文章')
    : block.label.trim();

class SiteLinkCard extends StatelessWidget {
  final SiteLinkBlock block;
  final bool compact;
  final LinkPreviewRepository? repository;
  final SiteLinkOpener? onOpen;

  const SiteLinkCard({
    super.key,
    required this.block,
    this.compact = false,
    this.repository,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) => SiteLinkGroupCard(
    blocks: [block],
    compact: compact,
    repository: repository,
    onOpen: onOpen,
  );
}

class SiteLinkGroupCard extends StatefulWidget {
  final List<SiteLinkBlock> blocks;
  final bool compact;
  final bool grouped;
  final bool first;
  final bool last;
  final LinkPreviewRepository? repository;
  final SiteLinkOpener? onOpen;

  const SiteLinkGroupCard({
    super.key,
    required this.blocks,
    this.compact = false,
    this.grouped = false,
    this.first = true,
    this.last = true,
    this.repository,
    this.onOpen,
  });

  @override
  State<SiteLinkGroupCard> createState() => _SiteLinkGroupCardState();
}

class _PreviewEntry {
  final LinkTarget target;
  LinkPreview? preview;
  bool loading;
  _PreviewEntry(this.target, this.preview, {required this.loading});
}

class _SiteLinkGroupCardState extends State<SiteLinkGroupCard> {
  final _entries = <String, _PreviewEntry>{};
  LinkPreviewRepository get _repo => widget.repository ?? linkPreviewRepo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SiteLinkGroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) _entries.clear();
    _load();
  }

  void _load() {
    final keys = widget.blocks.map((b) => b.target.key).toSet();
    _entries.removeWhere((key, _) => !keys.contains(key));
    for (final block in widget.blocks) {
      final target = block.target;
      if (_entries.containsKey(target.key)) continue;
      final hit = _repo.cached(target);
      final entry = _PreviewEntry(
        target,
        hit,
        loading: hit == null && !_repo.hasFailed(target),
      );
      _entries[target.key] = entry;
      if (!entry.loading) continue;
      _repo.preview(target).then((preview) {
        if (!mounted || _entries[target.key] != entry) return;
        setState(() {
          entry.preview = preview;
          entry.loading = false;
        });
      });
    }
  }

  void _open(SiteLinkBlock block) {
    final title =
        _entries[block.target.key]?.preview?.title ??
        siteLinkFallbackTitle(block);
    if (widget.onOpen case final open?) {
      open(block.target, title);
    } else {
      openLinkTarget(context, block.target, title: title);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildCard);

  Widget _buildCard(BuildContext context, BoxConstraints constraints) {
    final t = AppTokens.of(context);
    final compact = widget.compact;
    final radius = Radius.circular(
      compact ? LinkCardTokens.compactRadius : LinkCardTokens.radius,
    );
    final inset = compact ? LinkCardTokens.compactInset : LinkCardTokens.inset;
    final geometries = [
      for (final block in widget.blocks)
        _RowGeometry(
          context,
          compact: compact,
          width: constraints.maxWidth,
          title: normalizeDisplayText(
            _entries[block.target.key]?.preview?.title ??
                siteLinkFallbackTitle(block),
          ),
        ),
    ];
    final background = t.bg;
    final card = Container(
      key: const ValueKey('site-link-card-frame'),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.all(radius),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.all(radius),
        border: Border.all(color: LinkCardTokens.frame(t)),
      ),
      child: AppClip.borderRadius(
        borderRadius: BorderRadius.all(radius),
        child: SkeletonPulse(
          active: _entries.values.any((e) => e.loading),
          immediate: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, block) in widget.blocks.indexed) ...[
                if (index > 0)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: DecoratedBox(
                      key: ValueKey('site-link-separator-$index'),
                      decoration: BoxDecoration(
                        color: LinkCardTokens.separator(t),
                      ),
                      child: const SizedBox(width: double.infinity, height: .5),
                    ),
                  ),
                if (_entries[block.target.key]!.loading)
                  _SkeletonRow(
                    key: ValueKey((index, block.target.key)),
                    entry: _entries[block.target.key]!,
                    geometry: geometries[index],
                  )
                else
                  _PreviewRow(
                    key: ValueKey((index, block.target.key)),
                    block: block,
                    entry: _entries[block.target.key]!,
                    geometry: geometries[index],
                    grouped: widget.grouped,
                    now: _repo.now(),
                    onOpen: () => _open(block),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    return card;
  }
}

class _RowGeometry {
  late final double titleHeight;
  late final int titleLines;
  final bool compact;
  final double forumHeight;
  final double metaHeight;
  _RowGeometry(
    BuildContext context, {
    required this.compact,
    required double width,
    required String title,
  }) : forumHeight = _scaledTextHeight(
         context,
         compact ? LinkCardTokens.compactCategory : LinkCardTokens.category,
       ),
       metaHeight = _scaledTextHeight(
         context,
         compact ? LinkCardTokens.compactMetadata : LinkCardTokens.metadata,
       ) {
    final defaults = DefaultTextStyle.of(context);
    var style = defaults.style.merge(titleStyle);
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final painter = TextPainter(
      text: TextSpan(text: title, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      textHeightBehavior:
          defaults.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context),
      maxLines: LinkCardTokens.titleLines,
      ellipsis: '…',
    )..layout(maxWidth: (width - padding.horizontal).clamp(0, double.infinity));
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    titleLines = painter.computeLineMetrics().length;
    titleHeight = titleLines * lineHeight;
    painter.dispose();
  }
  static double _scaledTextHeight(BuildContext context, TextStyle style) =>
      MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
  double get textHeight =>
      forumHeight +
      LinkCardTokens.categoryBottomGap +
      titleHeight +
      (compact
          ? LinkCardTokens.compactMetadataTopGap
          : LinkCardTokens.metadataTopGap) +
      metaHeight;
  double get rowHeight => textHeight;
  EdgeInsets get padding => compact
      ? EdgeInsets.fromLTRB(
          LinkCardTokens.compactInset,
          LinkCardTokens.compactPadding.top,
          LinkCardTokens.compactInset,
          LinkCardTokens.compactPadding.bottom,
        )
      : EdgeInsets.fromLTRB(
          LinkCardTokens.inset,
          LinkCardTokens.rowPadding.top,
          LinkCardTokens.inset,
          LinkCardTokens.rowPadding.bottom,
        );
  TextStyle get categoryStyle =>
      compact ? LinkCardTokens.compactCategory : LinkCardTokens.category;
  TextStyle get titleStyle =>
      compact ? LinkCardTokens.compactTitle : LinkCardTokens.title;
  TextStyle get metaStyle =>
      compact ? LinkCardTokens.compactMetadata : LinkCardTokens.metadata;
}

class _SkeletonRow extends StatelessWidget {
  final _PreviewEntry entry;
  final _RowGeometry geometry;
  const _SkeletonRow({super.key, required this.entry, required this.geometry});
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final g = geometry;
    Widget bar(double factor, double height, String key) =>
        FractionallySizedBox(
          widthFactor: factor,
          alignment: Alignment.centerLeft,
          child: Container(
            key: ValueKey(key),
            height: height,
            decoration: BoxDecoration(
              color: LinkCardTokens.skeleton(t),
              borderRadius: BorderRadius.circular(
                LinkCardTokens.skeletonRadius,
              ),
            ),
          ),
        );
    return Padding(
      padding: g.padding,
      child: SizedBox(
        height: g.rowHeight,
        child: AnimatedOpacity(
          opacity: entry.loading ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? AppMotion.reducedFade
              : AppMotion.fade,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: g.forumHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: bar(
                    LinkCardTokens.skeletonForumWidth,
                    LinkCardTokens.skeletonForumHeight,
                    'site-card-forum-placeholder',
                  ),
                ),
              ),
              const SizedBox(height: LinkCardTokens.categoryBottomGap),
              SizedBox(
                height: g.titleHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: bar(
                    LinkCardTokens.skeletonTitleWidth,
                    LinkCardTokens.skeletonTitleBarHeight,
                    'site-card-title-placeholder',
                  ),
                ),
              ),
              SizedBox(
                height: g.compact
                    ? LinkCardTokens.compactMetadataTopGap
                    : LinkCardTokens.metadataTopGap,
              ),
              SizedBox(
                height: g.metaHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: bar(
                    LinkCardTokens.skeletonMetadataWidth,
                    LinkCardTokens.skeletonMetadataHeight,
                    'site-card-metadata-placeholder',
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

class _PreviewRow extends StatelessWidget {
  final SiteLinkBlock block;
  final _PreviewEntry entry;
  final _RowGeometry geometry;
  final bool grouped;
  final DateTime now;
  final VoidCallback onOpen;
  const _PreviewRow({
    super.key,
    required this.block,
    required this.entry,
    required this.geometry,
    required this.grouped,
    required this.now,
    required this.onOpen,
  });
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final g = geometry;
    final preview = entry.preview;
    final title = normalizeDisplayText(
      preview?.title ??
          (_urlLabel(block.label) ? '暂时读不到标题' : siteLinkFallbackTitle(block)),
    );
    final failed = !entry.loading && preview == null;
    final forum =
        preview?.forum ??
        (preview?.isThread == false || block.target is! ThreadLink
            ? [
                '门户',
                ?preview?.category,
              ].where((part) => part.isNotEmpty).join(' · ')
            : '站内帖子');
    final author = preview?.floorAuthor ?? preview?.author;
    final floor = preview?.floor;
    final parts = <String>[
      if (floor case final number?) '$number楼',
      if (author case final value? when value.isNotEmpty) value,
      if (preview case final value?) value.source(now: now),
    ];
    return PressScale(
      scale: grouped ? 1 : 0.985,
      pressedColor: LinkCardTokens.pressed(t),
      pressedRadius: 0,
      onTap: onOpen,
      semanticLabel:
          '${preview?.isThread == false || block.target is! ThreadLink ? '文章' : '帖子'}，$title，$forum，'
          '${parts.where((part) => part.isNotEmpty).join('，')}',
      child: Padding(
        padding: g.padding,
        child: AnimatedOpacity(
          opacity: entry.loading ? 0 : 1,
          duration: MediaQuery.disableAnimationsOf(context)
              ? AppMotion.reducedFade
              : AppMotion.fade,
          child: entry.loading
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: g.forumHeight,
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              forum,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: g.categoryStyle.copyWith(color: t.accent),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 1),
                            child: Icon(
                              Icons.chevron_right,
                              size: g.categoryStyle.fontSize,
                              color: t.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: LinkCardTokens.categoryBottomGap),
                    SizedBox(
                      height: g.titleHeight,
                      child: Text(
                        title,
                        maxLines: LinkCardTokens.titleLines,
                        overflow: TextOverflow.ellipsis,
                        style: g.titleStyle.copyWith(
                          color: failed && _urlLabel(block.label)
                              ? t.text2
                              : t.text,
                          fontWeight: failed && _urlLabel(block.label)
                              ? FontWeight.w500
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: g.compact
                          ? LinkCardTokens.compactMetadataTopGap
                          : LinkCardTokens.metadataTopGap,
                    ),
                    SizedBox(
                      height: g.metaHeight,
                      child: failed
                          ? Text(
                              '点开查看',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: g.metaStyle.copyWith(color: t.text3),
                            )
                          : Row(
                              children: [
                                for (final (index, part) in parts.indexed) ...[
                                  if (index > 0)
                                    Padding(
                                      padding: EdgeInsetsDirectional.symmetric(
                                        horizontal:
                                            LinkCardTokens.metadataSeparatorGap,
                                      ),
                                      child: Text(
                                        '·',
                                        style: g.metaStyle.copyWith(
                                          color: t.text3,
                                        ),
                                      ),
                                    ),
                                  Flexible(
                                    child: Text(
                                      part,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: g.metaStyle.copyWith(
                                        color:
                                            index == 1 ||
                                                (floor == null && index == 0)
                                            ? t.text2
                                            : t.text3,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
