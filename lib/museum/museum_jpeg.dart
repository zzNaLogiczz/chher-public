/// 基线 JPEG 编码(4:2:0),长图用:dart:ui 只会出 PNG。
///
/// 输入是一条条宽度一致的 RGBA 横带,按顺序拼成整张图。在后台 isolate 里跑。
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const _zigzag = [
  0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, //
  12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
  35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
  58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];
const _lumaQuant = [
  16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, //
  14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
  18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92,
  49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99,
];
const _chromaQuant = [
  17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, //
  24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
];
// 规范附录 K 的标准哈夫曼表:各长度的码数和符号。
const _dcLumaBits = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0];
const _dcChromaBits = [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0];
const _dcValues = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const _acLumaBits = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125];
const _acChromaBits = [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 119];
const _acLumaValues = [
  0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, //
  0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xa1, 0x08,
  0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72,
  0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28,
  0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45,
  0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
  0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75,
  0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
  0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3,
  0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6,
  0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9,
  0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2,
  0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4,
  0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa,
];
const _acChromaValues = [
  0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, //
  0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91,
  0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1,
  0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26,
  0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44,
  0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
  0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74,
  0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
  0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a,
  0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4,
  0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7,
  0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda,
  0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4,
  0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa,
];

class _Huffman {
  _Huffman(List<int> counts, List<int> values) {
    var code = 0, k = 0;
    for (var bits = 1; bits <= 16; bits++) {
      for (var i = 0; i < counts[bits - 1]; i++) {
        codes[values[k]] = code++;
        sizes[values[k]] = bits;
        k++;
      }
      code <<= 1;
    }
  }
  final codes = Uint16List(256);
  final sizes = Uint8List(256);
}

class _Writer {
  _Writer(this._file);
  final RandomAccessFile _file;
  final _buffer = Uint8List(64 * 1024);
  var _length = 0;
  var _bits = 0, _count = 0;

  /// 接着上一段没凑满一字节的几位写。
  void resume(int bits, int count) {
    _bits = bits;
    _count = count;
  }

  void byte(int value) {
    if (_length == _buffer.length) flush();
    _buffer[_length++] = value;
  }

  void word(int value) {
    byte(value >> 8);
    byte(value & 0xff);
  }

  void bits(int code, int size) {
    _bits = (_bits << size) | (code & ((1 << size) - 1));
    _count += size;
    while (_count >= 8) {
      _count -= 8;
      final value = (_bits >> _count) & 0xff;
      byte(value);
      if (value == 0xff) byte(0);
    }
    _bits &= (1 << _count) - 1;
  }

  void finishBits() {
    if (_count > 0) bits(0x7f, 8 - _count);
  }

  void flush() {
    _file.writeFromSync(_buffer, 0, _length);
    _length = 0;
  }
}

class _Component {
  _Component(List<int> quant, this.dc, this.ac) {
    for (var v = 0; v < 8; v++) {
      for (var u = 0; u < 8; u++) {
        final i = v * 8 + u;
        divisors[i] = 1 / (quant[i] * _scale[u] * _scale[v] * 8);
      }
    }
  }

  // AAN 快速 DCT 的缩放因子并进量化里。
  static final _scale = [
    1.0,
    for (var k = 1; k < 8; k++) math.cos(k * math.pi / 16) * math.sqrt2,
  ];

  final divisors = Float64List(64);
  final _Huffman dc, ac;
  var previous = 0;
}

void _dct(Float64List d) {
  for (var pass = 0; pass < 2; pass++) {
    final step = pass == 0 ? 1 : 8, next = pass == 0 ? 8 : 1;
    for (var line = 0; line < 8; line++) {
      final o = line * next;
      final d0 = d[o], d1 = d[o + step], d2 = d[o + 2 * step];
      final d3 = d[o + 3 * step], d4 = d[o + 4 * step], d5 = d[o + 5 * step];
      final d6 = d[o + 6 * step], d7 = d[o + 7 * step];
      final s0 = d0 + d7, s7 = d0 - d7, s1 = d1 + d6, s6 = d1 - d6;
      final s2 = d2 + d5, s5 = d2 - d5, s3 = d3 + d4, s4 = d3 - d4;
      var a = s0 + s3, c = s1 + s2;
      final b = s0 - s3, e = s1 - s2;
      d[o] = a + c;
      d[o + 4 * step] = a - c;
      final z1 = (e + b) * 0.707106781;
      d[o + 2 * step] = b + z1;
      d[o + 6 * step] = b - z1;
      a = s4 + s5;
      c = s5 + s6;
      final g = s6 + s7;
      final z5 = (a - g) * 0.382683433;
      final z2 = 0.541196100 * a + z5;
      final z4 = 1.306562965 * g + z5;
      final z3 = c * 0.707106781;
      final z11 = s7 + z3, z13 = s7 - z3;
      d[o + 5 * step] = z13 + z2;
      d[o + 3 * step] = z13 - z2;
      d[o + step] = z11 + z4;
      d[o + 7 * step] = z11 - z4;
    }
  }
}

