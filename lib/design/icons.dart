/// 图标:界面统一使用 Solar 线条体(Outline),底栏保留实心体(Bold)
///
/// 规格 §5.6:顶栏、列表、工具栏、状态页用线条;底栏外观不变。
library;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';

abstract final class AppIcons {
  static const sort = SolarIconsOutline.sortVertical;
  static const search = SolarIconsOutline.magnifier;
  static const comments = SolarIconsOutline.chatRoundDots;
  static const reply = SolarIconsOutline.chatSquareArrow;
  static const quoteReply = SolarIconsOutline.reply;
  static const send = SolarIconsOutline.plain2;
  static const close = SolarIconsOutline.closeCircle;
  static const back = SolarIconsOutline.altArrowLeft;
  static const notification = SolarIconsOutline.bell;
  static const home = SolarIconsOutline.home2;
  static const forums = SolarIconsOutline.widget_5;
  static const person = SolarIconsOutline.userRounded;
  static const userPlus = SolarIconsOutline.userPlusRounded;
  static const userCheck = SolarIconsOutline.userCheckRounded;
  static const success = SolarIconsOutline.checkCircle;
  static const forward = SolarIconsOutline.altArrowRight;
  static const undo = SolarIconsOutline.undoLeft;
  static const refresh = SolarIconsOutline.refresh;
  static const article = SolarIconsOutline.documentText;
  static const articleBold = SolarIconsBold.documentText;
  static const bookmark = SolarIconsOutline.bookmark;
  static const bookmarkFilled = SolarIconsBold.bookmark;
  static const historyBold = SolarIconsBold.history;
  static const settings = SolarIconsOutline.settings;
  static const settingsBold = SolarIconsBold.settings;
  static const supportBold = SolarIconsBold.handHeart;
  static const saveCodesBold = SolarIconsBold.galleryDownload;
  static const sun = SolarIconsOutline.sun;
  static const moon = SolarIconsOutline.moon;
  static const smartphone = SolarIconsOutline.smartphone;
  static const logout = SolarIconsOutline.logout;
  static const medal = SolarIconsOutline.medalStar;
  static const medalBold = SolarIconsBold.medalStar;
  static const credits = SolarIconsOutline.walletMoney;
  static const creditsBold = SolarIconsBold.walletMoney;
  static const crownStar = SolarIconsOutline.crownStar;
  static const log = SolarIconsOutline.document;
  static const logBold = SolarIconsBold.documentText;
  static const update = SolarIconsOutline.downloadMinimalistic;
  static const compose = SolarIconsOutline.penNewSquare;
  static const pen = SolarIconsOutline.pen;
  static const lock = SolarIconsOutline.lock;
  static const views = SolarIconsOutline.eye;
  static const filter = SolarIconsOutline.filter;
  static const copy = Icons.copy_outlined;

  // Solar's copy glyph fills the intersection of the two sheets.
  static Widget line(
    IconData icon, {
    required double size,
    required Color color,
  }) => icon == copy
      ? CustomPaint(size: Size.square(size), painter: _CopyIcon(color))
      : Icon(icon, size: size, color: color);
  static const tag = SolarIconsOutline.hashtag;
  static const image = SolarIconsOutline.gallery;
  static const camera = SolarIconsOutline.cameraMinimalistic;
  static const smile = SolarIconsOutline.smileCircle;
  static const backspace = SolarIconsOutline.backspace;
  static const imageBold = SolarIconsBold.gallery;
  static const info = SolarIconsOutline.infoCircle;
  static const infoBold = SolarIconsBold.infoCircle;

  /// 论坛停机维护
  static const maintenance = SolarIconsOutline.serverSquareUpdate;
  static const warning = SolarIconsOutline.dangerTriangle;
  static const more = SolarIconsOutline.menuDots;
  static const forbidden = SolarIconsOutline.forbidden;
  static const forbiddenBold = SolarIconsBold.forbiddenCircle;
  static const verified = SolarIconsOutline.shieldCheck;
  static const up = SolarIconsOutline.doubleAltArrowUp;
  static const voicePull = SolarIconsOutline.altArrowUp;
  static const down = SolarIconsOutline.altArrowDown;
  static const inbox = SolarIconsOutline.inbox;
  static const export = SolarIconsOutline.export;
  static const trash = SolarIconsOutline.trashBinMinimalistic;

  // 正文链接:离开 App 的链接、站内帖子卡片、视频播放
  static const externalLink = SolarIconsOutline.arrowRightUp;

  /// 原页面。Solar 字体里的地球类图标是坏字形(填成实心),用浏览器窗口表示网页
  static const webPage = SolarIconsOutline.windowFrame;
  static const thread = SolarIconsOutline.chatSquare;
  static const play = SolarIconsBold.play;

  /// 弹层右上角圆钮里的细叉(Solar 没有不带外框的叉)
  static const dismiss = Icons.close_rounded;

  // 底栏:外观不改,继续用实心体
  static const tabHome = SolarIconsBold.home2;
  static const tabForums = SolarIconsBold.widget_5;
  static const tabMessages = SolarIconsBold.chatRoundDots;
  static const tabMe = SolarIconsBold.userRounded;
}

class _CopyIcon extends CustomPainter {
  final Color color;
  const _CopyIcon(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final ink = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    const radius = Radius.circular(3);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(8.75, 8.75, 11.5, 11.5),
        radius,
      ),
      ink,
    );
    canvas.drawPath(
      Path()
        ..moveTo(15.25, 8.75)
        ..lineTo(15.25, 6.75)
        ..arcToPoint(
          const Offset(12.25, 3.75),
          radius: radius,
          clockwise: false,
        )
        ..lineTo(6.75, 3.75)
        ..arcToPoint(const Offset(3.75, 6.75), radius: radius, clockwise: false)
        ..lineTo(3.75, 12.25)
        ..arcToPoint(
          const Offset(6.75, 15.25),
          radius: radius,
          clockwise: false,
        )
        ..lineTo(8.75, 15.25),
      ink,
    );
  }

  @override
  bool shouldRepaint(_CopyIcon old) => old.color != color;
}
