import 'dart:ui' as ui;

import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/home_tokens.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/design/shapes.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/widgets/editorial_article_route.dart';
import 'package:chh_app/widgets/editorial_cover.dart';
import 'package:chh_app/widgets/net_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _SeekableCoverRoute extends EditorialArticleRoute {
  _SeekableCoverRoute({required super.builder});

  void seek(double value) => controller!.value = value;
}

Future<void> seedImage(String url, int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xff8899aa),
  );
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  final provider = boundedNetworkImage(url, boundedImageDecodeWidth(800, 1));
  final key = await provider.obtainKey(ImageConfiguration.empty);
  PaintingBinding.instance.imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
  );
  await Future<void>.delayed(Duration.zero);
}

Widget cover(
  PortalArticle article, {
  bool reduced = false,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  theme: buildAppTheme(brightness),
  home: MediaQuery(
    data: const MediaQueryData(
      size: Size(800, 600),
    ).copyWith(disableAnimations: reduced),
    child: Scaffold(
      body: Center(
        child: SizedBox(
          width: 360,
          child: EditorialCover(
            article: article,
            heroTag: 'feature-test',
            eyebrow: '本期精选',
            fit: BoxFit.contain,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('H2 keeps image, category, title and summary on one sheet', (
    tester,
  ) async {
    const short = PortalArticle(aid: 919100, title: '部分.特别');
    const long = PortalArticle(aid: 919101, title: '部分.特别', summary: '遍地开花,PC');
    await tester.pumpWidget(cover(short));
    final card = find.byType(EditorialCover);
    final initialHeight = tester.getSize(card).height;
    expect(find.text('部分。特别'), findsOneWidget);
    final panel = find.byKey(const ValueKey('editorial-feature-panel'));
    expect(
      (tester.widget<DecoratedBox>(panel).decoration as BoxDecoration).color,
      AppTokens.of(tester.element(panel)).sheet,
    );
    final image = find.byKey(const ValueKey('editorial-feature-photo'));
    expect(find.descendant(of: panel, matching: image), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.text('部分。特别')),
      findsOneWidget,
    );
    expect(tester.getTopLeft(image).dx - tester.getTopLeft(panel).dx, 6);
    // Every feature shares one frame, whatever shape its photo has.
    expect(tester.getSize(image).aspectRatio, closeTo(4 / 3, .0001));
    expect(
      tester.getBottomLeft(image).dy,
      lessThan(tester.getTopLeft(find.text('部分。特别')).dy),
    );
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pumpWidget(cover(long));
    expect(find.text('遍地开花，PC'), findsOneWidget);
    expect(tester.getSize(card).height, initialHeight + 6 + 15 * 1.6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading skeleton estimate matches a two-line feature card', (
    tester,
  ) async {
    // 20 号标题约 16 字一行，15 号摘要约 21 字一行：各排满两行。
    final article = PortalArticle(
      aid: 919102,
      title: '书' * 20,
      summary: '摘' * 60,
    );
    await tester.pumpWidget(cover(article));
    final height = tester.getSize(find.byType(EditorialCover)).height;
    expect(
      HomeFeatureTokens.estimatedHeight(360, TextScaler.noScaling),
      moreOrLessEquals(height, epsilon: 1),
    );
  });

  testWidgets(
    'dark H2 uses one static dimmed portal cover and respects reduced motion',
    (tester) async {
      const url = 'https://fixture.invalid/h2.png';
      await tester.runAsync(() => seedImage(url, 585, 246));
      await tester.pumpWidget(
        cover(
          const PortalArticle(aid: 918723, title: '横图', coverUrl: url),
          reduced: true,
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();
      final img = tester.widget<NetImage>(find.byType(NetImage));
      expect(img.url, url);
      expect(img.dimInDark, isTrue);
      expect(find.byType(Hero), findsNothing);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
  testWidgets(
    'feature title balances a short last line and stays inside at double text size',
    (tester) async {
      const title = '甲乙丙丁戊己庚辛壬癸甲乙丙丁戊己庚';
      const article = PortalArticle(aid: 918724, title: title);
      const titleKey = ValueKey('editorial-balanced-title');
      for (final scale in [1.0, 2.0]) {
        for (final viewport in [392.0, 320.0]) {
          final cardWidth = viewport - HomeTokens.inset * 2;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(viewport, 700),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: cardWidth,
                      child: const EditorialCover(
                        article: article,
                        heroTag: 'balanced',
                        fit: BoxFit.contain,
                        eyebrow: '本期精选',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final titleWidget = tester.widget<Text>(find.text(title));
          final available = cardWidth - HomeFeatureTokens.padding.horizontal;
          final original = TextPainter(
            text: TextSpan(text: title, style: titleWidget.style),
            textDirection: TextDirection.ltr,
            textScaler: TextScaler.linear(scale),
          )..layout(maxWidth: available);
          final balancedWidth = tester.getSize(find.byKey(titleKey)).width;
          final balanced = TextPainter(
            text: TextSpan(text: title, style: titleWidget.style),
            textDirection: TextDirection.ltr,
            textScaler: TextScaler.linear(scale),
          )..layout(maxWidth: balancedWidth);
          if (scale == 1 && viewport == 392) {
            final before = original.computeLineMetrics();
            final after = balanced.computeLineMetrics();
            expect(after.length, before.length);
            expect(after.last.width, greaterThan(before.last.width));
            expect(balancedWidth, lessThan(available * .8));
          }
          expect(balancedWidth, lessThanOrEqualTo(available));
          final titleRect = tester.getRect(find.byKey(titleKey));
          final coverRect = tester.getRect(find.byType(EditorialCover));
          expect(titleRect.left, greaterThanOrEqualTo(coverRect.left));
          expect(titleRect.right, lessThanOrEqualTo(coverRect.right));
          expect(titleRect.top, greaterThanOrEqualTo(coverRect.top));
          expect(tester.takeException(), isNull);
          original.dispose();
          balanced.dispose();
        }
      }
    },
  );
  testWidgets('Hero keeps 16dp image corners and retains the pop photo', (
    tester,
  ) async {
    const url = 'https://static.chiphell.com/feature-corner-flight.jpg';
    const article = PortalArticle(aid: 918725, title: '转场连续性', coverUrl: url);
    final navigator = GlobalKey<NavigatorState>();
    Widget photo({bool expanded = false}) => SizedBox(
      width: expanded ? 800 : 360,
      height: expanded ? 500 : 400,
      child: EditorialCover(
        article: article,
        heroTag: 'corner-flight',
        expanded: expanded,
        fit: BoxFit.contain,
      ),
    );
    await tester.runAsync(() => seedImage(url, 400, 160));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        navigatorKey: navigator,
        home: Scaffold(body: Center(child: photo())),
      ),
    );
    await tester.pumpAndSettle();
    final route = _SeekableCoverRoute(
      builder: (_) => Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: photo(expanded: true),
        ),
      ),
    );
    navigator.currentState!.push(route);
    await tester.pump();
    await tester.pump();
    final paintedPhoto = find.byKey(const ValueKey('editorial-feature-photo'));
    double flightRadius() => tester
        .widget<AppClip>(
          find.ancestor(of: paintedPhoto, matching: find.byType(AppClip)).first,
        )
        .radius!;
    route.seek(.999);
    await tester.pump();
    expect(flightRadius(), 16);
    route.seek(1);
    await tester.pumpAndSettle();

    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump();
    final featureState = tester.state(
      find.descendant(of: paintedPhoto, matching: find.byType(Image)),
    );
    route.seek(.999);
    await tester.pump();
    expect(flightRadius(), 16);
    route.seek(.984);
    await tester.pump(const Duration(milliseconds: 16));
    expect(flightRadius(), 16);
    expect(featureState.mounted, isTrue);
    expect(
      tester.state(
        find.descendant(of: paintedPhoto, matching: find.byType(Image)),
      ),
      same(featureState),
    );
    route.seek(0);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });
}
