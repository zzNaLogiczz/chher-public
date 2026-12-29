/// 藏品阅读:把存下的内容当作论坛分页,交给帖子页原样去读。
///
/// 没补存过就按 pages/ 一页页读;补存过按 floors.json 里的楼重新分页。
library;

import '../models/models.dart';
import '../parser/background_parser.dart';
import 'museum_marks.dart';
import 'museum_models.dart';
import 'museum_store.dart';

class MuseumReader {
  MuseumReader({
    required this.store,
    required this.tid,
    required this.dispatch,
  });

  final MuseumStore store;
  final int tid;
  final ParserDispatch dispatch;

  static const pageSize = 30;
  final _files = <String, Future<ThreadDetail>>{};
  Future<MuseumFloors?>? _floors;
  int _revision = -1;

  int get _count => store[tid]?.pages ?? 0;

  Future<MuseumFloors?> _manifest() {
    final revision = store[tid]?.revision ?? 0;
    if (revision != _revision) {
      _revision = revision;
      _files.clear();
      _floors = null;
    }
    return _floors ??= store.floors(tid);
  }

  Future<ThreadDetail> _file(String name) {
    final cached = _files[name];
    if (cached != null) return cached;
    final page = int.tryParse(name.split('/').last) ?? 1;
    Future<ThreadDetail> open() async => parseThreadAsync(
      await store.readPageFile(tid, name),
      tid: tid,
      fallbackPage: page,
      savedAt: await store.pageSavedAt(tid, name),
      dispatch: dispatch,
    );
    final read = open();
    _files[name] = read;
    read.then<void>((_) {}, onError: (Object _) => _files.remove(name));
    return read;
  }

  Future<ThreadDetail> _saved(int page) => _file(museumPageFile(page));

  /// 清单里的这几楼,各自从它那一页里取。
  Future<ThreadDetail> _assemble(
    List<MuseumFloor> floors,
    int page, {
    required bool hasNext,
  }) async {
    final posts = <Post>[];
    for (final floor in floors) {
      final detail = await _file(floor.file);
      final post = detail.posts.where((p) => p.pid == floor.pid).firstOrNull;
      if (post != null) posts.add(post);
    }
    final base = await _file(floors.first.file);
    return _copy(base, posts, page: page, hasNext: hasNext);
  }

  Future<ThreadDetail> _slice(List<MuseumFloor> floors, int page) {
    final start = (page - 1) * pageSize;
    if (page < 1 || start >= floors.length) throw const _Missing();
    return _assemble(
      floors.skip(start).take(pageSize).toList(),
      page,
      hasNext: floors.length > page * pageSize,
    );
  }

  /// 存下的最后一页就是最后一页,不管当时论坛上还有没有下一页。
  ThreadDetail _bounded(ThreadDetail detail, int page, List<Post> posts) =>
      _copy(detail, posts, page: page, hasNext: page < _count);

  Future<ThreadDetail> loadPage(
    int page,
    String? authorUid,
    bool refresh,
  ) async {
    final filter = authorUid != null && store[tid]?.scope == MuseumScope.all;
    if (await _manifest() case final manifest?) {
      return _slice(
        filter
            ? [
                for (final floor in manifest.posts)
                  if (floor.authorUid == authorUid) floor,
              ]
            : manifest.posts,
        page,
      );
    }
    if (filter) return _authorPage(page, authorUid);
    if (page < 1 || page > _count) throw const _Missing();
    final detail = await _saved(page);
    return _bounded(detail, page, detail.posts);
  }

  /// 「只看某人」在本地过滤,再按每页 30 楼分页。
  Future<ThreadDetail> _authorPage(int page, String authorUid) async {
    final wanted = <Post>[];
    ThreadDetail? first;
    for (var i = 1; i <= _count; i++) {
      final detail = await _saved(i);
      first ??= detail;
      wanted.addAll(detail.posts.where((post) => post.authorUid == authorUid));
      if (wanted.length > page * pageSize) break;
    }
    final start = (page - 1) * pageSize;
    if (first == null || start >= wanted.length) throw const _Missing();
    return _copy(
      first,
      wanted.skip(start).take(pageSize).toList(),
      page: page,
      hasNext: wanted.length > page * pageSize,
    );
  }

  Future<ThreadDetail> loadGoto(String url) async {
    final pid = int.tryParse(Uri.parse(url).queryParameters['pid'] ?? '');
    if (pid != null) {
      if (await _manifest() case final manifest?) {
        final index = manifest.posts.indexWhere((floor) => floor.pid == pid);
        if (index >= 0) return _slice(manifest.posts, index ~/ pageSize + 1);
      } else {
        for (var i = 1; i <= _count; i++) {
          final detail = await _saved(i);
          if (detail.posts.any((post) => post.pid == pid)) {
            return _bounded(detail, i, detail.posts);
          }
        }
      }
    }
    throw const _Missing();
  }

  static ThreadDetail _copy(
    ThreadDetail d,
    List<Post> posts, {
    required int page,
    required bool hasNext,
  }) => ThreadDetail(
    tid: d.tid,
    poll: page == 1 ? d.poll : null,
    fid: d.fid,
    forumName: d.forumName,
    title: d.title,
    posts: posts,
    viewCount: d.viewCount,
    replyCount: d.replyCount,
    favoriteCount: d.favoriteCount,
    page: PageInfo(current: page, hasNext: hasNext),
  );
}

class _Missing extends PageMessage {
  const _Missing() : super(PageMessageKind.message, '藏品里没有这一部分');
}
