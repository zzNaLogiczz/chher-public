/// 用户组门槛是全站资料,退出账号后继续复用。
library;

import 'dart:convert';
import 'dart:io';

import '../core/chh_urls.dart';
import '../network/chh_client.dart';
import '../parser/space_parser.dart';

export '../parser/space_parser.dart' show UserGroupPermissions, UserGroupType;

typedef _Level = ({UserGroupPermissions permissions, DateTime fetchedAt});

class UserGroupLevels {
  final ChhClient client;
  final DateTime Function() _now;
  File? _file;
  final _levels = <int, _Level>{};
  final _failedAt = <int, DateTime>{};
  final _pending = <int, Future<UserGroupPermissions?>>{};
  Future<void>? _loading;
  Future<void> _writes = Future<void>.value();
  static const _ttl = Duration(days: 7);

  /// 注入目录和时钟即可离线验证,不经过平台通道。
  UserGroupLevels(this.client, {Directory? directory, DateTime Function()? now})
    : _file = _cacheFile(directory),
      _now = now ?? DateTime.now;

  static File? _cacheFile(Directory? directory) =>
      directory == null ? null : File('${directory.path}/levels-v2.json');

  Future<void> attach(Directory? directory) async {
    // 先合并前一次读取,避免它晚到后漏写到新目录。
    await _loading;
    _file = _cacheFile(directory);
    _loading = null;
    await _load();
    if (_levels.isNotEmpty || _failedAt.isNotEmpty) await _persist();
  }

  bool _isFresh(DateTime at) => _now().difference(at) < _ttl;

  UserGroupPermissions? fresh(int gid) {
    final level = _levels[gid];
    if (level == null ||
        level.permissions.type == null ||
        !_isFresh(level.fetchedAt)) {
      return null;
    }
    return level.permissions;
  }

  Future<int?> lowerCredits(int gid) async {
    await _load();
    final old = _levels[gid];
    if (old != null && _isFresh(old.fetchedAt)) {
      return old.permissions.lowerCredits;
    }
    return (await lookup(gid))?.lowerCredits;
  }

  /// 同组请求合并，失败时保留旧数据，菜单通过 fresh 只读取有效期内的权限。
  Future<UserGroupPermissions?> lookup(int gid) {
    if (gid <= 0) return Future.value(null);
    return _pending.putIfAbsent(
      gid,
      () => _lookup(gid).whenComplete(() {
        _pending.remove(gid);
      }),
    );
  }

  Future<UserGroupPermissions?> _lookup(int gid) async {
    await _load();
    final cached = fresh(gid);
    if (cached != null) return cached;
    final failedAt = _failedAt[gid];
    if (failedAt != null && _isFresh(failedAt)) {
      return _levels[gid]?.permissions;
    }
    final attemptedAt = _now();
    try {
      final html = await client.getHtml(
        Uri.parse('${ChhUrls.base}/home.php?mod=spacecp&ac=usergroup&gid=$gid'),
        refresh: true,
      );
      final permissions = parseUserGroupPermissions(html, gid: gid);
      if (permissions != null) {
        _levels[gid] = (permissions: permissions, fetchedAt: attemptedAt);
        _failedAt.remove(gid);
        await _persist();
        return permissions;
      }
    } catch (_) {
      // 请求失败也遵守查询间隔。
    }
    _failedAt[gid] = attemptedAt;
    await _persist();
    return _levels[gid]?.permissions;
  }

  Future<void> _load() => _loading ??= _read();

  Future<void> _read() async {
    final file = _file;
    if (file == null || await _readVersion(file, 2)) return;
    if (await _readVersion(File('${file.parent.path}/levels-v1.json'), 1)) {
      await _writeSnapshot();
    }
  }

