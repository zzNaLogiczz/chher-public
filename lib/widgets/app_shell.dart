/// 底栏:四个一级目的地的常驻导航(选中态用实心图标)
library;

import 'package:motor/motor.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../ui/press.dart';
import '../design/typography.dart';
import 'package:flutter/material.dart';

import '../design/tokens.dart';
import '../design/surfaces.dart';
import '../ui/chrome_button.dart';
import 'expressive_controls.dart';

/// Primary destinations, presented by the bottom navigation.
enum AppDestination {
  feed('精选', AppIcons.tabHome),
  forums('版块', AppIcons.tabForums),
  messages('消息', AppIcons.tabMessages),
  me('我的', AppIcons.tabMe);

  const AppDestination(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Primary destinations stay one tap away.
class AppBottomNavigation extends StatelessWidget {
  final AppDestination current;
  final ValueChanged<AppDestination> onNavigate;
  final VoidCallback? onMeLongPress;

  /// "消息"图标上的未读数,0 时不显示
  final int messagesBadge;
  final bool messagesDot;
  final int? messagesDotEpoch;

  /// "我的"图标上的提示红点(有新版本)
  final bool meDot;
  const AppBottomNavigation({
    super.key,
    required this.current,
    required this.onNavigate,
    this.onMeLongPress,
    this.messagesBadge = 0,
    this.messagesDot = false,
    this.messagesDotEpoch,
    this.meDot = false,
  });
  static const destinations = [
    AppDestination.feed,
    AppDestination.forums,
    AppDestination.messages,
    AppDestination.me,
  ];

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final selected = destinations.indexOf(current);
    final index = selected < 0 ? 3 : selected;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final scale =
        MediaQuery.textScalerOf(context).scale(AppType.sizeFootnote) /
        AppType.sizeFootnote;
    final height = 58.0 + (scale - 1).clamp(0.0, 1.5) * 20;
    return DecoratedBox(
      decoration: AppFaces.bottom(t),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                for (var i = 0; i < destinations.length; i++)
                  Expanded(
                    child: Semantics(
                      selected: i == index,
                      hint:
                          destinations[i] == AppDestination.messages &&
                              messagesBadge <= 0 &&
                              messagesDot
                          ? '关注的人有新帖'
                          : null,
                      child: PressScale(
                        onTap: () => onNavigate(destinations[i]),
                        onLongPress: destinations[i] == AppDestination.me
                            ? onMeLongPress
                            : null,
                        longPressDuration: destinations[i] == AppDestination.me
                            ? AppMotion.longPress
                            : null,
                        semanticLabel:
                            destinations[i] == AppDestination.messages &&
                                messagesBadge > 0
                            ? '消息，$messagesBadge 条未读'
                            : destinations[i].label,
                        scale: AppPressScale.control,
                        child: SizedBox(
                          height: height,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                height: 24,
                                child: Center(
                                  child: SingleMotionBuilder(
                                    value: i == index ? 1.0 : 0.0,
                                    active: !reduced,
                                    motion: AppMotion.select,
                                    builder: (_, emphasis, _) => Transform.scale(
                                      scale: 1 + .08 * emphasis,
                                      child: Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Icon(
                                            i == index
                                                ? destinations[i].icon
                                                : const [
                                                    AppIcons.home,
                                                    AppIcons.forums,
                                                    AppIcons.comments,
                                                    AppIcons.person,
                                                  ][i],
                                            size: 24,
                                            color: Color.lerp(
                                              t.text2,
                                              t.accent,
                                              emphasis,
                                            ),
                                          ),
                                          if (destinations[i] ==
                                                  AppDestination.messages &&
                                              messagesBadge <= 0)
                                            Positioned(
                                              top: -1,
                                              right: -3,
                                              child: AnimatedSwitcher(
                                                key: ValueKey(messagesDotEpoch),
                                                duration: reduced
                                                    ? AppMotion.reducedFade
                                                    : AppMotion.fade,
                                                child: messagesDot
                                                    ? DotBadge(
                                                        visible: true,
                                                        color: t.accent,
                                                      )
                                                    : const SizedBox.shrink(),
                                              ),
                                            ),
                                          if (destinations[i] ==
                                              AppDestination.me)
                                            Positioned(
                                              top: -1,
                                              right: -3,
                                              child: DotBadge(visible: meDot),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              DefaultTextStyle.merge(
                                style: TextStyle(
                                  fontSize: AppType.sizeCaption,
                                  height: 1,
                                  fontWeight: FontWeight.w400,
                                  color: i == index ? t.accent : t.text2,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(destinations[i].label),
                                      if (destinations[i] ==
                                              AppDestination.messages &&
                                          messagesBadge > 0) ...[
                                        const SizedBox(width: 4),
                                        Text('$messagesBadge'),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
