/// 长图排版用:折起来的都展开,不放能点的按钮。
library;

import 'package:flutter/widgets.dart';

class PrintScope extends InheritedWidget {
  const PrintScope({super.key, required super.child, this.sizes});

  /// 只量高度时给:正文图按这些尺寸占位,不解码。
  final Map<String, Size>? sizes;

  static Map<String, Size>? sizesOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PrintScope>()?.sizes;

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PrintScope>() != null;

  @override
  bool updateShouldNotify(PrintScope old) => false;
}
