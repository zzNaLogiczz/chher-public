import 'package:chh_app/widgets/image_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('带底栏文字按钮时图片区仍占满屏幕，底栏贴在底部', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openImageViewer(
                context,
                urls: const [
                  'https://static.chiphell.com/a.jpg',
                  'https://static.chiphell.com/b.jpg',
                ],
                actionLabel: '回到这一楼',
                onAction: (_) {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final screen = tester.getSize(find.byType(MaterialApp));
    final pages = tester.getRect(find.byType(PageView));
    expect(pages.height, greaterThan(screen.height / 2));
    final label = tester.getRect(find.text('回到这一楼'));
    expect(label.top, greaterThan(screen.height * 0.8));

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });
}
