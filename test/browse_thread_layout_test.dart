import 'package:chh_app/data/browse_thread_layout.dart';
import 'package:chh_app/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

ThreadSummary _thread(int tid, {bool sticky = false}) => ThreadSummary(
  tid: tid,
  title: '帖子$tid',
  author: '作者',
  replies: 0,
  views: 0,
  sticky: sticky,
);

void main() {
  test('a thread outside every date group opens its own section', () {
    // tid 2 carries a moderator's future time, so it has no date label.
    final labels = {2: null, 3: '今天', 4: '今天', 5: '昨天'};
    final layout = BrowseThreadLayout(
      [_thread(1, sticky: true), for (final tid in labels.keys) _thread(tid)],
      options: (collapsePinned: true, hasHeader: true, hasAction: true),
      sectionLabel: (thread) => labels[thread.tid],
    );
    expect(layout.pinned, 1);
    expect(layout.slots, [
      (index: -1, section: null),
      (index: 1, section: ''),
      (index: 1, section: null),
      (index: 2, section: '今天'),
      (index: 2, section: null),
      (index: 3, section: null),
      (index: 4, section: '昨天'),
      (index: 4, section: null),
    ]);
    // The sort control stays on the first section, above the undated card.
    expect(layout.firstSection, 1);
  });

  test('lists without date groups keep a single action section', () {
    final layout = BrowseThreadLayout(
      [_thread(1), _thread(2)],
      options: (collapsePinned: true, hasHeader: false, hasAction: true),
      sectionLabel: null,
    );
    expect(layout.slots, [
      (index: -2, section: ''),
      (index: 0, section: null),
      (index: 1, section: null),
    ]);
  });
}
