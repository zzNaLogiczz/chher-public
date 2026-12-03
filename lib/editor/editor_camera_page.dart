import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../attachments/camera_gif_encoder.dart';
import '../design/camera_tokens.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/system_ui.dart';
import '../design/typography.dart';
import '../ui/press.dart';
import '../widgets/expressive_controls.dart' show ActionFocusRing;
import 'editor_camera_files.dart';
import 'editor_camera_source.dart';

typedef EditorGifEncoder =
    Future<CameraGif> Function(
      List<GifFrame> frames, {
      required int? targetBytes,
      required int rotationQuarterTurns,
      bool mirror,
    });

Future<List<String>?> showEditorCamera(
  BuildContext context, {
  required EditorCameraSource source,
  required EditorGifEncoder encodeGif,
  required int limit,
  required int? targetBytes,
  required bool allowsGif,
}) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final duration = reduced ? Duration.zero : AppMotion.revealDuration;
  return Navigator.of(context).push(
    PageRouteBuilder<List<String>>(
      fullscreenDialog: true,
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (_, _, _) => EditorCameraPage(
        source: source,
        encodeGif: encodeGif,
        limit: limit,
        targetBytes: targetBytes,
        allowsGif: allowsGif,
      ),
      transitionsBuilder: (_, animation, _, child) {
        if (reduced) return child;
        return SlideTransition(
          position: animation.drive(
            Tween(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).chain(CurveTween(curve: AppMotion.revealCurve)),
          ),
          child: child,
        );
      },
    ),
  );
}

class EditorCameraPage extends StatefulWidget {
  const EditorCameraPage({
    super.key,
    required this.source,
    required this.encodeGif,
    required this.limit,
    required this.targetBytes,
    this.allowsGif = true,
  });

  final EditorCameraSource source;
  final EditorGifEncoder encodeGif;
  final int limit;
  final int? targetBytes;
  final bool allowsGif;

  @override
  State<EditorCameraPage> createState() => _EditorCameraPageState();
}

enum _CameraState { opening, ready, denied, restricted, unavailable }

class _Recording {
  final frames = <GifFrame>[];
  late final Future<void> started;
  int rotationQuarterTurns = 0;
  bool mirror = false;
}

class _Shot {
  const _Shot(this.file, {this.isGif = false, this.retentionLabel});

  final File file;
  final bool isGif;
  final String? retentionLabel;
}

