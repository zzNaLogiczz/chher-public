import 'dart:io';

import 'package:chh_app/editor/formatting_tutorial.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('automatic swipe demo and learned gestures survive reopening', () async {
    final directory = await Directory.systemTemp.createTemp('editor-tutorial-');
    addTearDown(() => directory.delete(recursive: true));

    Future<FormattingTutorial> open() async {
      final preferences = FormattingTutorial(directory: () async => directory);
      addTearDown(preferences.dispose);
      await preferences.load();
      return preferences;
    }

    final first = await open();
    expect(first.claimAutomaticDemo(), isTrue);
    expect(first.claimAutomaticDemo(), isFalse);
    await first.flush();

    final second = await open();
    expect(second.claimAutomaticDemo(), isFalse);
    expect(second.selectionLearned, isFalse);
    expect(second.pressLearned, isFalse);
    expect(second.dragLearned, isFalse);
    second.markSelectionLearned();
    second.markPressLearned();
    second.markDragLearned();
    await second.flush();

    final reopened = await open();
    expect(reopened.claimAutomaticDemo(), isFalse);
    expect(reopened.selectionLearned, isTrue);
    expect(reopened.pressLearned, isTrue);
    expect(reopened.dragLearned, isTrue);
  });
}
