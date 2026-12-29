/// 补存合并和现状判定的纯规则。已经存下的原文只增不减。
library;

import '../models/models.dart';
import '../parser/post_note_parser.dart';
import 'museum_marks.dart';
import 'museum_models.dart';

final _deleted = RegExp(r'(?:已被|已经被|被)删除');

bool _deletionNotice(Post post) {
  bool says(String text) =>
      suppressionReason(text) == null && _deleted.hasMatch(text);
  if (post.lock case final lock?) return says(lock.text);
  return post.content.whereType<QuoteBlock>().any(
    (block) =>
        block.isNotice &&
        block.children.whereType<TextBlock>().any((b) => says(b.text)),
  );
}

/// 一楼的分量:字数,图片、链接按几十个字算。
int museumPostWeight(Post post) {
  var weight = 0;
  void visit(List<ContentBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case TextBlock(:final text):
          weight += text.replaceAll(RegExp(r'\s+'), '').runes.length;
        case ImageBlock() || BilibiliBlock():
          weight += 40;
        case SiteLinkBlock():
          weight += 20;
        case QuoteBlock(:final children, :final isNotice):
          if (!isNotice) visit(children);
        case DividerBlock():
          break;
      }
    }
  }

  visit(post.content);
  return weight;
}

/// 新版不能盖掉旧版时说明是哪种情况;可以用新版返回 null。
MuseumMarkKind? museumKeepOld(Post old, Post next) {
  // 旧版本来就是屏蔽提示,换什么都不亏;恢复了就把原文补上。
  if (postSuppression(old) != null) return null;
  if (postSuppression(next) != null) return MuseumMarkKind.suppressed;
  if (_deletionNotice(next) && !_deletionNotice(old)) {
    return MuseumMarkKind.deleted;
  }
  final before = museumPostWeight(old);
  if (before > 0 && museumPostWeight(next) * 2 < before) {
    return MuseumMarkKind.shortened;
  }
  return null;
}

class MuseumFetched {
  const MuseumFetched(this.post, this.file);
  final Post post;
  final String file;
}

class MuseumMergeResult {
  const MuseumMergeResult(this.floors, this.marks, this.accepted);

  final List<MuseumFloor> floors;
  final Map<int, MuseumMark> marks;

  /// 用了新版的楼,它们的图要下。
  final List<Post> accepted;
}

/// 把重新读到的楼并进已存的清单。
///
/// [runs] 是几段连续的论坛分页(第 1 页;上次的末页往后),[old] 是这些 pid
/// 已存的版本。没读到的楼原样保留。
MuseumMergeResult museumMerge({
  required List<MuseumFloor> saved,
  required Map<int, Post> old,
  required List<List<MuseumFetched>> runs,
  required Map<int, MuseumMark> marks,
  required DateTime now,
}) {
  final floors = [...saved];
  final next = {...marks};
  final accepted = <Post>[];
  final known = {for (final floor in saved) floor.pid};
  final seen = <int>{};
  final added = <int>{};

  MuseumMark mark(int pid, MuseumMarkKind kind, String? reason, bool capture) {
    final previous = next[pid];
    return MuseumMark(
      kind: kind,
      reason: reason,
      foundAt: previous?.kind == kind ? previous!.foundAt : now,
      atCapture: capture,
    );
  }

  int indexOf(int pid) => floors.indexWhere((floor) => floor.pid == pid);

  for (final run in runs) {
    for (var i = 0; i < run.length; i++) {
      final MuseumFetched(:post, :file) = run[i];
      if (!seen.add(post.pid)) continue;
      final floor = MuseumFloor(
        pid: post.pid,
        floor: post.floorIsKnown ? post.floor : null,
        authorUid: post.authorUid,
        file: file,
      );
      final suppression = postSuppression(post);
      if (!known.contains(post.pid)) {
        // 插在同一段里下一个已存的楼之前,没有就接在最后。
        final after = run
            .skip(i + 1)
            .where((f) => known.contains(f.post.pid))
            .firstOrNull;
        if (after == null) {
          floors.add(floor);
        } else {
          floors.insert(indexOf(after.post.pid), floor);
        }
        added.add(post.pid);
        accepted.add(post);
        if (suppression != null) {
          next[post.pid] = mark(
            post.pid,
            MuseumMarkKind.suppressed,
            suppression,
            true,
          );
        }
        continue;
      }
      final previous = old[post.pid];
      // 读不出旧版就不换。
      if (previous == null) continue;
      final kept = museumKeepOld(previous, post);
      if (kept != null) {
        next[post.pid] = mark(post.pid, kept, suppression, false);
        continue;
      }
      floors[indexOf(post.pid)] = floor;
      accepted.add(post);
      if (suppression != null) {
        next[post.pid] = mark(
          post.pid,
          MuseumMarkKind.suppressed,
          suppression,
          true,
        );
      } else {
        next.remove(post.pid);
      }
    }
  }

  // 夹在读到的楼中间却不见了的,是论坛删掉了;最后一段一直到帖子末尾。
  for (final (index, run) in runs.indexed) {
    final positions = [
      for (final fetched in run)
        if (known.contains(fetched.post.pid))
          saved.indexWhere((floor) => floor.pid == fetched.post.pid),
    ];
    if (positions.isEmpty) continue;
    positions.sort();
    final end = index == runs.length - 1 ? saved.length - 1 : positions.last;
    for (var i = positions.first; i <= end; i++) {
      final pid = saved[i].pid;
      if (seen.contains(pid) || added.contains(pid)) continue;
      final current = next[pid];
      if (current == null || current.atCapture) {
        next[pid] = MuseumMark(kind: MuseumMarkKind.deleted, foundAt: now);
      }
    }
  }
  return MuseumMergeResult(floors, next, accepted);
}

/// 论坛的提示页说明帖子看不到了时,返回原因;其他提示返回 null。
String? museumGoneReason(PageMessage message) => switch (message.kind) {
  PageMessageKind.permissionDenied || PageMessageKind.loginRequired => 'noperm',
  PageMessageKind.message when message.text.contains('没有权限') => 'noperm',
  PageMessageKind.message
      when message.text.contains('不存在') || message.text.contains('已被删除') =>
    'deleted',
  _ => null,
};

/// 按屏蔽记录定现状;[openingPid] 是主楼。
MuseumStatus museumStatusFrom(
  MuseumStatus previous,
  Map<int, MuseumMark> marks, {
  required int? openingPid,
  required DateTime now,
  String? gone,
}) {
  final blocked = [
    for (final e in marks.entries)
      if (e.value.kind == MuseumMarkKind.suppressed && !e.value.atCapture) e,
  ];
  final opening = blocked.where((e) => e.key == openingPid).firstOrNull;
  final state = gone != null
      ? MuseumStatusState.gone
      : opening != null
      ? MuseumStatusState.banned
      : blocked.isNotEmpty
      ? MuseumStatusState.part
      : MuseumStatusState.ok;
  final reason =
      gone ?? opening?.value.reason ?? blocked.firstOrNull?.value.reason;
  return MuseumStatus(
    state: state,
    reason: state == MuseumStatusState.ok ? null : reason,
    foundAt: state == MuseumStatusState.ok
        ? null
        : previous.state == state && previous.foundAt != null
        ? previous.foundAt
        : now,
    checkedAt: now,
    blocked: blocked.length,
  );
}
