/// 备份包用的最小 ZIP:只有存储和 deflate,文件名一律 UTF-8。不支持 ZIP64。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _local = 0x04034b50, _central = 0x02014b50, _end = 0x06054b50;
const _utf8Names = 0x0800;
const _max32 = 0xffffffff, _max16 = 0xffff;

/// 单个条目解出来最多这么大,防着坏包撑爆内存。
const museumZipEntryLimit = 256 * 1024 * 1024;

final Uint32List _crcTable = () {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = c.isOdd ? 0xedb88320 ^ (c >> 1) : c >> 1;
    }
    table[i] = c;
  }
  return table;
}();

int museumCrc32(List<int> bytes) {
  var c = 0xffffffff;
  for (var i = 0; i < bytes.length; i++) {
    c = _crcTable[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
  }
  return c ^ 0xffffffff;
}

/// 这个包超出了最小实现的范围(4 GB 或 65535 个文件)。
class MuseumZipTooLarge implements Exception {
  const MuseumZipTooLarge();
}

class MuseumZipBroken implements Exception {
  const MuseumZipBroken(this.reason);
  final String reason;
  @override
  String toString() => 'MuseumZipBroken: $reason';
}

/// 同步写,只在后台 isolate 或测试里用。
class MuseumZipWriter {
  MuseumZipWriter(File target) : _out = target.openSync(mode: FileMode.write);

  final RandomAccessFile _out;
  final _directory = BytesBuilder();
  var _count = 0;
  var _offset = 0;

  /// 图片和已经压过的文件用 [store],不再白压一遍。
  void add(String name, List<int> data, {bool store = false}) {
    final path = utf8.encode(name);
    final packed = store ? data : ZLibCodec(raw: true).encode(data);
    final method = store ? 0 : 8;
    final crc = museumCrc32(data);
    if (_count >= _max16 ||
        data.length >= _max32 ||
        _offset + 30 + path.length + packed.length >= _max32) {
      throw const MuseumZipTooLarge();
    }
    final head = ByteData(30)
      ..setUint32(0, _local, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, _utf8Names, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint32(10, 0x00210000, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, packed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, path.length, Endian.little);
    final central = ByteData(46)
      ..setUint32(0, _central, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, _utf8Names, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint32(12, 0x00210000, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, packed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, path.length, Endian.little)
      ..setUint32(42, _offset, Endian.little);
    _directory
      ..add(central.buffer.asUint8List())
      ..add(path);
    _out
      ..writeFromSync(head.buffer.asUint8List())
      ..writeFromSync(path)
      ..writeFromSync(packed);
    _offset += 30 + path.length + packed.length;
    _count++;
  }

  void close() {
    final directory = _directory.takeBytes();
    final end = ByteData(22)
      ..setUint32(0, _end, Endian.little)
      ..setUint16(8, _count, Endian.little)
      ..setUint16(10, _count, Endian.little)
      ..setUint32(12, directory.length, Endian.little)
      ..setUint32(16, _offset, Endian.little);
    _out
      ..writeFromSync(directory)
      ..writeFromSync(end.buffer.asUint8List())
      ..closeSync();
  }
}

class _Item {
  const _Item(this.method, this.crc, this.packed, this.size, this.offset);
  final int method, crc, packed, size, offset;
}

class MuseumZipReader {
  MuseumZipReader._(this._in, this._items);

  factory MuseumZipReader(File source) {
    final file = source.openSync();
    try {
      return MuseumZipReader._(file, _directoryOf(file));
    } on MuseumZipBroken {
      file.closeSync();
      rethrow;
    } catch (error) {
      file.closeSync();
      throw MuseumZipBroken('${error.runtimeType}');
    }
  }

  final RandomAccessFile _in;
  final Map<String, _Item> _items;

  Iterable<String> get names => _items.keys;
  bool contains(String name) => _items.containsKey(name);

  static Map<String, _Item> _directoryOf(RandomAccessFile file) {
    final length = file.lengthSync();
    // 结束记录后面最多跟 65535 字节注释。
    final tail = length < 22 + _max16 ? length : 22 + _max16;
    file.setPositionSync(length - tail);
    final bytes = file.readSync(tail);
    final data = ByteData.sublistView(bytes);
    var at = bytes.length - 22;
    while (at >= 0 && data.getUint32(at, Endian.little) != _end) {
      at--;
    }
    if (at < 0) throw const MuseumZipBroken('no directory');
    final count = data.getUint16(at + 10, Endian.little);
    final size = data.getUint32(at + 12, Endian.little);
    final offset = data.getUint32(at + 16, Endian.little);
    if (offset + size > length) throw const MuseumZipBroken('directory range');
    file.setPositionSync(offset);
    final directory = file.readSync(size);
    final view = ByteData.sublistView(directory);
    final items = <String, _Item>{};
    var p = 0;
    for (var i = 0; i < count; i++) {
      if (p + 46 > directory.length ||
          view.getUint32(p, Endian.little) != _central) {
        throw const MuseumZipBroken('directory entry');
      }
      final nameLength = view.getUint16(p + 28, Endian.little);
      final skip =
          view.getUint16(p + 30, Endian.little) +
          view.getUint16(p + 32, Endian.little);
      final name = utf8.decode(directory.sublist(p + 46, p + 46 + nameLength));
      items[name] = _Item(
        view.getUint16(p + 10, Endian.little),
        view.getUint32(p + 16, Endian.little),
        view.getUint32(p + 20, Endian.little),
        view.getUint32(p + 24, Endian.little),
        view.getUint32(p + 42, Endian.little),
      );
      p += 46 + nameLength + skip;
    }
    return items;
  }

  /// 没有这一项返回 null;内容对不上 CRC 抛 [MuseumZipBroken]。
  Uint8List? read(String name) {
    final item = _items[name];
    if (item == null) return null;
    if (item.size > museumZipEntryLimit || item.packed > museumZipEntryLimit) {
      throw const MuseumZipBroken('entry too large');
    }
    _in.setPositionSync(item.offset);
    final head = ByteData.sublistView(_in.readSync(30));
    if (head.lengthInBytes < 30 || head.getUint32(0, Endian.little) != _local) {
      throw const MuseumZipBroken('local header');
    }
    _in.setPositionSync(
      item.offset +
          30 +
          head.getUint16(26, Endian.little) +
          head.getUint16(28, Endian.little),
    );
    final packed = _in.readSync(item.packed);
    final Uint8List data;
    switch (item.method) {
      case 0:
        data = packed;
      case 8:
        final out = _Limit(item.size);
        try {
          ZLibCodec(raw: true).decoder.startChunkedConversion(out)
            ..add(packed)
            ..close();
        } on FormatException {
          throw const MuseumZipBroken('deflate');
        }
        data = out.bytes.takeBytes();
      default:
        throw const MuseumZipBroken('method');
    }
    if (data.length != item.size || museumCrc32(data) != item.crc) {
      throw const MuseumZipBroken('checksum');
    }
    return data;
  }

  void close() => _in.closeSync();
}

/// 解出来的比声明的大就停。
class _Limit implements Sink<List<int>> {
  _Limit(this.size);
  final int size;
  final bytes = BytesBuilder();

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > size) {
      throw const MuseumZipBroken('entry overflow');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
