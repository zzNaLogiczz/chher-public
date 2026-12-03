import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/models.dart';

typedef AccountLevelInfo = ({
  int gid,
  String name,
  int? credits,
  DateTime updatedAt,
});

class AccountLevels extends ChangeNotifier {
  AccountLevels({required this.fetchProfile, required this.isActive});

  final Future<UserProfile> Function(String uid) fetchProfile;
  final bool Function(String uid) isActive;
  final _levels = <String, AccountLevelInfo>{};
  final _stale = <String>{};
  final _observedGroups = <String, String>{};
  final _pending = <String, Future<AccountLevelInfo?>>{};
  final _editedBeforeAttach = <String>{};
  File? _file;
  Future<void>? _writes;

  AccountLevelInfo? forUser(String uid) =>
      _stale.contains(uid) ? null : _levels[uid];

  void put(UserProfile profile) {
    final uid = profile.sourceUid;
    final gid = profile.groupId;
    final group = profile.group;
    if (uid == null ||
        uid != profile.uid ||
        !isActive(uid) ||
        gid == null ||
        gid <= 0 ||
        group == null ||
        group.isEmpty) {
      return;
    }
    final expectedGroup = _observedGroups[uid];
    if (expectedGroup != null && group != expectedGroup) {
      return;
    }
    _levels[uid] = (
      gid: gid,
      name: group,
      credits: profile.credits ?? _levels[uid]?.credits,
      updatedAt: DateTime.now(),
    );
    _stale.remove(uid);
    unawaited(_changed(uid));
  }

  void observeHeader(String uid, String group) {
    if (!isActive(uid) || _observedGroups[uid] == group) return;
    _observedGroups[uid] = group;
    _checkHeader(uid, group);
  }

  void _checkHeader(String uid, String group) {
    final level = _levels[uid];
    if (level == null) return;
    if (level.name == group) {
      if (_stale.remove(uid)) unawaited(_changed(uid));
    } else {
      if (_stale.add(uid)) unawaited(_changed(uid));
      unawaited(load(uid));
    }
  }

  Future<AccountLevelInfo?> load(String uid) async {
    final cached = forUser(uid);
    if (cached != null || !isActive(uid)) return cached;
    final pending = _pending[uid];
    if (pending != null) return pending;
    late final Future<AccountLevelInfo?> request;
    request = Future.microtask(() async {
      try {
        if (_pending[uid] != request || !isActive(uid)) return null;
        final profile = await fetchProfile(uid);
        if (_pending[uid] != request || profile.uid != uid) return null;
        put(profile);
        return forUser(uid);
      } catch (_) {
        return null;
      } finally {
        if (_pending[uid] == request) _pending.remove(uid);
      }
    });
    return _pending[uid] = request;
  }

  Future<void> remove(String uid) {
    _levels.remove(uid);
    _stale.remove(uid);
    _observedGroups.remove(uid);
    _pending.remove(uid);
    return _changed(uid);
  }

  Future<void> attach(File file) async {
    try {
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      for (final MapEntry(key: uid, value: row) in data.entries) {
        if (_editedBeforeAttach.contains(uid) || row is! Map<String, dynamic>) {
          continue;
        }
        final gid = row['gid'];
        final name = row['name'];
        final time = row['updatedAt'];
        final credits = row['credits'];
        if (gid is! int ||
            gid <= 0 ||
            name is! String ||
            name.isEmpty ||
            time is! int) {
          continue;
        }
        _levels[uid] = (
          gid: gid,
          name: name,
          credits: credits is int ? credits : null,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(time),
        );
        if (row['stale'] == true) _stale.add(uid);
      }
    } catch (_) {
      // Local storage may be missing or corrupt.
    }
    _file = file;
    for (final MapEntry(key: uid, value: group) in _observedGroups.entries) {
      _checkHeader(uid, group);
    }
    notifyListeners();
    if (_editedBeforeAttach.isNotEmpty) {
      _editedBeforeAttach.clear();
      await flush();
    }
  }

  Future<void> _changed(String uid) {
    if (_file == null) _editedBeforeAttach.add(uid);
    notifyListeners();
    return flush();
  }

  Future<void> flush() async {
    final file = _file;
    if (file == null) return;
    return _writes = (_writes ?? Future<void>.value()).then((_) async {
      try {
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(
          jsonEncode({
            for (final MapEntry(key: uid, value: level) in _levels.entries)
              uid: {
                'gid': level.gid,
                'name': level.name,
                'credits': level.credits,
                'updatedAt': level.updatedAt.millisecondsSinceEpoch,
                if (_stale.contains(uid)) 'stale': true,
              },
          }),
        );
        await temporary.rename(file.path);
      } catch (_) {
        // Keep the in-memory records when storage is unavailable.
      }
    });
  }
}
