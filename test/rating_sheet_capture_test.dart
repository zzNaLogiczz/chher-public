/// Explicit visual run only:
/// flutter test --dart-define=CHH_RATING_CAPTURE=true test/rating_sheet_capture_test.dart
/// Writes build/qa/rating-1211/*.png with a system CJK font.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:chh_app/data/post_interaction_drafts.dart';
import 'package:chh_app/data/post_interaction_repository.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/models/models.dart';
import 'package:chh_app/models/post_interaction.dart';
import 'package:chh_app/network/chh_client.dart';
import 'package:chh_app/widgets/post_interaction_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smooth_sheets/smooth_sheets.dart';

const _enabled = bool.fromEnvironment(
  'CHH_RATING_CAPTURE',
  defaultValue: false,
);

class _Repository extends PostInteractionRepository {
  final RateScoreType evil;
  _Repository(this.evil) : super(ChhClient(fetchers: []));

  @override
  Future<PostRateForm> rateForm({
    required int tid,
    required int pid,
    Uri? pageUrl,
  }) async => PostRateForm(
    tid: tid,
    pid: pid,
    action: Uri.parse('https://example.invalid/forum.php'),
    pageUrl: Uri.parse('https://example.invalid/'),
    formhash: 'fake',
    sessionIdentity: 'alice',
    scoreTypes: [evil],
    reasons: const ['非常赞同', '就是NB', '666', '支持一下', '学到了'],
  );
}

Future<void> _fonts() async {
  final cjk = File('/System/Library/Fonts/STHeiti Medium.ttc');
  for (final family in ['Roboto', 'Ahem', '.SF UI Text', '.SF Pro Text']) {
    await (FontLoader(
      family,
    )..addFont(cjk.readAsBytes().then(ByteData.sublistView))).load();
  }
}

void main() {
  final cases = [
    (
      name: 'a-390-light',
      width: 390.0,
      dark: false,
      style: AppearanceStyle.cinnabar,
      scale: 1.0,
      min: 0,
      max: 10,
      left: 100,
      pick: 6,
      notify: false,
    ),
    (
      name: 'b-390-dark',
      width: 390.0,
      dark: true,
      style: AppearanceStyle.cinnabar,
      scale: 1.0,
      min: 0,
      max: 10,
      left: 100,
      pick: 6,
      notify: true,
    ),
    (
      name: 'c-390-zero-misty',
      width: 390.0,
      dark: false,
      style: AppearanceStyle.misty,
      scale: 1.0,
      min: 0,
      max: 10,
      left: 100,
      pick: 0,
      notify: false,
    ),
    (
      name: 'd-390-wide-30',
      width: 390.0,
      dark: false,
      style: AppearanceStyle.cinnabar,
      scale: 1.0,
      min: 0,
      max: 30,
      left: 100,
      pick: 12,
      notify: false,
    ),
    (
      name: 'e-390-signed-dark',
      width: 390.0,
      dark: true,
      style: AppearanceStyle.cinnabar,
      scale: 1.0,
      min: -10,
      max: 30,
      left: 100,
      pick: -6,
      notify: false,
    ),
    (
      name: 'f-390-quota-6',
      width: 390.0,
      dark: false,
      style: AppearanceStyle.cinnabar,
      scale: 1.0,
      min: 0,
      max: 10,
      left: 6,
      pick: 6,
      notify: false,
    ),
    (
      name: 'g-320-dark-large',
      width: 320.0,
      dark: true,
      style: AppearanceStyle.cinnabar,
      scale: 1.3,
      min: -10,
      max: 30,
      left: 100,
      pick: 14,
      notify: false,
    ),
  ];
  for (final c in cases) {
    testWidgets('rating sheet capture ${c.name}', (tester) async {
      await tester.runAsync(_fonts);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(c.width, 844);
      tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
      tester.view.padding = tester.view.viewPadding;
      addTearDown(tester.view.reset);
      final store = PostInteractionDraftStore();
      await store.put(
        PostInteractionDraftStore.key('alice', 7, 9, 'rating'),
        PostInteractionDraft(scores: {'score1': c.pick}, notify: c.notify),
      );
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(
              c.dark ? Brightness.dark : Brightness.light,
              c.style,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(c.scale),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              backgroundColor: c.dark
                  ? const Color(0xFF000000)
                  : const Color(0xFF8A8580),
              body: Padding(
                padding: const EdgeInsets.only(top: 55),
                child: SheetViewport(
                  child: PostInteractionSheet(
                    kind: PostInteractionKind.rating,
                    tid: 7,
                    post: const Post(
                      pid: 9,
                      floor: 229,
                      author: 'Lumen',
                      timeRaw: '',
                      content: [],
                    ),
                    repository: _Repository(
                      RateScoreType(
                        fieldName: 'score1',
                        label: '邪恶指数',
                        min: c.min,
                        max: c.max,
                        remaining: c.left,
                      ),
                    ),
                    sessionIdentity: () => 'alice',
                    drafts: store,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);
      if (c.name.startsWith('a-')) {
        await tester.tap(find.byKey(const ValueKey('rating-reason-就是NB')));
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.pump();
      final out = File('build/qa/rating-1211/${c.name}.png');
      await tester.runAsync(() async {
        await out.parent.create(recursive: true);
        final render =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await out.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }, skip: !_enabled);
  }
}
