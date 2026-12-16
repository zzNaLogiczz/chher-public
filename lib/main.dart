import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'network/trusted_roots.dart';
import 'pages/interaction_review_page.dart';
import 'pages/thread_review_page.dart';
import 'di.dart';
import 'core/frame_metrics.dart';
import 'core/app_log.dart';
import 'core/process_text_warmup.dart';
import 'core/startup_idle.dart';
import 'core/touch_sampling.dart';
import 'data/editorial_cover_cache.dart';
import 'parser/parser_worker.dart';
import 'widgets/pixel_budget_image.dart';

class _AppBinding extends WidgetsFlutterBinding with ImmediateTapBinding {}

Future<void> main() async {
  HttpOverrides.global = ChhHttpOverrides();
  _AppBinding();
  configureDecodedImageCache(PaintingBinding.instance.imageCache);
  LicenseRegistry.addLicense(() async* {
    for (final (name, path) in const [
      ('Chhers Kai', 'ChhersKai-OFL.txt'),
      ('Chhers Serif', 'ChhersSerif-OFL.txt'),
      ('Chhers Fangsong', 'ChhersFangsong-OFL.txt'),
      ('Chhers Xiaolai', 'ChhersXiaolai-OFL.txt'),
      ('Chhers Youzai', 'ChhersYouzai-OFL.txt'),
      ('Chhers Marker', 'ChhersMarker-OFL.txt'),
      ('Smiley Sans', 'SmileySans-OFL.txt'),
      ('LXGW Neo XiHei', 'LXGWNeoXiHei-IPA.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString('assets/fonts/$path'));
    }
  });
  if (Platform.isAndroid || Platform.isIOS) {
    LicenseRegistry.addLicense(() async* {
      final license = await rootBundle.loadString('third_party/giflib/LICENSE');
      yield LicenseEntryWithLineBreaks(
        ['giflib'],
        'Copyright (C) 1989 Gershon Elber\n'
        'Copyright (C) Eric S. Raymond\n'
        'Copyright (C) 2008 Otto Moerbeek\n\n$license',
      );
    });
  }
  if (Platform.isAndroid) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([
        'AndroidX CameraX',
        'AndroidX Concurrent Futures Kotlin',
        'AndroidX Tracing Kotlin',
        'Guava',
        'Guava FailureAccess',
        'Guava ListenableFuture',
        'AutoValue Annotations',
        'JSR 305',
        'Error Prone Annotations',
        'J2ObjC Annotations',
      ], await rootBundle.loadString('third_party/camera-android/LICENSE'));
      yield LicenseEntryWithLineBreaks(
        ['Checker Framework Qualifiers'],
        await rootBundle.loadString(
          'third_party/camera-android/checker-qual-LICENSE.txt',
        ),
      );
      for (final (name, file) in const [
        ('jpegli', 'jpegli/LICENSE'),
        ('Highway', 'highway/LICENSE'),
        ('libjpeg-turbo', 'libjpeg-turbo/LICENSE.md'),
        ('libjpeg-turbo', 'libjpeg-turbo/README.ijg'),
      ]) {
        yield LicenseEntryWithLineBreaks([
          name,
        ], await rootBundle.loadString('third_party/$file'));
      }
    });
  }
  if (Platform.isIOS) {
    // OrderedSet.framework 是 flutter_inappwebview_ios 带进 IPA 的 CocoaPods 组件
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([
        'OrderedSet',
      ], await rootBundle.loadString('third_party/orderedset/LICENSE'));
    });
  }
  TouchSampling(frames: 2);
  FrameMetrics.install();
  await editorialCoverCache.load();
  await setupDependencies();
  // 先恢复外观避免首帧闪色;超时不阻塞启动,读完仍会通知主题更新。
  await appearance.load().timeout(
    const Duration(milliseconds: 300),
    onTimeout: () {},
  );
  await readingPrefs.load().timeout(
    const Duration(milliseconds: 300),
    onTimeout: () {},
  );
  const review = bool.fromEnvironment('interaction_review');
  const threadReview = bool.fromEnvironment('thread_review');
  runApp(
    threadReview
        ? const ThreadReviewApp()
        : review
        ? const InteractionReviewApp()
        : const ChhApp(),
  );
  if (!review && !threadReview) {
    unawaited(warmPlatformTextActions());
    unawaited(_warmParser());
  }
}

Future<void> _warmParser() async {
  await waitForStartupIdle();
  try {
    await prewarmParserWorker();
  } catch (error) {
    AppLog.w('BOOT', '解析预热失败 ${error.runtimeType}');
  }
}
