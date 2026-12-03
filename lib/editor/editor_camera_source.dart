import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../attachments/camera_gif_encoder.dart';
import '../network/serial_queue.dart';
import 'editor_camera_files.dart';

abstract interface class EditorCameraSource {
  Future<void> open();
  Widget preview();
  Future<String> takePhoto();
  Future<void> startFrames(void Function(GifFrame) onFrame);
  Future<void> stopFrames();
  int get rotationQuarterTurns;
  bool get mirror;
  bool get canFlip;
  Future<void> flip();
  Future<void> close();
  Future<void> openSettings();
}

class EditorCameraPermissionDenied implements Exception {
  const EditorCameraPermissionDenied({this.restricted = false});

  final bool restricted;
}

@visibleForTesting
class EditorCameraFrameSampler {
  GifFrame? _previous;
  int? _firstSampleUs;
  int _nextSlot = 0;
  bool _exhausted = false;

  void accept(
    int elapsedUs,
    GifFrame? Function() readFrame,
    void Function(GifFrame) onFrame, {
    VoidCallback? onExhausted,
  }) {
    final slot =
        (elapsedUs - (_firstSampleUs ?? elapsedUs)) ~/
        CameraGifEncoder.sampleInterval.inMicroseconds;
    if (_exhausted || slot < _nextSlot || slot >= CameraGifEncoder.maxFrames) {
      return;
    }
    final GifFrame? frame;
    try {
      frame = readFrame();
    } on OutOfMemoryError {
      // Keep the complete prefix and avoid allocating again until the next clip.
      _exhausted = true;
      onExhausted?.call();
      return;
    }
    if (frame == null) return;
    _firstSampleUs ??= elapsedUs;
    // Reuse the last sample for slots the camera skipped.
    while (_nextSlot < slot) {
      onFrame(_previous!);
      _nextSlot++;
    }
    onFrame(frame);
    _previous = frame;
    _nextSlot++;
  }
}

class DeviceEditorCameraSource implements EditorCameraSource {
  final _operations = SerialQueue();
  final _controller = ValueNotifier<CameraController?>(null);
  CameraGifFramePreparer? _gifFramePreparer;
  List<CameraDescription>? _lenses;
  int _lensIndex = 0;

  CameraController get _active =>
      _controller.value ?? (throw StateError('Camera is closed'));

  @override
  Future<void> open() => _operations.run(_open);

  Future<CameraController> _open() async {
    final active = _controller.value;
    if (active != null) return active;
    final lenses = _lenses ??= await _availableLenses();
    if (lenses.isEmpty) {
      throw CameraException('NoCamera', 'No camera is available');
    }
    return _controller.value = await _initialize(lenses[_lensIndex]);
  }

  Future<List<CameraDescription>> _availableLenses() async {
    final cameras = await availableCameras();
    return [
      for (final direction in [
        CameraLensDirection.back,
        CameraLensDirection.front,
        CameraLensDirection.external,
      ])
        ...cameras.where((camera) => camera.lensDirection == direction).take(1),
    ];
  }

  Future<CameraController> _initialize(
    CameraDescription lens, [
    ResolutionPreset preset = ResolutionPreset.high,
  ]) async {
    final controller = CameraController(
      lens,
      preset,
      enableAudio: false,
      imageFormatGroup: Platform.isIOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    try {
      await controller.initialize();
      return controller;
    } catch (error) {
      try {
        await controller.dispose();
      } on Exception {
        // Keep the initialization error visible if teardown also fails.
      }
      if (error is CameraException) {
        switch (error.code) {
          case 'CameraAccessDenied':
          case 'CameraAccessDeniedWithoutPrompt':
            throw const EditorCameraPermissionDenied();
          case 'CameraAccessRestricted':
            throw const EditorCameraPermissionDenied(restricted: true);
        }
      }
      rethrow;
    }
  }

  @override
  Widget preview() => ValueListenableBuilder<CameraController?>(
    valueListenable: _controller,
    builder: (context, controller, _) {
      if (controller == null) return const SizedBox.shrink();
      return ValueListenableBuilder<CameraValue>(
        valueListenable: controller,
        child: CameraPreview(controller),
        builder: (context, value, child) {
          final size = value.previewSize!;
          final oriented = switch (_orientation(value)) {
            DeviceOrientation.landscapeLeft ||
            DeviceOrientation.landscapeRight => size,
            _ => size.flipped,
          };
          return FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox.fromSize(size: oriented, child: child),
          );
        },
      );
    },
  );

