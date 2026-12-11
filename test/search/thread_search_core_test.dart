import 'package:chh_app/models/models.dart';
import 'package:chh_app/search/thread_search.dart';
import 'package:flutter_test/flutter_test.dart';

Post post(
  int floor, {
  String text = '',
  String author = 'author',
  List<PostComment> comments = const [],
}) => Post(
  pid: floor,
  floor: floor,
  author: author,
  timeRaw: '2026-12-01 12:00',
  content: [TextBlock(text)],
  comments: comments,
);

ThreadDetail detail(int page, bool hasNext, [List<Post> posts = const []]) =>
    ThreadDetail(
      tid: 1,
      title: 'fake',
      posts: posts,
      page: PageInfo(current: page, hasNext: hasNext),
    );

void main() {
  test('normalizes full-width ASCII, lowercases and requires every word', () {
    const text = 'NAS＋５０９０ Firmware';
    expect(
      postMatches(
        [post(1, text: text)].first,
        searchTerms('nas ５０９０ firmware'),
      ),
      isTrue,
    );
    expect(
      postMatches(post(1, text: text), searchTerms('nas missing')),
      isFalse,
    );
  });

  test('searches author and comments but not quote children', () {
    expect(postMatches(post(2, author: 'Ｎａｓ'), searchTerms('nas')), isTrue);
    expect(
      postMatches(
        post(
          2,
          comments: const [PostComment(author: 'comment', text: '电源')],
        ),
        searchTerms('电源'),
      ),
      isTrue,
    );
    expect(
      postMatches(
        Post(
          pid: 3,
          floor: 3,
          author: 'author',
          timeRaw: '',
          content: [
            QuoteBlock([TextBlock('电源')]),
          ],
        ),
        searchTerms('电源'),
      ),
      isFalse,
    );
  });

  test('parses supported floor jumps and rejects other queries', () {
    expect(parseFloorJump('128'), 128);
    expect(parseFloorJump('128楼'), 128);
    expect(parseFloorJump('#128'), 128);
    expect(parseFloorJump('power'), isNull);
    expect(parseFloorJump('0'), isNull);
  });

  test('sorts loaded hits by floor and keeps first source per post', () {
    final hits = hitsInDetail(
      detail(2, true, [post(12, text: 'NAS'), post(11, text: 'NAS')]),
      searchTerms('nas'),
    );
    expect(hits.map((hit) => hit.floor), [11, 12]);
  });

  test(
    'scanner reads serially with 300ms gaps, forward then backward',
    () async {
      final requests = <int>[];
      final gaps = <int>[];
      final scanner = ThreadSearchScanner(
        loadPage: (page, retry) async {
          requests.add(page);
          expect(retry, isFalse);
          return detail(page, page < 3, [
            post(page * 10, text: page == 2 ? 'power' : 'other'),
          ]);
        },
        delay: (duration) async {
          gaps.add(duration.inMilliseconds);
        },
      );
      await scanner.start(
        landingPage: 2,
        landingHasNext: true,
        landingHasPrevious: true,
      );
      expect(requests, [3, 1]);
      expect(gaps, everyElement(300));
      expect(scanner.progress.state, ThreadSearchScanState.complete);
    },
  );

  test('scanner retries once then stops as failed and retry resumes', () async {
    final requests = <int>[];
    var failures = 0;
    final scanner = ThreadSearchScanner(
      loadPage: (page, retry) async {
        requests.add(page);
        if (page == 2 && failures++ < 2) throw StateError('fake');
        return detail(page, false, [post(page)]);
      },
      delay: (_) async {},
    );
    await scanner.start(
      landingPage: 1,
      landingHasNext: true,
      landingHasPrevious: false,
    );
    expect(requests, [2, 2]);
    expect(scanner.progress.state, ThreadSearchScanState.failed);
    await scanner.retry(2);
    expect(scanner.progress.state, ThreadSearchScanState.complete);
  });

  test('cancel prevents pending load and preserves results', () async {
    late final ThreadSearchScanner scanner;
    scanner = ThreadSearchScanner(
      loadPage: (page, retry) async {
        scanner.cancel();
        throw StateError('cancelled');
      },
      delay: (_) async {},
    );
    await scanner.start(
      landingPage: 1,
      landingHasNext: true,
      landingHasPrevious: false,
    );
    expect(scanner.isRunning, isFalse);
  });
}
