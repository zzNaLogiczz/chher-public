typedef ImageDimensions = ({int width, int height});

extension ImageLongEdge on ImageDimensions {
  int get longEdge => width > height ? width : height;
}

/// Only inspects container headers. The caller can pass a bounded prefix.
ImageDimensions? readImageDimensions(List<int> bytes) {
  bool startsWith(List<int> header) {
    if (bytes.length < header.length) return false;
    for (var i = 0; i < header.length; i++) {
      if (bytes[i] != header[i]) return false;
    }
    return true;
  }

  int be16(int i) => (bytes[i] << 8) | bytes[i + 1];
  int be32(int i) => (be16(i) << 16) | be16(i + 2);
  int le16(int i) => (bytes[i + 1] << 8) | bytes[i];

  if (startsWith(const [
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    0,
    0,
    0,
    13,
    0x49,
    0x48,
    0x44,
    0x52,
  ])) {
    return bytes.length < 33 ? null : _dimensions(be32(16), be32(20));
  }
  if (startsWith(const [0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) ||
      startsWith(const [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])) {
    return bytes.length < 13 ? null : _dimensions(le16(6), le16(8));
  }
  if (!startsWith(const [0xff, 0xd8])) return null;
  var offset = 2;
  while (offset < bytes.length && bytes[offset++] == 0xff) {
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset >= bytes.length) break;
    final marker = bytes[offset++];
    if (marker == 0 || marker == 0xd9 || marker == 0xda) break;
    if (marker == 1 || (marker >= 0xd0 && marker <= 0xd7)) continue;
    if (offset + 2 > bytes.length) break;
    final length = be16(offset);
    if (length < 2 || offset + length > bytes.length) break;
    if (marker >= 0xc0 &&
        marker <= 0xcf &&
        marker != 0xc4 &&
        marker != 0xc8 &&
        marker != 0xcc) {
      if (length < 11 || length != 8 + 3 * bytes[offset + 7]) return null;
      return _dimensions(be16(offset + 5), be16(offset + 3));
    }
    offset += length;
  }
  return null;
}

ImageDimensions? _dimensions(int width, int height) =>
    width > 0 && width <= 0x7fffffff && height > 0 && height <= 0x7fffffff
    ? (width: width, height: height)
    : null;
