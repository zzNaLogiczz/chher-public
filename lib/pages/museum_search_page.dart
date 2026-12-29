/// 馆内搜索和展厅内搜索。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../design/icons.dart';
import '../design/motion.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../museum/museum_search.dart';
import '../search/thread_search_highlight.dart';
import '../ui/press.dart';
import '../widgets/museum_cover.dart';
import '../widgets/museum_marked_text.dart';
import '../widgets/museum_exhibit.dart';
import '../widgets/museum_rows.dart';
import '../widgets/museum_status.dart';

/// 每件先给几条;「还有 N 处」一次放出几条。
const _initialHits = 2, _moreHits = 10;

/// 首页顶上的凹槽,点了进搜索页。
class MuseumSearchEntry extends StatelessWidget {
  const MuseumSearchEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: PressScale(
        semanticLabel: '搜索馆藏',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const MuseumSearchPage()),
        ),
        child: DecoratedBox(
          decoration: AppFaces.well(t, radius: 21),
          child: SizedBox(
            height: 42,
            child: Row(
              children: [
                const SizedBox(width: 14),
                Icon(AppIcons.search, size: 18, color: t.text3),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '搜索馆藏：标题、正文、作者',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.subhead.copyWith(color: t.text3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MuseumSearchPage extends StatefulWidget {
  const MuseumSearchPage({super.key, this.hallId});

  final String? hallId;

  @override
  State<MuseumSearchPage> createState() => _MuseumSearchPageState();
}

class _MuseumSearchPageState extends State<MuseumSearchPage> {
  final _text = TextEditingController();
  late final _search = MuseumSearch(
    store: museumStore,
    dispatch: museumDispatch,
    hallId: widget.hallId,
  );
  Timer? _debounce;

  /// 每件展开到第几条。
  final _shown = <int, int>{};
  var _query = '';

  void _changed(String value) {
    _debounce?.cancel();
    _debounce = Timer(AppMotion.searchDebounce, () {
      final query = value.trim();
      if (query == _query) return;
      _query = query;
      _shown.clear();
      unawaited(_search.search(query));
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _field(t),
            Expanded(
              child: ListenableBuilder(
                listenable: _search,
                builder: (context, _) => _results(t),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(AppTokens t) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
    child: Row(
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: AppFaces.well(t, radius: 21),
            child: SizedBox(
              height: 42,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(AppIcons.search, size: 18, color: t.text3),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _text,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: _changed,
                      style: AppType.subhead.copyWith(color: t.text),
                      // 凹槽就是边框,主题给输入框的描边和底色都关掉。
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: '搜索馆藏：标题、正文、作者',
                        hintStyle: AppType.subhead.copyWith(color: t.text3),
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: _text,
                    builder: (context, value, _) => value.text.isEmpty
                        ? const SizedBox(width: 12)
                        : PressScale(
                            semanticLabel: '清除',
                            onTap: () {
                              _text.clear();
                              _changed('');
                            },
                            child: SizedBox.square(
                              dimension: 42,
                              child: Icon(
                                AppIcons.dismiss,
                                size: 16,
                                color: t.text3,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        PressScale(
          semanticLabel: '取消',
          onTap: () => Navigator.of(context).maybePop(),
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Center(
                child: Text(
                  '取消',
                  style: AppType.subhead.copyWith(color: t.text),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _results(AppTokens t) {
    if (_search.terms.isEmpty) return const SizedBox.shrink();
    final results = [
      for (final result in _search.results)
        if (museumStore[result.tid] != null) result,
    ];
    final highlight = SearchHighlight(terms: _search.terms);
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      itemCount: results.length + 1,
      itemBuilder: (context, index) => index == 0
          ? _summary(t, results.length)
          : _card(t, results[index - 1], highlight),
    );
  }

  Widget _summary(AppTokens t, int count) {
    final progress = _search.running
        ? '已搜 ${_search.scanned} / ${_search.total} 件'
        : '已搜完 ${_search.total} 件';
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '找到 ${_search.hitCount} 处',
              style: AppType.subhead.copyWith(
                color: t.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            '$count 件藏品 · $progress',
            style: AppType.footnote.copyWith(
              color: t.text3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(
    AppTokens t,
    MuseumSearchResult result,
    SearchHighlight highlight,
  ) {
    final entry = museumStore[result.tid]!;
    final shown = _shown[result.tid] ?? _initialHits;
    final rest = result.hits.length - shown;
    return Padding(
      key: ValueKey('museum-result-${result.tid}'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: DecoratedBox(
        decoration: AppFaces.sheet(t),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _head(t, entry, highlight),
            if (result.hits.isNotEmpty) museumHairline(t),
            for (final hit in result.hits.take(shown))
              _hit(t, entry, hit, highlight),
            if (rest > 0)
              PressHighlight(
                semanticLabel: '还有 $rest 处',
                onTap: () =>
                    setState(() => _shown[result.tid] = shown + _moreHits),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Text(
                          '还有 $rest 处',
                          style: AppType.footnote.copyWith(color: t.text2),
                        ),
                        const SizedBox(width: 3),
                        Icon(AppIcons.down, size: 12, color: t.text2),
                      ],
                    ),
                  ),
                ),
              )
            else if (result.hits.isNotEmpty)
              const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  /// 走之前先放掉焦点,返回时键盘才不会自己弹回来盖住结果。
  void _open(int tid, {String? search, int? searchPid}) {
    FocusManager.instance.primaryFocus?.unfocus();
    openMuseumExhibit(context, tid, search: search, searchPid: searchPid);
  }

  TextSpan _marked(
    AppTokens t,
    String text,
    TextStyle style,
    SearchHighlight highlight,
  ) => highlightedTextSpan(
    text,
    style,
    highlight,
    highlightStyle: style.copyWith(
      color: t.accent,
      backgroundColor: t.accent.withValues(alpha: .14),
    ),
  );

  Widget _head(AppTokens t, MuseumEntry entry, SearchHighlight highlight) {
    final state = museumListState(t, entry);
    final meta = AppType.caption.copyWith(
      fontWeight: FontWeight.w400,
      color: t.text3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return PressHighlight(
      semanticLabel: entry.title,
      onTap: () => _open(entry.tid),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MuseumMarkedText(
                    _marked(
                      t,
                      entry.title,
                      AppType.subhead.copyWith(
                        color: t.text,
                        fontWeight: FontWeight.w600,
                      ),
                      highlight,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text:
                              '${museumNo(entry.no)} '
                              '${museumStore.hallName(entry.hallId)}',
                        ),
                        if (state != null)
                          TextSpan(
                            text: ' · ${state.text}',
                            style: TextStyle(color: state.color),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: meta,
                  ),
                ],
              ),
            ),
            if (entry.cover != null) ...[
              const SizedBox(width: 10),
              MuseumCover(
                entry: entry,
                width: 40,
                height: 40,
                radius: MuseumTokens.searchCoverRadius,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _hit(
    AppTokens t,
    MuseumEntry entry,
    MuseumSearchHit hit,
    SearchHighlight highlight,
  ) {
    final floor = hit.floor == 1
        ? '主楼'
        : hit.floor > 0
        ? '#${hit.floor}'
        : '回复';
    final meta = AppType.caption.copyWith(
      fontWeight: FontWeight.w400,
      color: t.text3,
    );
    return PressHighlight(
      key: ValueKey('museum-hit-${entry.tid}-${hit.pid}'),
      semanticLabel: '$floor ${hit.author}',
      onTap: () => _open(entry.tid, search: _query, searchPid: hit.pid),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MuseumMarkedText(
              TextSpan(
                style: meta,
                children: [
                  TextSpan(
                    text: floor,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (hit.comment) const TextSpan(text: ' 点评'),
                  const TextSpan(text: ' · '),
                  _marked(t, hit.author, meta, highlight),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 3),
            MuseumMarkedText(
              _marked(
                t,
                hit.preview,
                AppType.subhead.copyWith(color: t.text, height: 1.6),
                highlight,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
