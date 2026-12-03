import 'package:chh_app/design/composer_tokens.dart';
import 'package:chh_app/design/icons.dart';
import 'package:chh_app/design/theme.dart';
import 'package:chh_app/design/tokens.dart';
import 'package:chh_app/ui/app_button.dart';
import 'package:chh_app/widgets/composer/composer_tool_strip.dart';
import 'package:chh_app/widgets/composer/voice_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _leadingKey = ValueKey('leading');
const _formattingKey = ValueKey('formatting');
const _imageKey = ValueKey('image');
const _sendKey = ValueKey('send');

Widget _app({
  double width = 390,
  double scale = 1,
  bool voice = false,
  bool voiceActive = false,
  bool image = false,
  bool leading = false,
  bool formatting = false,
  bool showSend = true,
  String label = '发送',
  AppButtonState state = AppButtonState.idle,
  VoidCallback? send,
  Brightness brightness = Brightness.light,
  AppearanceStyle appearance = AppearanceStyle.cinnabar,
}) => MaterialApp(
  theme: buildAppTheme(brightness, appearance),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: ComposerToolStrip(
            voice: voice ? const VoiceCapsule() : null,
            voiceActive: voiceActive,
            formatting: formatting
                ? const SizedBox.square(
                    key: _formattingKey,
                    dimension: ComposerTokens.tool,
                  )
                : null,
            leading: leading
                ? const SizedBox.square(
                    key: _leadingKey,
                    dimension: ComposerTokens.tool,
                  )
                : null,
            image: image
                ? ComposerImageTool(
                    key: _imageKey,
                    onPressed: () {},
                    onCamera: () {},
                  )
                : null,
            send: showSend
                ? AppButton(
                    key: _sendKey,
                    label: label,
                    variant: AppButtonVariant.composerSend,
                    state: state,
                    onPressed: send,
                  )
                : null,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('new thread keeps its centered capsule and has no voice action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final voice = find.bySemanticsLabel('语音输入');
    final strip = find.byType(ComposerToolStrip);
    await tester.pumpWidget(
      _app(
        width: 411,
        voice: true,
        formatting: true,
        leading: true,
        image: true,
        showSend: false,
      ),
    );
    final rect = tester.getRect(voice);
    expect(rect.size, const Size(124, 36));
    expect(rect.center, tester.getCenter(strip));
    expect(rect.left - tester.getRect(find.byKey(_leadingKey)).right, 47.5);
    expect(tester.getRect(find.byKey(_imageKey)).left - rect.right, 91.5);
    expect(
      tester
          .getSemantics(voice)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );
    semantics.dispose();
  });

  testWidgets('send capsule follows the label width and stays right aligned', (
    tester,
  ) async {
    final strip = find.byType(ComposerToolStrip);
    final surface = find.byKey(AppButton.surfaceKey);
    final send = find.byKey(_sendKey);
    final image = find.byKey(_imageKey);
    await tester.pumpWidget(_app(voice: true, image: true));
    final pill = tester.getRect(surface);
    expect(pill.width, 60);
    expect(pill.right, tester.getRect(strip).right - ComposerTokens.stripInset);
    expect(pill.height, ComposerTokens.sendHeight);
    expect(tester.getSize(send).height, ComposerTokens.tool);

    for (final (label, state, width) in [
      ('发送', AppButtonState.idle, 60),
      ('发送中', AppButtonState.busy, 75),
      ('已发送', AppButtonState.success, 75),
      ('重试发送', AppButtonState.idle, 90),
    ]) {
      await tester.pumpWidget(
        _app(voice: true, image: true, label: label, state: state, send: () {}),
      );
      await tester.pump();
      final current = tester.getRect(surface);
      expect(current.right, pill.right);
      expect(current.width, width);
      expect(
        tester.getRect(image).right,
        current.left - ComposerTokens.rightGap,
      );
    }
  });

  for (final width in [320.0, 280.0]) {
    testWidgets('voice and tools fit at ${width}px with large type', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(width: width, scale: 2, voice: true, image: true),
      );
      final voice = tester.getRect(find.bySemanticsLabel('语音输入'));
      final image = tester.getRect(find.byKey(_imageKey));
      final send = tester.getRect(find.byKey(_sendKey));
      expect(
        image.left - voice.right,
        greaterThanOrEqualTo(ComposerTokens.capsuleMinSideGap),
      );
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('按住说话'))
            .didExceedMaxLines,
        isFalse,
      );
      expect(image.right, lessThanOrEqualTo(send.left));
      expect(image.width, ComposerTokens.tool);
      expect(send.width, greaterThanOrEqualTo(ComposerTokens.tool));

      await tester.pumpWidget(_app(width: width, scale: 2, image: true));
      expect(find.bySemanticsLabel('语音输入'), findsNothing);
      expect(tester.getRect(find.byKey(_imageKey)), image);
      expect(tester.getRect(find.byKey(_sendKey)), send);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  for (final width in [411.0, 360.0]) {
    testWidgets(
      'full rich toolbar balances both gaps in all send states at $width',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final voice = find.bySemanticsLabel('语音输入');
        final track = find.byType(ComposerToolStrip);
        var sent = 0;
        for (final (label, state, preferredSendWidth) in [
          ('发送', AppButtonState.idle, 60),
          ('发送中', AppButtonState.busy, 75),
          ('重试发送', AppButtonState.idle, 90),
          ('已发送', AppButtonState.success, 75),
        ]) {
          await tester.pumpWidget(
            _app(
              width: width,
              voice: true,
              formatting: true,
              leading: true,
              image: true,
              label: label,
              state: state,
              send: () => sent++,
            ),
          );
          await tester.pump();
          final capsule = tester.getRect(voice);
          final tools = [
            for (final key in [_formattingKey, _leadingKey, _imageKey])
              tester.getRect(find.byKey(key)),
          ];
          expect(
            tools.map((tool) => tool.size),
            everyElement(const Size(44, 44)),
          );
          final leftGap = capsule.left - tools[1].right;
          final rightGap = tools[2].left - capsule.right;
          expect(leftGap, greaterThanOrEqualTo(6));
          expect(rightGap, greaterThanOrEqualTo(6));
          expect(rightGap, closeTo(leftGap, 0.01));
          final available = tools.last.left - tools[1].right;
          final expectedCapsuleWidth = (available - 2 * 12).clamp(97, 124);
          expect(capsule.width, closeTo(expectedCapsuleWidth, 0.01));
          expect(capsule.height, ComposerTokens.capsuleHeight);
          expect(
            tester
                .renderObject<RenderParagraph>(find.text('按住说话'))
                .didExceedMaxLines,
            isFalse,
          );
          final waveform = find.descendant(
            of: voice,
            matching: find.byType(FittedBox),
          );
          expect(tester.getSize(waveform), const Size(25, 17));
          final send = tester.getRect(find.byKey(_sendKey));
          final surface = tester.getRect(find.byKey(AppButton.surfaceKey));
          expect(
            send.right,
            tester.getRect(track).right - ComposerTokens.stripInset,
          );
          expect(send.left - tools.last.right, ComposerTokens.rightGap);
          expect(send.height, ComposerTokens.tool);
          expect(surface.height, ComposerTokens.sendHeight);
          expect(surface.center.dy, tools.last.center.dy);
          expect(find.text(label), findsOneWidget);
          expect(find.byIcon(AppIcons.send), findsNothing);
          expect(surface.width, lessThanOrEqualTo(preferredSendWidth));
          if (width == 411) expect(surface.width, preferredSendWidth);
          final textWidth = tester.getSize(find.text(label)).width;
          expect((surface.width - textWidth) / 2, greaterThanOrEqualTo(10));
          if (label == '重试发送') {
            await tester.tap(find.byKey(_sendKey));
            expect(sent, 1);
          }
        }
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }

  testWidgets('narrower strips give up gap width before the voice prompt', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        width: 305,
        voice: true,
        formatting: true,
        leading: true,
        image: true,
      ),
    );
    final capsule = tester.getRect(find.byType(VoiceCapsule));
    expect(capsule.width, 97);
    expect(
      capsule.left - tester.getRect(find.byKey(_leadingKey)).right,
      ComposerTokens.capsuleMinSideGap,
    );
    expect(
      tester.getRect(find.byKey(_imageKey)).left - capsule.right,
      ComposerTokens.capsuleMinSideGap,
    );
    expect(find.byIcon(AppIcons.send), findsOneWidget);
  });

  testWidgets('send label appears only when its minimum padding fits', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    for (final (maxWidth, surfaceWidth) in [(49.0, 44.0), (50.0, 50.0)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Center(
            child: SizedBox(
              width: maxWidth,
              child: AppButton(
                label: '发送',
                variant: AppButtonVariant.composerSend,
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      final surface = tester.getRect(find.byKey(AppButton.surfaceKey));
      expect(surface.width, surfaceWidth);
      if (surfaceWidth == ComposerTokens.tool) {
        expect(find.byIcon(AppIcons.send), findsOneWidget);
        expect(find.text('发送'), findsNothing);
        expect(find.bySemanticsLabel('发送'), findsOneWidget);
      } else {
        final label = tester.getRect(find.text('发送'));
        expect(label.left - surface.left, ComposerTokens.sendMinInset);
        expect(surface.right - label.right, ComposerTokens.sendMinInset);
      }
    }
    semantics.dispose();
  });

  testWidgets('active voice fills the strip and fades out its tools', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(width: 360, voice: true, image: true));
    expect(find.semantics.byLabel('添加图片'), findsOne);
    await tester.pumpWidget(
      _app(width: 360, voice: true, voiceActive: true, image: true),
    );
    await tester.pumpAndSettle();
    final voice = tester.getRect(find.bySemanticsLabel('语音输入'));
    final strip = tester.getRect(find.byType(ComposerToolStrip));
    expect(voice.width, strip.width - 2 * ComposerTokens.stripInset);
    expect(voice.center, strip.center);
    expect(find.semantics.byLabel('添加图片'), findsNothing);
    expect(find.byKey(_imageKey).hitTestable(), findsNothing);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.byKey(_imageKey),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      0,
    );
    semantics.dispose();
  });

  testWidgets('gallery glyph uses optical sizing within the same tool target', (
    tester,
  ) async {
    await tester.pumpWidget(_app(image: true));
    expect(find.byIcon(AppIcons.camera), findsNothing);
    expect(tester.widget<Icon>(find.byIcon(AppIcons.image)).size, 21);
    expect(tester.getSize(find.byKey(_imageKey)), const Size(44, 44));
  });

  for (final appearance in AppearanceStyle.values) {
    for (final brightness in Brightness.values) {
      testWidgets('send colors in ${appearance.name} ${brightness.name}', (
        tester,
      ) async {
        final tokens = tokensFor(brightness, appearance);
        BoxDecoration decoration() =>
            tester
                    .widget<DecoratedBox>(find.byKey(AppButton.surfaceKey))
                    .decoration
                as BoxDecoration;
        Color? foreground() =>
            tester.widget<Text>(find.text('发送')).style?.color;

        await tester.pumpWidget(
          _app(appearance: appearance, brightness: brightness),
        );
        expect(decoration().color, tokens.fill);
        expect(decoration().gradient, isNull);
        expect(foreground(), tokens.text3);

        await tester.pumpWidget(
          _app(appearance: appearance, brightness: brightness, send: () {}),
        );
        expect(
          decoration().gradient,
          appearance == AppearanceStyle.cinnabar ? tokens.btnGradient : null,
        );
        expect(
          decoration().color,
          appearance == AppearanceStyle.misty ? tokens.accent : null,
        );
        expect(foreground(), tokens.onAccent);
      });
    }
  }
}