class _EditorCameraPageState extends State<EditorCameraPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _shots = <_Shot>[];
  final _elapsedTenths = ValueNotifier<int>(0);
  late final AnimationController _progress;
  final _trayScroll = ScrollController();

  _CameraState _state = _CameraState.opening;
  _Recording? _recording;
  Timer? _hold;
  Timer? _recordLimit;
  int? _pointer;
  Offset? _downAt;
  bool _held = false;
  bool _foreground = true;
  bool _returningFromSettings = false;
  bool _busy = false;
  bool _leaving = false;
  int _session = 0;
  String? _message;

  EditorCameraSource get _source => widget.source;
  bool get _ready => _foreground && _state == _CameraState.ready;
  bool get _canCapture =>
      _ready &&
      !_leaving &&
      !_busy &&
      _recording == null &&
      _shots.length < widget.limit;

  @override
  void initState() {
    super.initState();
    _progress = AnimationController(
      vsync: this,
      duration: CameraGifEncoder.captureDuration,
      animationBehavior: AnimationBehavior.preserve,
    )..addListener(_updateElapsed);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  Future<void> _open() async {
    final session = ++_session;
    setState(() {
      _state = _CameraState.opening;
      _message = null;
    });
    var state = _CameraState.ready;
    try {
      await _source.open();
    } on EditorCameraPermissionDenied catch (error) {
      state = error.restricted ? _CameraState.restricted : _CameraState.denied;
    } catch (_) {
      state = _CameraState.unavailable;
    }
    if (mounted && !_leaving && session == _session) {
      setState(() => _state = state);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_leaving) return;
    switch (state) {
      case AppLifecycleState.resumed:
        final reopen = !_foreground || _returningFromSettings;
        _foreground = true;
        _returningFromSettings = false;
        if (reopen) unawaited(_open());
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        if (!_foreground) return;
        _foreground = false;
        _session++;
        _clearPointer();
        unawaited(_finishRecording(discard: true));
        _source.close().ignore();
        setState(() => _state = _CameraState.opening);
      case AppLifecycleState.inactive:
        // The OS permission dialog can make an opening camera inactive.
        break;
    }
  }

  void _updateElapsed() {
    _elapsedTenths.value =
        (_progress.value *
        CameraGifEncoder.captureDuration.inMilliseconds ~/
        100);
  }

  Future<void> _settings() async {
    if (_returningFromSettings) return;
    _returningFromSettings = true;
    try {
      await _source.openSettings();
    } catch (_) {
      _returningFromSettings = false;
      _showMessage('请在系统设置中开启相机权限');
    }
  }

  Future<void> _flip() async {
    if (!_ready || _busy || _recording != null || _leaving) return;
    final session = _session;
    setState(() => _busy = true);
    try {
      await _source.flip();
    } catch (_) {
      if (session == _session && mounted && !_leaving) {
        setState(() => _state = _CameraState.unavailable);
      }
    } finally {
      _endWork();
    }
  }

  void _onDown(PointerDownEvent event) {
    if (!_canCapture || _pointer != null || event.buttons != kPrimaryButton) {
      return;
    }
    _pointer = event.pointer;
    _downAt = event.position;
    setState(() {});
    _hold = Timer(CameraTokens.hold, () {
      _held = true;
      if (widget.allowsGif) {
        _startRecording();
      } else {
        _showMessage('当前版块不支持动图');
      }
    });
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || _held) return;
    if ((event.position - _downAt!).distance > kTouchSlop) _clearPointer();
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    final held = _held;
    _clearPointer();
    if (event is PointerCancelEvent) {
      unawaited(_finishRecording(discard: true));
    } else if (held) {
      unawaited(_finishRecording());
    } else {
      unawaited(_takePhoto());
    }
  }

  void _clearPointer() {
    _hold?.cancel();
    _hold = null;
    _held = false;
    if (_pointer == null) return;
    _pointer = null;
    if (mounted && !_leaving) setState(() {});
  }

  Future<void> _takePhoto() async {
    if (!_canCapture) return;
    final session = _session;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final file = File(await _source.takePhoto());
      if (!mounted || _leaving || session != _session) {
        file.delete().ignore();
        return;
      }
      _addShot(_Shot(file));
    } catch (_) {
      if (session == _session) _showMessage('拍照失败，请重试');
    } finally {
      _endWork();
    }
  }

  void _startRecording() {
    if (!_canCapture) return;
    final recording = _Recording();
    setState(() {
      _recording = recording;
      _message = null;
    });
    _progress.forward(from: 0);
    _recordLimit = Timer(
      CameraGifEncoder.captureDuration,
      () => unawaited(_finishRecording()),
    );
    recording.started = _source.startFrames((frame) {
      if (_recording != recording ||
          recording.frames.length >= CameraGifEncoder.maxFrames) {
        return;
      }
      if (recording.frames.isEmpty) {
        recording.rotationQuarterTurns = _source.rotationQuarterTurns;
        recording.mirror = _source.mirror;
      }
      recording.frames.add(frame);
    });
    unawaited(
      recording.started.then<void>(
        (_) {},
        onError: (Object _) {
          if (_recording == recording) unawaited(_finishRecording());
        },
      ),
    );
  }

  Future<void> _finishRecording({bool discard = false}) async {
    final recording = _recording;
    if (recording == null) return;
    _recordLimit?.cancel();
    _progress.stop();
    setState(() {
      _recording = null;
      _busy = true;
      _message = discard ? null : '正在生成动图';
    });
    try {
      await Future.wait([recording.started, _source.stopFrames()]);
      if (discard || !mounted || _leaving) return;
      if (recording.frames.length < 2) {
        _showMessage('按住久一点再松手');
        return;
      }
      final gif = await widget.encodeGif(
        recording.frames,
        targetBytes: widget.targetBytes,
        rotationQuarterTurns: recording.rotationQuarterTurns,
        mirror: recording.mirror,
      );
      if (!mounted || _leaving) return;
      final file = await stageEditorCameraGif(gif.bytes);
      if (!mounted || _leaving) {
        file.delete().ignore();
        return;
      }
      final seconds = (gif.duration.inMilliseconds / 1000).toStringAsFixed(1);
      _addShot(
        _Shot(
          file,
          isGif: true,
          retentionLabel: gif.truncated ? '已保留前 $seconds 秒' : null,
        ),
      );
    } catch (_) {
      if (!discard) _showMessage('动图生成失败，请重拍');
    } finally {
      CameraGifEncoder.releasePreparedFrames(recording.frames);
      _endWork();
    }
  }

  void _endWork() {
    if (mounted && !_leaving) setState(() => _busy = false);
  }

  void _showMessage(String message) {
    if (mounted && !_leaving) setState(() => _message = message);
  }

  void _addShot(_Shot shot) {
    setState(() {
      _shots.add(shot);
      _message = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_trayScroll.hasClients) return;
      // The new capture stays visible at the end of the tray.
      unawaited(
        AppMotion.scrollTo(
          _trayScroll.position,
          _trayScroll.position.maxScrollExtent,
          reduced: MediaQuery.disableAnimationsOf(context),
        ),
      );
    });
  }

  void _remove(_Shot shot) {
    setState(() => _shots.remove(shot));
    shot.file.delete().ignore();
  }

  void _insert() {
    if (_shots.isEmpty || _busy || _recording != null) return;
    final uris = [for (final shot in _shots) shot.file.uri.toString()];
    _shots.clear(); // Transfer file ownership to the attachment controller.
    _exit(uris);
  }

  void _exit([List<String>? uris]) {
    if (_leaving) return;
    // Stop accepting input while the route animates out.
    _leaving = true;
    _clearPointer();
    _recordLimit?.cancel();
    _progress.stop();
    _closeCamera().ignore();
    Navigator.of(context).pop(uris);
  }

  Future<void> _closeCamera() async {
    final recording = _recording;
    _recording = null;
    try {
      await _source.close();
    } finally {
      if (recording != null) {
        CameraGifEncoder.releasePreparedFrames(recording.frames);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hold?.cancel();
    _recordLimit?.cancel();
    if (!_leaving) _closeCamera().ignore();
    for (final shot in _shots) {
      shot.file.delete().ignore();
    }
    _progress.dispose();
    _elapsedTenths.dispose();
    _trayScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recording = _recording != null;
    final canInsert = _shots.isNotEmpty && !recording && !_busy;
    return PopScope<List<String>>(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop || _leaving) return;
        _leaving = true;
        _hold?.cancel();
        _recordLimit?.cancel();
        _progress.stop();
        _closeCamera().ignore();
      },
      child: AnnotatedRegion(
        value: AppSystemUi.lightIcons,
        child: Material(
          color: CameraTokens.background,
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox(
                    height: 52,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _CameraIcon(
                          icon: AppIcons.dismiss,
                          label: '关闭相机',
                          onTap: _exit,
                        ),
                        if (_ready && _source.canFlip)
                          _CameraIcon(
                            icon: Icons.cameraswitch_outlined,
                            label: '切换镜头',
                            onTap: !_busy && !recording && !_leaving
                                ? _flip
                                : null,
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _ready
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            _source.preview(),
                            if (recording)
                              Align(
                                alignment: Alignment.bottomCenter,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: _RecordingTime(
                                    elapsedTenths: _elapsedTenths,
                                  ),
                                ),
                              ),
                          ],
                        )
                      : _buildCameraState(),
                ),
                if (_ready) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: Text(
                      _message ??
                          (recording
                              ? '松手结束'
                              : _shots.length >= widget.limit
                              ? '已达图片上限'
                              : !widget.allowsGif
                              ? '轻触拍照'
                              : '轻触拍照，按住拍动图'),
                      style: AppType.footnote.copyWith(
                        color: CameraTokens.muted,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  _Shutter(
                    progress: _progress,
                    recording: recording,
                    pressed: _pointer != null,
                    canCapture: _canCapture,
                    allowsGif: widget.allowsGif,
                    onDown: _onDown,
                    onMove: _onMove,
                    onRelease: _release,
                    takePhoto: () => unawaited(_takePhoto()),
                    toggleRecording: () {
                      if (recording) {
                        unawaited(_finishRecording());
                      } else {
                        _startRecording();
                      }
                    },
                  ),
                ],
                if (_ready || _shots.isNotEmpty)
                  SizedBox(
                    height: 92,
                    child: _shots.isEmpty
                        ? null
                        : Row(
                            children: [
                              Expanded(
                                child: ListView.separated(
                                  controller: _trayScroll,
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    6,
                                    8,
                                  ),
                                  scrollDirection: Axis.horizontal,
                                  itemCount: _shots.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (_, index) {
                                    final shot = _shots[index];
                                    return _TrayShot(
                                      key: ValueKey(shot.file.path),
                                      shot: shot,
                                      index: index,
                                      onRemove: () => _remove(shot),
                                    );
                                  },
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: _CameraButton(
                                  label: '插入',
                                  onPressed: canInsert ? _insert : null,
                                ),
                              ),
                            ],
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCameraState() {
    if (_state == _CameraState.opening) {
      return const Center(
        child: CircularProgressIndicator(
          color: CameraTokens.foreground,
          semanticsLabel: '正在打开相机',
        ),
      );
    }
    final restricted = _state == _CameraState.restricted;
    final denied = restricted || _state == _CameraState.denied;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _message ??
                  (restricted
                      ? '相机访问受限'
                      : denied
                      ? '相机权限未开启'
                      : '相机暂不可用'),
              textAlign: TextAlign.center,
              style: AppType.headline.copyWith(color: CameraTokens.foreground),
            ),
            const SizedBox(height: 12),
            _CameraButton(
              label: denied ? '去设置' : '重试',
              onPressed: denied ? _settings : _open,
            ),
          ],
        ),
      ),
    );
  }
}