void _block(_Writer out, Float64List samples, Int32List q, _Component c) {
  _dct(samples);
  for (var i = 0; i < 64; i++) {
    final source = _zigzag[i];
    final value = samples[source] * c.divisors[source];
    q[i] = value < 0 ? -(0.5 - value).floor() : (value + 0.5).floor();
  }
  void number(int value, _Huffman table, int run) {
    final size = value.abs().bitLength;
    final symbol = (run << 4) | size;
    out.bits(table.codes[symbol], table.sizes[symbol]);
    if (size > 0) out.bits(value < 0 ? value - 1 : value, size);
  }

  number(q[0] - c.previous, c.dc, 0);
  c.previous = q[0];
  var last = 63;
  while (last > 0 && q[last] == 0) {
    last--;
  }
  var run = 0;
  for (var i = 1; i <= last; i++) {
    final value = q[i];
    if (value == 0) {
      run++;
      continue;
    }
    while (run > 15) {
      out.bits(c.ac.codes[0xf0], c.ac.sizes[0xf0]);
      run -= 16;
    }
    number(value, c.ac, run);
    run = 0;
  }
  if (last < 63) out.bits(c.ac.codes[0], c.ac.sizes[0]);
}

List<int> _table(List<int> base, int quality) {
  final scale = quality < 50 ? 5000 ~/ quality : 200 - quality * 2;
  return [for (final v in base) ((v * scale + 50) ~/ 100).clamp(1, 255)];
}

/// JPEG 头里高度只有两字节。
const museumJpegMaxHeight = 65535;

/// 写到一半的 JPEG。只有数字和没凑满 16 行的像素,能整个送进后台再拿回来。
class MuseumJpegStream {
  MuseumJpegStream._(this.width, this.quality, this._heightAt, this._pending);

  final int width, quality;

  /// 高度写在文件的这个位置,收尾时回填。
  final int _heightAt;

  /// 已经收到的像素行数,最后就是图高。
  int height = 0;
  Uint8List _pending;
  var _bits = 0, _count = 0;
  final _dc = [0, 0, 0];
}

/// 一次扫描要用的表。
class _Encoder {
  _Encoder(this.width, int quality)
    : luma = _table(_lumaQuant, quality),
      chroma = _table(_chromaQuant, quality),
      stride = width * 4 {
    final dcL = _Huffman(_dcLumaBits, _dcValues);
    final dcC = _Huffman(_dcChromaBits, _dcValues);
    final acL = _Huffman(_acLumaBits, _acLumaValues);
    final acC = _Huffman(_acChromaBits, _acChromaValues);
    y = _Component(luma, dcL, acL);
    cb = _Component(chroma, dcC, acC);
    cr = _Component(chroma, dcC, acC);
  }

  final int width, stride;
  final List<int> luma, chroma;
  late final _Component y, cb, cr;
  final _blocks = List.generate(4, (_) => Float64List(64));
  final _blue = Float64List(64), _red = Float64List(64);
  final _q = Int32List(64);

  /// 编一行 MCU:[rows] 里从 [at] 起的 16 行。
  void encode(_Writer out, Uint8List rows, int at) {
    for (var left = 0; left < width; left += 16) {
      _blue.fillRange(0, 64, 0);
      _red.fillRange(0, 64, 0);
      for (var v = 0; v < 16; v++) {
        for (var u = 0; u < 16; u++) {
          final x = left + u < width ? left + u : width - 1;
          final p = at + v * stride + x * 4;
          final r = rows[p], g = rows[p + 1], b = rows[p + 2];
          _blocks[(v >> 3) * 2 + (u >> 3)][(v & 7) * 8 + (u & 7)] =
              0.299 * r + 0.587 * g + 0.114 * b - 128;
          final c = (v >> 1) * 8 + (u >> 1);
          _blue[c] += (-0.168736 * r - 0.331264 * g + 0.5 * b) * .25;
          _red[c] += (0.5 * r - 0.418688 * g - 0.081312 * b) * .25;
        }
      }
      for (final block in _blocks) {
        _block(out, block, _q, y);
      }
      _block(out, _blue, _q, cb);
      _block(out, _red, _q, cr);
    }
  }
}

