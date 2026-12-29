/// 帖子页顶栏的入藏按钮:图标三态和进度环、点下去的流程。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/tokens.dart';
import '../di.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../ui/feedback.dart';
import 'museum_sheets.dart';

/// 0..1:读到的页数,按已发现图片下完的比例打折。
double museumProgress(MuseumEntry entry) {
  final job = museumStore.jobInMemory(entry.tid);
  if (job == null || job.totalPages <= 0) return 0;
  // 停下的任务只看页:已存页数 ÷ 总页数。
  if (entry.job == MuseumJobState.failed) {
    return (job.savedPages / job.totalPages).clamp(0.0, 1.0);
  }
  var done = 0.0;
  if (job.contentImages == 0) {
    done = 1;
  } else {
    done = (job.contentDone + job.contentFailed) / job.contentImages;
  }
  return (job.savedPages / job.totalPages * done).clamp(0.0, 1.0);
}

class MuseumArchiveIcon extends StatelessWidget {
  const MuseumArchiveIcon({super.key, required this.tid});

  final int tid;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([museumStore, museumDownloader]),
    builder: (context, _) {
      final t = AppTokens.of(context);
      final entry = museumStore[tid];
      if (entry?.job == MuseumJobState.done) {
        return Icon(
          SolarIconsBold.archiveCheck,
          key: const ValueKey('museum-done'),
          size: 20,
          color: t.accent,
        );
      }
      if (entry?.active == true || museumDownloader.isPlanning(tid)) {
        return CustomPaint(
          key: const ValueKey('museum-running'),
          size: const Size.square(28),
          painter: _Ring(
            progress: entry == null ? 0 : museumProgress(entry),
            track: t.fill,
            color: t.accent,
          ),
          child: SizedBox.square(
            dimension: 28,
            child: Icon(
              SolarIconsOutline.archiveDown,
              size: 17,
              color: t.accent,
            ),
          ),
        );
      }
      return Icon(
        SolarIconsOutline.archiveDown,
        key: const ValueKey('museum-none'),
        size: 20,
        color: t.text,
      );
    },
  );
}

class _Ring extends CustomPainter {
  const _Ring({
    required this.progress,
    required this.track,
    required this.color,
  });

  final double progress;
  final Color track, color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint);
    if (progress > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_Ring old) =>
      old.progress != progress || old.track != track || old.color != color;
}

/// 没入藏就直接开始(大帖先确认);其余打开对应的弹层。
Future<void> onMuseumButton(BuildContext context, int tid) async {
  if (museumStore[tid] != null) {
    await showMuseumSheet(context, tid);
    return;
  }
  if (museumDownloader.isPlanning(tid)) return;
  try {
    final plan = await museumDownloader.plan(tid);
    if (plan == null) return;
    var scope = MuseumScope.all;
    if (plan.estimate.isLarge) {
      if (!context.mounted) return;
      final choice = await showMuseumLargeSheet(context, plan);
      if (choice == null) return;
      scope = choice;
    }
    final started = museumDownloader.start(plan, scope: scope);
    if (context.mounted) AppToast.show(context, '开始入藏，可以接着读');
    await started;
  } catch (_) {
    if (context.mounted) AppToast.show(context, '没读到这一帖，稍后再试');
  }
}

/// 「9 楼 · 12 张图 · 18 MB」
String museumScale(MuseumEntry entry) =>
    '${entry.floors} 楼 · ${entry.images} 张图 · ${museumBytes(entry.bytes)}';
