import 'dart:ui' show Size;

import '../models/models.dart';
import 'editorial_cover_cache.dart';
import 'portal_repository.dart';

/// One attempt per featured article for this feed lifetime, including failures.
class FeaturedCoverPrefetch {
  final PortalRepository repository;
  final EditorialCoverCache cache;
  final Future<Size?> Function(String url) imageSize;
  final _attempted = <int>{};

  FeaturedCoverPrefetch({
    required this.repository,
    required this.cache,
    required this.imageSize,
  });

  /// The feature frame is 4:3. A sharp photo of almost any shape crops well
  /// into it; a thin banner or a long screenshot does not.
  static bool fitsFeature(Size size) =>
      size.width.isFinite &&
      size.height.isFinite &&
      size.width >= minWidth &&
      size.height >= size.width * .45 &&
      size.height <= size.width * 1.8;

  /// Decoded pixels; the portal banner itself is 585 wide.
  static const minWidth = 480.0;

  Future<void> fetch(
    int aid, {
    Future<bool> Function()? waitUntilVisible,
  }) async {
    if (aid <= 0 || cache.lookup(aid) != null || !_attempted.add(aid)) return;
    try {
      await cache.load();
      if (waitUntilVisible != null && !await waitUntilVisible()) return;
      if (cache.lookup(aid) != null) return;
      final content = await repository.openArticle(aid);
      if (content is! ArticleContent) return;
      final first = content.detail.content.whereType<ImageBlock>().firstOrNull;
      if (first == null) return;
      if (waitUntilVisible != null && !await waitUntilVisible()) return;
      final size = await imageSize(first.url);
      if (size == null || !fitsFeature(size)) return;
      if (waitUntilVisible != null && !await waitUntilVisible()) return;
      // A foreground read can complete while the background request is pending.
      if (cache.lookup(aid) == null) await cache.remember(aid, first.url);
    } catch (_) {
      // Optional artwork never replaces content with an error or retries itself.
    }
  }
}
