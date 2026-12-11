import 'dart:convert';
import 'dart:io';

import 'package:chh_app/data/thread_read_index.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late File file;
  final created = <ThreadReadIndex>[];

  ThreadReadIndex make(
    File? f, {
    int capacity = 2000,
    Duration writeDelay = const Duration(seconds: 2),
  }) {
    final index = ThreadReadIndex(
      f,
      capacity: capacity,
      writeDelay: writeDelay,
    );
    created.add(index);
    return index;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('chh-read-test-');
    file = File('${directory.path}/threads-v1.json');
  });
  tearDown(() async {
    for (final index in created) {
      index.dispose();
    }
    created.clear();
    await directory.delete(recursive: true);
  });

  test('unrecorded thread is unseen', () {
    expect(make(file).stateOf(1, replies: 10), isA<ThreadReadUnseen>());
  });

  test('opened is seen; grown reply count yields +N', () {
    final index = make(file)..markRead(1, 10);
    expect(index.stateOf(1, replies: 10), isA<ThreadReadSeen>());
    final grown = index.stateOf(1, replies: 13);
    expect((grown as ThreadReadNewReplies).count, 3);
  });

  test('decreased reply count stays seen, never negative', () {
    final index = make(file)..markRead(1, 10);
    expect(index.stateOf(1, replies: 4), isA<ThreadReadSeen>());
  });

  test('seen state survives restart', () async {
    final first = make(file)..markRead(42, 7);
    await first.flush();
    final restarted = make(file);
    await restarted.load();
    expect(restarted.stateOf(42, replies: 7), isA<ThreadReadSeen>());
    expect(restarted.stateOf(42, replies: 9), isA<ThreadReadNewReplies>());
  });

  test('over capacity evicts the oldest', () async {
    final index = make(file, capacity: 50);
    for (var tid = 1; tid <= 60; tid++) {
      index.markRead(tid, 1);
    }
    await index.flush();
    expect(index.stateOf(1, replies: 1), isA<ThreadReadUnseen>());
    expect(index.stateOf(60, replies: 1), isA<ThreadReadSeen>());
    final stored = jsonDecode(await file.readAsString())['threads'] as Map;
    expect(stored.length, 50);
  });

  test('eviction is by at, not by insertion order', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '1': {'r': 1, 'at': 9000},
          '2': {'r': 1, 'at': 1000},
          '3': {'r': 1, 'at': 5000},
        },
      }),
    );
    final index = make(file, capacity: 3);
    await index.load();
    index.markRead(4, 1);
    expect(index.stateOf(2, replies: 1), isA<ThreadReadUnseen>());
    expect(index.stateOf(1, replies: 1), isA<ThreadReadSeen>());
  });

  test('corrupt JSON degrades silently to nothing seen', () async {
    await file.writeAsString('not json');
    final index = make(file);
    await index.load();
    expect(index.stateOf(1, replies: 1), isA<ThreadReadUnseen>());
    index.markRead(1, 1);
    expect(index.stateOf(1, replies: 1), isA<ThreadReadSeen>());
    await index.flush();
    expect(jsonDecode(await file.readAsString()), isA<Map>());
  });

  test('wrong version and malformed entries are ignored', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 2,
        'threads': {
          '1': {'r': 1, 'at': 1},
        },
      }),
    );
    final wrong = make(file);
    await wrong.load();
    expect(wrong.stateOf(1, replies: 1), isA<ThreadReadUnseen>());

    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '1': {'r': null, 'at': 1},
          '2': {'r': -3, 'at': 1},
          'x': {'r': 1, 'at': 1},
          '3': 'oops',
          '4': {'r': 6, 'at': 1},
        },
      }),
    );
    final partial = make(file);
    await partial.load();
    expect(partial.stateOf(1, replies: 1), isA<ThreadReadUnseen>());
    expect(partial.stateOf(2, replies: 1), isA<ThreadReadUnseen>());
    expect(partial.stateOf(3, replies: 1), isA<ThreadReadUnseen>());
    expect(partial.stateOf(4, replies: 6), isA<ThreadReadSeen>());
  });

  test('unwritable storage never throws', () async {
    final blocked = File('${directory.path}/missing/deeper/threads-v1.json');
    // A regular file where the parent directory should be makes IO fail.
    await File('${directory.path}/missing').writeAsString('x');
    final index = make(blocked)..markRead(1, 5);
    await index.load();
    await index.flush();
    expect(index.stateOf(1, replies: 5), isA<ThreadReadSeen>());
  });

  test('null file is pure memory and does not throw', () async {
    final index = make(null)..markRead(1, 5);
    expect(index.stateOf(1, replies: 5), isA<ThreadReadSeen>());
    await index.load();
    await index.flush();
  });

  test('repeated markRead with same value notifies once', () {
    final index = make(file);
    var n = 0;
    index.addListener(() => n++);
    index
      ..markRead(1, 5)
      ..markRead(1, 5);
    expect(n, 1);
    index.markRead(1, 6);
    expect(n, 2);
  });

  test('marks made before load win over disk and are not lost', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '1': {'r': 3, 'at': 1},
          '2': {'r': 8, 'at': 1},
        },
      }),
    );
    final index = make(file)..markRead(1, 9);
    await index.load();
    expect(index.stateOf(1, replies: 9), isA<ThreadReadSeen>());
    expect(index.stateOf(2, replies: 8), isA<ThreadReadSeen>());
    await index.flush();
    final stored = jsonDecode(await file.readAsString())['threads'] as Map;
    expect(stored['1']['r'], 9);
    expect(stored['2']['r'], 8);
  });

  test('writes are debounced and coalesced; flush forces them out', () async {
    final index = make(file, writeDelay: const Duration(milliseconds: 500));
    index.markRead(1, 1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    index.markRead(2, 2);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      file.existsSync(),
      isFalse,
      reason: 'still inside the debounce window',
    );

    await Future<void>.delayed(const Duration(milliseconds: 900));
    final stored = jsonDecode(await file.readAsString())['threads'] as Map;
    expect(stored.keys.toSet(), {'1', '2'});

    index.markRead(3, 3);
    await index.flush();
    final flushed = jsonDecode(await file.readAsString())['threads'] as Map;
    expect(flushed.containsKey('3'), isTrue);
  });

  test(
    'attach swaps in storage, keeping listeners and earlier marks',
    () async {
      final index = make(null)..markRead(1, 5);
      var n = 0;
      index.addListener(() => n++);
      await index.attach(file);
      expect(index.stateOf(1, replies: 5), isA<ThreadReadSeen>());
      await index.flush();
      final stored = jsonDecode(await file.readAsString())['threads'] as Map;
      expect(stored.containsKey('1'), isTrue);
      index.markRead(2, 1);
      expect(n, greaterThan(0));
    },
  );

  test(
    'repeat open refreshes at without notifying, so it outlives stale',
    () async {
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'threads': {
            '1': {'r': 1, 'at': 1000},
            '2': {'r': 1, 'at': 2000},
          },
        }),
      );
      final index = make(file, capacity: 2);
      await index.load();
      var n = 0;
      index.addListener(() => n++);
      index.markRead(1, 1);
      expect(n, 0);
      index.markRead(3, 1);
      expect(index.stateOf(1, replies: 1), isA<ThreadReadSeen>());
      expect(index.stateOf(2, replies: 1), isA<ThreadReadUnseen>());
    },
  );

  test('future-dated entries cannot evict the one just marked', () async {
    final future = DateTime.now().millisecondsSinceEpoch + 10000000;
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '1': {'r': 1, 'at': future},
          '2': {'r': 1, 'at': future + 1},
        },
      }),
    );
    final index = make(file, capacity: 2);
    await index.load();
    index.markRead(3, 1);
    expect(index.stateOf(3, replies: 1), isA<ThreadReadSeen>());
    expect(index.stateOf(1, replies: 1), isA<ThreadReadUnseen>());
  });

  test(
    'capacity 0 terminates instead of spinning',
    () {
      final index = make(null, capacity: 0)..markRead(1, 1);
      expect(index.stateOf(1, replies: 1), isA<ThreadReadSeen>());
    },
    timeout: const Timeout(Duration(seconds: 5)),
  );

  test('old format reads replies and has no position', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '42': {'r': 7, 'at': 1000},
        },
      }),
    );
    final index = make(file);
    await index.load();
    expect(index.stateOf(42, replies: 7), isA<ThreadReadSeen>());
    expect(index.positionOf(42), isNull);
  });

  test(
    'positions round trip separately and choose the latest stream',
    () async {
      final index = make(file)
        ..markRead(42, 20)
        ..markPosition(
          42,
          ThreadReadPositionStream.thread,
          pid: 123,
          floor: 40,
          page: 5,
          ratio: .25,
          at: 100,
        )
        ..markPosition(
          42,
          ThreadReadPositionStream.author,
          pid: 126,
          floor: 41,
          page: 3,
          ratio: .5,
          at: 200,
        );
      expect(index.positionOf(42)?.stream, ThreadReadPositionStream.author);
      final author = index.positionOf(
        42,
        stream: ThreadReadPositionStream.author,
      );
      expect(author?.pid, 126);
      expect(author?.floor, 41);
      expect(author?.page, 3);
      expect(author?.ratio, .5);
      await index.flush();
      final restarted = make(file);
      await restarted.load();
      expect(restarted.stateOf(42, replies: 20), isA<ThreadReadSeen>());
      expect(restarted.positionOf(42)?.pid, 126);
      expect(
        restarted.positionOf(42, stream: ThreadReadPositionStream.thread)?.pid,
        123,
      );
    },
  );

  test(
    'top position serializes nullable fields and can be read again',
    () async {
      final index = make(file)
        ..markPosition(42, ThreadReadPositionStream.thread);
      await index.flush();
      final restarted = make(file);
      await restarted.load();
      final position = restarted.positionOf(42);
      expect(position?.pid, isNull);
      expect(position?.floor, isNull);
      expect(position?.page, 1);
      expect(position?.ratio, 0);
    },
  );

  test('corrupt position degrades without losing replies', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '42': {
            'r': 7,
            'at': 1000,
            'pos': {
              'thread': {
                'pid': 0,
                'floor': 40,
                'page': 5,
                'ratio': .25,
                'at': 100,
              },
              'author': {
                'pid': 126,
                'floor': 'bad',
                'page': 3,
                'ratio': 1.5,
                'at': 200,
              },
            },
          },
        },
      }),
    );
    final index = make(file);
    await index.load();
    expect(index.stateOf(42, replies: 7), isA<ThreadReadSeen>());
    expect(index.positionOf(42), isNull);
  });

  test(
    'markRead preserves positions; eviction removes them with the entry',
    () async {
      final index = make(file, capacity: 1)
        ..markRead(1, 1)
        ..markPosition(
          1,
          ThreadReadPositionStream.thread,
          pid: 11,
          floor: 2,
          page: 2,
          ratio: .2,
          at: 10,
        )
        ..markRead(2, 2);
      expect(index.positionOf(1), isNull);
      expect(index.stateOf(1), isA<ThreadReadUnseen>());
      expect(index.positionOf(2)?.pid, isNull);
      index.markRead(2, 9);
      expect(index.positionOf(2)?.pid, isNull);
    },
  );

  test('position writes share read debounce', () async {
    final index = make(file, writeDelay: const Duration(milliseconds: 300));
    index.markPosition(
      1,
      ThreadReadPositionStream.thread,
      pid: 11,
      floor: 2,
      page: 2,
      ratio: .2,
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(file.existsSync(), isFalse);
    index.markPosition(
      2,
      ThreadReadPositionStream.author,
      pid: 12,
      floor: 3,
      page: 3,
      ratio: .3,
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final stored = jsonDecode(await file.readAsString())['threads'] as Map;
    expect(stored.length, 2);
  });

  test(
    'position-only entry has no reply baseline and round-trips without r',
    () async {
      final first = make(file, writeDelay: Duration.zero)
        ..markPosition(
          5,
          ThreadReadPositionStream.thread,
          pid: 51,
          floor: 9,
          page: 1,
          ratio: .4,
        );
      expect(first.stateOf(5, replies: 30), isA<ThreadReadUnseen>());
      expect(first.repliesOf(5), isNull);
      await first.flush();
      final stored =
          (jsonDecode(await file.readAsString())['threads'] as Map)['5'] as Map;
      expect(stored.containsKey('r'), isFalse);
      final second = make(file);
      await second.load();
      expect(second.positionOf(5)?.pid, 51);
      expect(second.stateOf(5, replies: 30), isA<ThreadReadUnseen>());
      second.markRead(5, 30);
      expect(second.stateOf(5, replies: 32), isA<ThreadReadNewReplies>());
      expect(second.positionOf(5)?.pid, 51);
    },
  );

  test('entry without r and without positions is dropped', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'threads': {
          '6': {'at': 1},
        },
      }),
    );
    final index = make(file);
    await index.load();
    expect(index.stateOf(6, replies: 3), isA<ThreadReadUnseen>());
    expect(index.positionOf(6), isNull);
  });

  test('persistent only with a file', () {
    expect(make(null).persistent, isFalse);
    expect(make(file).persistent, isTrue);
  });
}