/// 写好文件头,高度先占位。
MuseumJpegStream startMuseumJpeg(File target, int width, {int quality = 85}) {
  assert(width > 0 && width < 65536);
  final file = target.openSync(mode: FileMode.write);
  final out = _Writer(file);
  out
    ..word(0xffd8)
    ..word(0xffe0)
    ..word(16);
  const [
    0x4a,
    0x46,
    0x49,
    0x46,
    0,
    1,
    1,
    0,
    0,
    1,
    0,
    1,
    0,
    0,
  ].forEach(out.byte);
  for (final (id, table) in [
    (0, _table(_lumaQuant, quality)),
    (1, _table(_chromaQuant, quality)),
  ]) {
    out
      ..word(0xffdb)
      ..word(67)
      ..byte(id);
    for (final i in _zigzag) {
      out.byte(table[i]);
    }
  }
  out
    ..word(0xffc0)
    ..word(17)
    ..byte(8);
  out.flush();
  final heightAt = file.positionSync();
  out
    ..word(0)
    ..word(width)
    ..byte(3);
  for (final (id, sampling, table) in const [
    (1, 0x22, 0),
    (2, 0x11, 1),
    (3, 0x11, 1),
  ]) {
    out
      ..byte(id)
      ..byte(sampling)
      ..byte(table);
  }
  for (final (kind, bits, values) in const [
    (0x00, _dcLumaBits, _dcValues),
    (0x10, _acLumaBits, _acLumaValues),
    (0x01, _dcChromaBits, _dcValues),
    (0x11, _acChromaBits, _acChromaValues),
  ]) {
    out
      ..word(0xffc4)
      ..word(19 + values.length)
      ..byte(kind);
    bits.forEach(out.byte);
    values.forEach(out.byte);
  }
  out
    ..word(0xffda)
    ..word(12)
    ..byte(3);
  for (final (id, tables) in const [(1, 0x00), (2, 0x11), (3, 0x11)]) {
    out
      ..byte(id)
      ..byte(tables);
  }
  out
    ..byte(0)
    ..byte(63)
    ..byte(0)
    ..flush();
  file.closeSync();
  return MuseumJpegStream._(width, quality, heightAt, Uint8List(0));
}

/// 接着编:[rgba] 是紧跟着上一段的若干整行。凑满 16 行的写进文件,剩下的记着。
MuseumJpegStream appendMuseumJpeg(
  File target,
  MuseumJpegStream state,
  Uint8List rgba,
) {
  final encoder = _Encoder(state.width, state.quality);
  final stride = encoder.stride;
  assert(rgba.length % stride == 0);
  state.height += rgba.length ~/ stride;
  final group = stride * 16;
  final held = state._pending.length;
  if (held + rgba.length < group) {
    state._pending = Uint8List(held + rgba.length)
      ..setRange(0, held, state._pending)
      ..setRange(held, held + rgba.length, rgba);
    return state;
  }
  final file = target.openSync(mode: FileMode.append);
  final out = _resume(file, encoder, state);
  var offset = 0;
  if (held > 0) {
    final first = Uint8List(group)
      ..setRange(0, held, state._pending)
      ..setRange(held, group, rgba);
    encoder.encode(out, first, 0);
    offset = group - held;
  }
  for (; offset + group <= rgba.length; offset += group) {
    encoder.encode(out, rgba, offset);
  }
  state._pending = Uint8List.fromList(Uint8List.sublistView(rgba, offset));
  _suspend(out, encoder, state);
  file.closeSync();
  return state;
}

_Writer _resume(
  RandomAccessFile file,
  _Encoder encoder,
  MuseumJpegStream state,
) {
  encoder.y.previous = state._dc[0];
  encoder.cb.previous = state._dc[1];
  encoder.cr.previous = state._dc[2];
  return _Writer(file)..resume(state._bits, state._count);
}

void _suspend(_Writer out, _Encoder encoder, MuseumJpegStream state) {
  state
    .._dc[0] = encoder.y.previous
    .._dc[1] = encoder.cb.previous
    .._dc[2] = encoder.cr.previous
    .._bits = out._bits
    .._count = out._count;
  out.flush();
}

/// 收尾:不够 16 行的重复最后一行,写结束标记,回填高度。
void finishMuseumJpeg(File target, MuseumJpegStream state) {
  assert(state.height > 0 && state.height <= museumJpegMaxHeight);
  final encoder = _Encoder(state.width, state.quality);
  final stride = encoder.stride;
  final file = target.openSync(mode: FileMode.append);
  final out = _resume(file, encoder, state);
  final held = state._pending.length;
  if (held > 0) {
    final rows = Uint8List(stride * 16)..setRange(0, held, state._pending);
    for (var at = held; at < rows.length; at += stride) {
      rows.setRange(at, at + stride, rows, at - stride);
    }
    encoder.encode(out, rows, 0);
  }
  out
    ..finishBits()
    ..word(0xffd9)
    ..flush();
  file
    ..setPositionSync(state._heightAt)
    ..writeFromSync([state.height >> 8, state.height & 0xff])
    ..closeSync();
}

/// 把 [strips] 一次编成 [target];高度是各条之和。
void encodeMuseumJpeg(
  File target,
  int width,
  List<Uint8List> strips, {
  int quality = 85,
}) {
  var state = startMuseumJpeg(target, width, quality: quality);
  for (final strip in strips) {
    state = appendMuseumJpeg(target, state, strip);
  }
  finishMuseumJpeg(target, state);
}
