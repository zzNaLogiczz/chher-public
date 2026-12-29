/// 每件藏品抽出来的文字(text.json.gz),馆内搜索只读它。
library;

import '../models/models.dart';
import '../parser/background_parser.dart';
import '../search/thread_search.dart';
import 'museum_models.dart';
import 'museum_reader.dart';
import 'museum_store.dart';

const museumTextVersion = 1;

/// 存下的内容换过(多下了页、补存过)就得重抽。
String museumTextStamp(MuseumEntry entry) =>
    '$museumTextVersion.${entry.revision}.${entry.pages}';

/// 一楼的文字:正文不含引用,点评是「作者 + 文字」。
Map<String, Object?> museumTextOf(Post post) => {
  'pid': post.pid,
  'floor': post.floorIsKnown ? post.floor : 0,
  'author': post.author,
  'text': searchablePostText(post) ?? '',
  if (post.comments.isNotEmpty)
    'comments': [
      for (final comment in post.comments) [comment.author, comment.text],
    ],
};

/// 还原成帖内搜索认得的楼,匹配规则只有那一套。
Post museumTextPost(Map<Object?, Object?> json) {
  final floor = json['floor'] as int;
  final text = json['text'] as String;
  return Post(
    pid: json['pid'] as int,
    floor: floor,
    floorIsKnown: floor > 0,
    author: json['author'] as String,
    timeRaw: '',
    content: [if (text.isNotEmpty) TextBlock(text)],
    comments: [
      for (final comment in json['comments'] as List? ?? const [])
        PostComment(
          author: (comment as List)[0] as String,
          text: comment[1] as String,
        ),
    ],
  );
}

/// 把存下的楼抽一遍字写进 text.json.gz。
Future<void> buildMuseumText(
  MuseumStore store,
  MuseumEntry entry,
  ParserDispatch dispatch,
) async {
  if (entry.pages == 0 || store[entry.tid] != entry) return;
  final stamp = museumTextStamp(entry);
  final reader = MuseumReader(store: store, tid: entry.tid, dispatch: dispatch);
  final posts = <Map<String, Object?>>[];
  for (var page = 1; ; page++) {
    final detail = await reader.loadPage(page, null, false);
    posts.addAll(detail.posts.map(museumTextOf));
    if (!detail.page.hasNext) break;
  }
  await store.writeText(entry, {'stamp': stamp, 'posts': posts});
}