  Future<bool> _readVersion(File file, int version) async {
    try {
      if (!await file.exists()) return false;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map || decoded['version'] != version) return false;
      final groups = decoded['groups'];
      if (groups is! Map) return false;
      for (final entry in groups.entries) {
        final gid = int.tryParse(entry.key.toString());
        final value = entry.value;
        if (gid == null || gid <= 0 || value is! Map) continue;
        final name = value['name'];
        final at = value['fetchedAt'];
        if (name is! String || name.isEmpty || at is! int) continue;
        final fetchedAt = DateTime.fromMillisecondsSinceEpoch(at);
        final existing = _levels[gid];
        if (existing != null && !fetchedAt.isAfter(existing.fetchedAt)) {
          continue;
        }
        final permissions = UserGroupPermissions(
          name: name,
          type: UserGroupType.values
              .where((type) => type.name == value['type'])
              .firstOrNull,
          lowerCredits: _integer(value['lowerCredits']),
          upperCredits: _integer(value['upperCredits']),
          canRate: _boolean(value['canRate']),
          canComment: _boolean(value['canComment']),
          canUploadImages: _boolean(value['canUploadImages']),
          canUploadAttachments: _boolean(value['canUploadAttachments']),
          maxAttachmentBytes: _integer(value['maxAttachmentBytes']),
          hasAttachmentSizeInfo: value['hasAttachmentSizeInfo'] == true,
          maxDailyAttachmentBytes: _integer(value['maxDailyAttachmentBytes']),
          maxDailyAttachmentCount: _integer(value['maxDailyAttachmentCount']),
        );
        _levels[gid] = (permissions: permissions, fetchedAt: fetchedAt);
      }
      final failedAt = decoded['failedAt'];
      if (failedAt is Map) {
        for (final entry in failedAt.entries) {
          final gid = int.tryParse(entry.key.toString());
          final time = entry.value;
          if (gid == null || gid <= 0 || time is! int) continue;
          final at = DateTime.fromMillisecondsSinceEpoch(time);
          final existing = _failedAt[gid];
          if (existing == null || at.isAfter(existing)) _failedAt[gid] = at;
        }
      }
      return true;
    } catch (_) {
      // 损坏文件按空字典处理,首个成功请求会原子替换它。
      return false;
    }
  }

  static int? _integer(Object? value) => value is int ? value : null;
  static bool? _boolean(Object? value) => value is bool ? value : null;

  Future<void> _persist() => _writes = _writes.then((_) async {
    // 接线读盘期间的请求可以先完成,落盘须等旧字典合并后再快照。
    await _load();
    await _writeSnapshot();
  });

  Future<void> _writeSnapshot() async {
    final file = _file;
    if (file == null) return;
    try {
      final payload = jsonEncode({
        'version': 2,
        'groups': _levels.map((gid, level) {
          final group = level.permissions;
          return MapEntry('$gid', {
            'name': group.name,
            'type': group.type?.name,
            'lowerCredits': group.lowerCredits,
            'upperCredits': group.upperCredits,
            'canRate': group.canRate,
            'canComment': group.canComment,
            'canUploadImages': group.canUploadImages,
            'canUploadAttachments': group.canUploadAttachments,
            'maxAttachmentBytes': group.maxAttachmentBytes,
            'hasAttachmentSizeInfo': group.hasAttachmentSizeInfo,
            'maxDailyAttachmentBytes': group.maxDailyAttachmentBytes,
            'maxDailyAttachmentCount': group.maxDailyAttachmentCount,
            'fetchedAt': level.fetchedAt.millisecondsSinceEpoch,
          });
        }),
        'failedAt': _failedAt.map(
          (gid, at) => MapEntry('$gid', at.millisecondsSinceEpoch),
        ),
      });
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(payload, flush: true);
      await temporary.rename(file.path);
    } catch (_) {
      // 目录不可写时内存字典仍可使用。
    }
  }
}

/// 差额反推上限;缺少有效区间时保留未知状态。
double? userGroupProgress({
  required int lowerCredits,
  required int credits,
  required int remainingCredits,
}) {
  final upper = credits + remainingCredits;
  if (upper <= lowerCredits || credits < lowerCredits) return null;
  return ((credits - lowerCredits) / (upper - lowerCredits)).clamp(0.0, 1.0);
}