class _RecordingTime extends StatelessWidget {
  const _RecordingTime({required this.elapsedTenths});

  final ValueListenable<int> elapsedTenths;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: CameraTokens.background.withValues(alpha: .8),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                color: CameraTokens.record,
                shape: BoxShape.circle,
              ),
              child: SizedBox.square(dimension: 8),
            ),
            const SizedBox(width: 7),
            ValueListenableBuilder(
              valueListenable: elapsedTenths,
              builder: (_, tenths, _) => Text(
                '${(tenths / 10).toStringAsFixed(1)} 秒',
                style: AppType.filter.copyWith(
                  color: CameraTokens.foreground,
                  fontFeatures: [const FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CameraIcon extends StatelessWidget {
  const _CameraIcon({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onPhoto = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool onPhoto;

  @override
  Widget build(BuildContext context) => Material(
    shape: const CircleBorder(),
    color: onPhoto ? Colors.transparent : CameraTokens.control,
    child: PressHighlight(
      semanticLabel: label,
      borderRadius: BorderRadius.circular(24),
      color: CameraTokens.pressed,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: onPhoto
                  ? CameraTokens.background.withValues(alpha: .83)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(
              dimension: onPhoto ? 26 : 44,
              child: Icon(
                icon,
                size: onPhoto ? 16 : 22,
                color: onTap == null
                    ? CameraTokens.muted.withValues(alpha: .5)
                    : CameraTokens.foreground,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _CameraButton extends StatelessWidget {
  const _CameraButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: CameraTokens.foreground,
      foregroundColor: CameraTokens.background,
      disabledBackgroundColor: CameraTokens.control,
      disabledForegroundColor: CameraTokens.muted,
      overlayColor: CameraTokens.background,
      minimumSize: const Size(72, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      textStyle: Theme.of(context).textTheme.labelLarge?.merge(AppType.filter),
      animationDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.tapDuration,
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}

class _TrayShot extends StatelessWidget {
  const _TrayShot({
    super.key,
    required this.shot,
    required this.index,
    required this.onRemove,
  });

  final _Shot shot;
  final int index;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final note = shot.retentionLabel;
    final type = shot.isGif ? '动图' : '照片';
    return SizedBox(
      width: note == null ? 68 : 112,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            container: true,
            image: true,
            label: '第 ${index + 1} 张$type',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: CameraTokens.control,
                child: Image.file(
                  shot.file,
                  cacheWidth: 256,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox(),
                ),
              ),
            ),
          ),
          if (shot.isGif)
            Positioned(
              left: 4,
              bottom: 4,
              right: note != null ? 4 : null,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: CameraTokens.background.withValues(alpha: .83),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  child: Text(
                    note ?? 'GIF',
                    style: AppType.caption.copyWith(
                      color: CameraTokens.foreground,
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            top: 0,
            right: 0,
            child: _CameraIcon(
              key: ValueKey('editor-camera-remove-$index'),
              icon: AppIcons.dismiss,
              label: '删除第 ${index + 1} 张$type',
              onTap: onRemove,
              onPhoto: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _Shutter extends StatefulWidget {
  const _Shutter({
    required this.progress,
    required this.recording,
    required this.pressed,
    required this.canCapture,
    required this.allowsGif,
    required this.onDown,
    required this.onMove,
    required this.onRelease,
    required this.takePhoto,
    required this.toggleRecording,
  });

  final Animation<double> progress;
  final bool recording;
  final bool pressed;
  final bool canCapture;
  final bool allowsGif;
  final PointerDownEventListener onDown;
  final PointerMoveEventListener onMove;
  final ValueChanged<PointerEvent> onRelease;
  final VoidCallback takePhoto;
  final VoidCallback toggleRecording;

  @override
  State<_Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<_Shutter> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.canCapture || widget.recording;
    final activate = widget.recording
        ? widget.toggleRecording
        : widget.takePhoto;
    return Semantics(
      key: const ValueKey('editor-camera-shutter'),
      label: widget.recording ? '结束录制' : '拍照',
      hint: widget.canCapture && widget.allowsGif ? '按住拍动图' : null,
      button: true,
      enabled: enabled,
      onTap: enabled ? activate : null,
      onLongPress: widget.canCapture && widget.allowsGif
          ? widget.toggleRecording
          : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowFocusHighlight: (focused) => setState(() => _focused = focused),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => activate(),
          ),
        },
        child: ActionFocusRing(
          visible: enabled && _focused,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: widget.onDown,
            onPointerMove: widget.onMove,
            onPointerUp: widget.onRelease,
            onPointerCancel: widget.onRelease,
            child: SizedBox.square(
              dimension: 102,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedScale(
                    key: const ValueKey('editor-camera-ring-scale'),
                    scale: widget.recording && !reduced ? 1.18 : 1,
                    duration: reduced ? Duration.zero : AppMotion.tapDuration,
                    curve: AppMotion.tapCurve,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _ShutterRing(
                          widget.progress,
                          recording: widget.recording,
                          enabled: enabled,
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: AnimatedScale(
                      key: const ValueKey('editor-camera-button-scale'),
                      scale: widget.pressed && !widget.recording && !reduced
                          ? .9
                          : 1,
                      duration: reduced ? Duration.zero : AppMotion.tapDuration,
                      curve: AppMotion.tapCurve,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.recording
                              ? CameraTokens.record
                              : enabled
                              ? CameraTokens.foreground
                              : CameraTokens.pressed,
                          borderRadius: BorderRadius.circular(
                            widget.recording ? 8 : 31,
                          ),
                        ),
                        child: SizedBox.square(
                          dimension: widget.recording ? 32 : 62,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShutterRing extends CustomPainter {
  _ShutterRing(this.progress, {required this.recording, required this.enabled})
    : super(repaint: recording ? progress : null);

  final Animation<double> progress;
  final bool recording;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final ring = Paint()
      ..color = enabled
          ? CameraTokens.foreground.withValues(alpha: .9)
          : CameraTokens.pressed
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    canvas.drawCircle(center, 39.5, ring);
    if (recording && progress.value > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 39.5),
        -math.pi / 2,
        progress.value * 2 * math.pi,
        false,
        ring
          ..color = CameraTokens.record
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_ShutterRing oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.recording != recording ||
      oldDelegate.enabled != enabled;
}
