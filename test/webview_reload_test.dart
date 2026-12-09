import 'package:chh_app/network/webview_reload.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeController implements InAppWebViewController {
  _FakeController(this.current);

  final WebUri? current;
  final calls = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #getUrl) {
      return Future<WebUri?>.value(current);
    }
    if (invocation.memberName == #reload) {
      calls.add('reload');
      return Future<void>.value();
    }
    if (invocation.memberName == #loadUrl) {
      final request = invocation.namedArguments[#urlRequest] as URLRequest;
      calls.add('load ${request.url}');
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  final start = WebUri(
    'https://www.chiphell.com/member.php?mod=logging&action=login&mobile=2',
  );

  test('第一次加载就失败、没有当前页时重新打开起始地址', () async {
    for (final current in [null, WebUri('about:blank')]) {
      final controller = _FakeController(current);
      await reloadOrReopen(controller, start);
      expect(controller.calls, ['load $start']);
    }
  });

  test('已经打开过页面时照常重新加载当前页', () async {
    final controller = _FakeController(
      WebUri('https://www.chiphell.com/forum.php'),
    );
    await reloadOrReopen(controller, start);
    expect(controller.calls, ['reload']);
  });
}
