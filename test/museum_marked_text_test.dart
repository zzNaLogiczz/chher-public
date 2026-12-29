import 'package:chh_app/widgets/museum_marked_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('命中跨行时每行各画一段圆角底', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 100,
            child: MuseumMarkedText(
              TextSpan(
                style: TextStyle(fontSize: 20),
                children: [
                  TextSpan(text: '一二三'),
                  TextSpan(
                    text: '四五六七',
                    style: TextStyle(backgroundColor: Color(0x24ff0000)),
                  ),
                  TextSpan(text: '八'),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
    final box = tester.renderObject<RenderMuseumMarks>(
      find.byType(MuseumMarks),
    );
    final rects = box.rects();
    expect(rects, hasLength(2));
    expect((rects[0].left, rects[0].width, rects[0].top), (60, 40, 0));
    expect((rects[1].left, rects[1].width, rects[1].top), (0, 40, 20));
    expect(
      box,
      paints
        ..rrect()
        ..rrect(),
    );
  });
}
