import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:chh_app/attachments/camera_gif_encoder.dart';
import 'package:chh_app/editor/editor_camera_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('captures 100 ms slots from the first valid frame, capped at 50', () {
    final sampler = EditorCameraFrameSampler();
    const first = GifFrame(
      width: 320,
      height: 240,
      format: GifFrameFormat.bgra8888,
      planes: [],
    );
    const later = GifFrame(
      width: 400,
      height: 300,
      format: GifFrameFormat.bgra8888,
      planes: [],
    );
    final frames = <GifFrame>[];
    sampler.accept(10000, () => null, frames.add);
    sampler.accept(170000, () => first, frames.add);
    sampler.accept(230000, () => fail('Same slot must be skipped'), frames.add);
    expect(frames, [first]);

    sampler.accept(495000, () => later, frames.add);
    expect(frames, [first, first, first, later]);

    sampler.accept(5070000, () => later, frames.add);
    sampler.accept(5170000, () => fail('Over five seconds'), frames.add);
    expect(frames, hasLength(CameraGifEncoder.maxFrames));
    expect(frames.last, same(later));
  });

  test('retains the recorded prefix when capture allocation fails', () {
    final sampler = EditorCameraFrameSampler();
    const frame = GifFrame(
      width: 405,
      height: 720,
      format: GifFrameFormat.yuv420,
      planes: [],
    );
    final frames = <GifFrame>[];
    var exhausted = 0;
    sampler.accept(0, () => frame, frames.add);
    sampler.accept(100000, () => frame, frames.add);
    sampler.accept(
      200000,
      () => throw const OutOfMemoryError(),
      frames.add,
      onExhausted: () => exhausted++,
    );
    sampler.accept(300000, () => fail('Do not allocate again'), frames.add);
    expect(frames, [frame, frame]);
    expect(exhausted, 1);
  });

  test('opens both lenses at high and captures stills at max', () async {
    final directory = await Directory.systemTemp.createTemp('chh-camera-test-');
    addTearDown(() => directory.delete(recursive: true));
    final previousPlatform = CameraPlatform.instance;
    final platform = _TestCameraPlatform(directory);
    CameraPlatform.instance = platform;
    addTearDown(() => CameraPlatform.instance = previousPlatform);
    final source = DeviceEditorCameraSource();
    addTearDown(source.close);

    await source.open();
    final photo = File(await source.takePhoto());
    addTearDown(photo.delete);
    expect(await photo.readAsBytes(), [1, 2, 3]);
    await source.flip();
    final front = File(await source.takePhoto());
    addTearDown(front.delete);
    expect(await front.readAsBytes(), [1, 2, 3]);
    await source.close();

    expect(platform.sessions, [
      (CameraLensDirection.back, ResolutionPreset.high),
      (CameraLensDirection.back, ResolutionPreset.max),
      (CameraLensDirection.back, ResolutionPreset.high),
      (CameraLensDirection.front, ResolutionPreset.high),
      (CameraLensDirection.front, ResolutionPreset.max),
      (CameraLensDirection.front, ResolutionPreset.high),
    ]);
    expect(platform.shots, [2, 5]);
  });
}

class _TestCameraPlatform extends CameraPlatform {
  _TestCameraPlatform(this.directory);

  final Directory directory;
  final sessions = <(CameraLensDirection, ResolutionPreset?)>[];
  final shots = <int>[];
  int? _active;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(
      name: 'back',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
    CameraDescription(
      name: 'front',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 270,
    ),
  ];

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();

  @override
  Future<int> createCameraWithSettings(
    CameraDescription description,
    MediaSettings? mediaSettings,
  ) async {
    expect(_active, isNull);
    sessions.add((description.lensDirection, mediaSettings?.resolutionPreset));
    return _active = sessions.length;
  }

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(
        CameraInitializedEvent(
          cameraId,
          1280,
          720,
          ExposureMode.auto,
          true,
          FocusMode.auto,
          true,
        ),
      );

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {}

  @override
  Future<XFile> takePicture(int cameraId) async {
    expect(_active, cameraId);
    shots.add(cameraId);
    final photo = File('${directory.path}/shot-$cameraId.jpg');
    await photo.writeAsBytes([1, 2, 3]);
    return XFile(photo.path);
  }

  @override
  Future<void> dispose(int cameraId) async {
    expect(_active, cameraId);
    _active = null;
  }
}