  @override
  Future<String> takePhoto() => _operations.run(() async {
    final lens = (await _open()).description;
    await _close();
    try {
      // The plugin applies the controller preset to stills and streams alike.
      final still = await _initialize(lens, ResolutionPreset.max);
      try {
        final photo = await still.takePicture();
        return (await stageEditorCameraPhoto(File(photo.path))).path;
      } finally {
        await still.dispose();
      }
    } finally {
      try {
        await _open();
      } on Exception {
        // A saved photo is still usable. The next capture can reopen preview.
      }
    }
  });

  @override
  Future<void> startFrames(void Function(GifFrame) onFrame) =>
      _operations.run(() async {
        final controller = await _open();
        if (!controller.supportsImageStreaming()) {
          throw CameraException('NoImageStream', 'Camera has no image stream');
        }
        await controller.lockCaptureOrientation();
        final turns = rotationQuarterTurns;
        final mirrored = mirror;
        final clock = Stopwatch()..start();
        final sampler = EditorCameraFrameSampler();
        CameraGifFramePreparer? preparer;
        try {
          final framePreparer = const CameraGifEncoder().framePreparer();
          preparer = framePreparer;
          await controller.startImageStream((image) {
            sampler.accept(
              clock.elapsedMicroseconds,
              () => _sample(image, framePreparer, turns, mirrored),
              onFrame,
              onExhausted: () => stopFrames().ignore(),
            );
          });
          _gifFramePreparer = framePreparer;
        } catch (_) {
          preparer?.dispose();
          await controller.unlockCaptureOrientation();
          rethrow;
        }
      });

  GifFrame? _sample(
    CameraImage image,
    CameraGifFramePreparer preparer,
    int turns,
    bool mirrored,
  ) {
    final format = switch (image.format.group) {
      ImageFormatGroup.yuv420 when image.planes.length == 3 =>
        GifFrameFormat.yuv420,
      ImageFormatGroup.bgra8888 when image.planes.length == 1 =>
        GifFrameFormat.bgra8888,
      _ => null,
    };
    if (format == null) return null;
    final frame = GifFrame(
      width: image.width,
      height: image.height,
      format: format,
      planes: [
        for (final plane in image.planes)
          GifPlane(
            bytes: plane.bytes,
            rowStride: plane.bytesPerRow,
            pixelStride:
                plane.bytesPerPixel ??
                (format == GifFrameFormat.bgra8888 ? 4 : 1),
          ),
      ],
    );
    try {
      return preparer.prepare(
        frame,
        rotationQuarterTurns: turns,
        mirror: mirrored,
      );
    } on ArgumentError {
      return null;
    }
  }

  @override
  Future<void> stopFrames() => _operations.run(() async {
    final controller = _controller.value;
    if (controller != null) await _stopFrames(controller);
  });

  Future<void> _stopFrames(CameraController controller) async {
    try {
      if (controller.value.isStreamingImages) {
        try {
          await controller.stopImageStream();
        } finally {
          await controller.unlockCaptureOrientation();
        }
      }
    } finally {
      _gifFramePreparer?.dispose();
      _gifFramePreparer = null;
    }
  }

  DeviceOrientation _orientation(CameraValue value) =>
      value.lockedCaptureOrientation ?? value.deviceOrientation;

  @override
  int get rotationQuarterTurns {
    final value = _active.value;
    // AVFoundation applies orientation and front-camera mirroring in its output.
    if (Platform.isIOS) return 0;
    final displayTurns = switch (_orientation(value)) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 1,
      DeviceOrientation.portraitDown => 2,
      DeviceOrientation.landscapeRight => 3,
    };
    final lens = value.description;
    final relativeTurns = lens.lensDirection == CameraLensDirection.back
        ? -displayTurns
        : displayTurns;
    return (lens.sensorOrientation ~/ 90 + relativeTurns) % 4;
  }

  @override
  bool get mirror =>
      Platform.isAndroid &&
      _active.description.lensDirection == CameraLensDirection.front;

  @override
  bool get canFlip => (_lenses?.length ?? 0) > 1;

  @override
  Future<void> flip() => _operations.run(() async {
    final lenses = _lenses;
    if (lenses == null || lenses.length < 2) return;
    final next = (_lensIndex + 1) % lenses.length;
    await _close();
    _controller.value = await _initialize(lenses[next]);
    _lensIndex = next;
  });

  @override
  Future<void> close() => _operations.run(_close);

  Future<void> _close() async {
    final controller = _controller.value;
    if (controller == null) return;
    _controller.value = null;
    try {
      await _stopFrames(controller);
    } finally {
      await controller.dispose();
    }
  }

  @override
  Future<void> openSettings() async {
    final opened = await const MethodChannel(
      'chh/update',
    ).invokeMethod<bool>('openAppSettings');
    if (opened != true) throw StateError('App settings failed to open');
  }
}
