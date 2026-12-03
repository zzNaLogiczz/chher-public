import 'dart:io';

Future<File> _cameraFile(String extension) async {
  final directory = await Directory(
    '${Directory.systemTemp.path}/chhers-camera',
  ).create(recursive: true);
  return File(
    '${directory.path}/${DateTime.now().microsecondsSinceEpoch}.$extension',
  );
}

Future<File> stageEditorCameraPhoto(File original) async {
  try {
    final destination = await _cameraFile('jpg');
    return await original.rename(destination.path);
  } on FileSystemException {
    await original.delete().then<void>((_) {}, onError: (Object _) {});
    rethrow;
  }
}

Future<File> stageEditorCameraGif(List<int> bytes) async {
  final file = await _cameraFile('gif');
  try {
    return await file.writeAsBytes(bytes);
  } on FileSystemException {
    await file.delete().then<void>((_) {}, onError: (Object _) {});
    rethrow;
  }
}
