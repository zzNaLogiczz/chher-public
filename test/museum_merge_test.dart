import 'package:chh_app/models/models.dart';
import 'package:chh_app/museum/museum_marks.dart';
import 'package:chh_app/museum/museum_merge.dart';
import 'package:chh_app/museum/museum_models.dart';
import 'package:chh_app/parser/post_note_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const _author = '作者被禁止或删除 内容自动屏蔽';
const _admin = '该帖被管理员或版主屏蔽';
const _original = '原来写得很长的一段正文,一共有好几十个字,足够看出有没有被改短。';

Post _post(int pid, {int? floor, String text = _original, String? lock}) =>
    Post(
      pid: pid,
      floor: floor ?? pid,
      floorIsKnown: true,
      author: 'a',
      authorUid: '1',
      timeRaw: '',
      content: lock == null && text.isNotEmpty ? [TextBlock(text)] : const [],
      lock: lock == null ? null : PostLock(text: lock, needsPassword: false),
    );

List<MuseumFloor> _floors(Iterable<int> pids) => [
  for (final pid in pids) MuseumFloor(pid: pid, floor: pid, file: '0001'),
];

final _now = DateTime(2026, 12, 25);

MuseumMergeResult _merge(
  Iterable<int> saved,
  Map<int, Post> old,
  List<List<Post>> runs, {
  Map<int, MuseumMark> marks = const {},
}) => museumMerge(
  saved: _floors(saved),
  old: old,
  runs: [
    for (final run in runs)
      [for (final post in run) MuseumFetched(post, 'v1/0001')],
  ],
  marks: marks,
  now: _now,
);

Map<int, String> _files(MuseumMergeResult result) => {
  for (final floor in result.floors) floor.pid: floor.file,
};

void main() {
  final old = {for (var i = 1; i <= 4; i++) i: _post(i)};

  test('两种屏蔽提示都认得,分出原因', () {
    expect(suppressionReason(_author), 'author');
    expect(suppressionReason(_admin), 'admin');
    expect(suppressionReason('该帖被版主屏蔽'), 'admin');
    expect(suppressionReason('提示: 该帖被管理员屏蔽'), 'admin');
    expect(suppressionReason('本帖为密码帖'), isNull);
    expect(isSuppressedNoticeText(_admin), isFalse);
  });

  test('屏蔽版不覆盖原文,记下原因;新楼接在后面', () {
    final result = _merge(
      [1, 2],
      old,
      [
        [_post(1, lock: _admin), _post(2, lock: _author), _post(9)],
      ],
    );
    expect(_files(result), {1: '0001', 2: '0001', 9: 'v1/0001'});
    expect(result.marks[1]!.reason, 'admin');
    expect(result.marks[2]!.reason, 'author');
    expect(result.marks[1]!.atCapture, isFalse);
    expect(result.accepted.map((p) => p.pid), [9]);
  });

  test('删除提示、整楼消失都保留原文', () {
    final result = _merge(
      [1, 2, 3],
      old,
      [
        [_post(1), _post(2, lock: '该帖已被删除')],
      ],
    );
    expect(_files(result), {1: 'v1/0001', 2: '0001', 3: '0001'});
    expect(result.marks[2]!.kind, MuseumMarkKind.deleted);
    expect(result.marks[3]!.kind, MuseumMarkKind.deleted);
  });

  test('明显变短的版本不覆盖;只剩编辑记录也算', () {
    final result = _merge(
      [1, 2, 3],
      old,
      [
        [
          _post(1, text: _original.substring(0, 10)),
          _post(2, text: ''),
          _post(3, text: '${_original.substring(0, 25)}。'),
        ],
      ],
    );
    expect(_files(result), {1: '0001', 2: '0001', 3: 'v1/0001'});
    expect(result.marks[1]!.kind, MuseumMarkKind.shortened);
    expect(result.marks[2]!.kind, MuseumMarkKind.shortened);
    expect(result.marks[3], isNull);
  });

  test('删楼让页码错位:按 pid 合并,一楼只出现一次,不会丢', () {
    // 第 2 楼删掉后,原来第 2 页的第 4 楼挪到了第 1 页。
    final result = _merge(
      [1, 2, 3, 4],
      old,
      [
        [_post(1), _post(3, floor: 2), _post(4, floor: 3)],
        [_post(4, floor: 3), _post(5, floor: 4)],
      ],
    );
    expect(result.floors.map((f) => f.pid), [1, 2, 3, 4, 5]);
    expect(result.marks[2]!.kind, MuseumMarkKind.deleted);
    expect(result.marks.keys, [2]);
    expect(_files(result)[2], '0001');
  });

  test('没重读的中间页原样不动,也不算删除', () {
    final result = _merge(
      [1, 2, 3, 4],
      old,
      [
        [_post(1)],
        [_post(4)],
      ],
    );
    expect(result.floors.map((f) => f.pid), [1, 2, 3, 4]);
    expect(result.marks, isEmpty);
  });

  test('入藏时就被屏蔽的楼,后来恢复就补上原文', () {
    final result = _merge(
      [1],
      {1: _post(1, lock: _author)},
      [
        [_post(1)],
      ],
      marks: {
        1: MuseumMark(
          kind: MuseumMarkKind.suppressed,
          reason: 'author',
          foundAt: _now,
          atCapture: true,
        ),
      },
    );
    expect(_files(result), {1: 'v1/0001'});
    expect(result.marks, isEmpty);
  });

  test('提示页和现状判定', () {
    PageMessage message(String text, [PageMessageKind? kind]) =>
        PageMessage(kind ?? PageMessageKind.message, text);
    expect(museumGoneReason(message('抱歉，指定的主题不存在或已被删除')), 'deleted');
    expect(
      museumGoneReason(message('没有权限', PageMessageKind.permissionDenied)),
      'noperm',
    );
    expect(
      museumGoneReason(message('请先登录', PageMessageKind.loginRequired)),
      'noperm',
    );
    expect(museumGoneReason(message('您的请求过于频繁')), isNull);

    MuseumMark mark({bool atCapture = false}) => MuseumMark(
      kind: MuseumMarkKind.suppressed,
      reason: 'admin',
      foundAt: _now,
      atCapture: atCapture,
    );
    MuseumStatus status(Map<int, MuseumMark> marks, {String? gone}) =>
        museumStatusFrom(
          const MuseumStatus(),
          marks,
          openingPid: 1,
          now: _now,
          gone: gone,
        );
    expect(status({1: mark()}).state, MuseumStatusState.banned);
    expect(status({2: mark(), 3: mark()}).state, MuseumStatusState.part);
    expect(status({2: mark(), 3: mark()}).blocked, 2);
    expect(status({1: mark(atCapture: true)}).state, MuseumStatusState.ok);
    expect(status({}, gone: 'deleted').state, MuseumStatusState.gone);
    final first = status({2: mark()});
    final later = museumStatusFrom(
      first,
      {2: mark()},
      openingPid: 1,
      now: _now.add(const Duration(days: 3)),
    );
    expect(later.foundAt, _now);
  });
}
