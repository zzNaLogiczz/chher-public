/// 通用分页列表:把「首屏加载 / 下拉刷新 / 滚动追加 / 状态分流」收口到一处
///
/// 站点是真分页不是无限流,所以按页取;越界页码会被静默回落到第 1 页,
/// 因此是否还有下一页一律以响应里的 PageInfo 为准,不自己推算。
library;

import 'package:flutter/material.dart';
import '../data/user_block_index.dart';
import '../ui/app_button.dart';
import '../ui/grouped.dart';
import '../ui/plain_rows.dart';

import '../design/tokens.dart';
import '../models/models.dart';
import 'browse_controls.dart';
import 'chhers_loading_transition.dart';
import 'chhers_refresh_indicator.dart';
import 'state_view.dart';
import '../design/list_end_tokens.dart';
import 'password_sheet.dart';

/// 加载一页。实现方负责把各自的响应类型适配成 `Paged<T>`。
typedef PageLoader<T> = Future<Paged<T>> Function(int page, {bool refresh});

class PagedList<T> extends StatefulWidget {
  final PageLoader<T> loader;

  /// 单项渲染。连续项之间的分隔与圆角面由 [groupBuilder] 决定。
  final Widget Function(BuildContext context, T item) itemBuilder;

  /// Legacy whole-group wrapper. It cannot virtualize arbitrary layouts.
  /// Prefer decorating individual items in itemBuilder for long lists.
  final Widget Function(BuildContext context, List<Widget> rows)? groupBuilder;

  /// 列表顶部附加内容,例如门户头图或筛选条
  final Widget? header;
  final String emptyMessage;
  final Future<bool> Function(int fid)? onPassword;
  final EdgeInsetsGeometry padding;
  final double Function(T lastItem)? precedingBottomPadding;

  const PagedList({
    super.key,
    required this.loader,
    required this.itemBuilder,
    this.groupBuilder,
    this.header,
    this.emptyMessage = '这里还没有内容',
    this.onPassword,
    this.precedingBottomPadding,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<PagedList<T>> createState() => PagedListState<T>();
}

class PagedListState<T> extends State<PagedList<T>> {
  final _items = <T>[];

  int _page = 1;
  bool _hasNext = false;
  bool _loading = false;
  Object? _error;
  int? _failedPage;
  bool _firstLoadDone = false;
  bool _unlocking = false;

  Future<void> _unlock(PageMessage message) async {
    final fid = message.fid;
    if (_unlocking || fid == null) return;
    _unlocking = true;
    try {
      final success =
          await (widget.onPassword?.call(fid) ??
              showForumPasswordUnlock(context, fid));
      if (mounted && success) await refresh();
    } finally {
      _unlocking = false;
    }
  }

  void _blocksChanged() {
    if (mounted) setState(() {});
  }

  List<T> get _visibleItems => _items
      .where(
        (item) =>
            item is! ThreadSummary || !userBlockIndex.isBlocked(item.authorUid),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    userBlockIndex.addListener(_blocksChanged);
    _load(1);
  }

  /// 取某一页。page == 1 视为重置,其余为追加。
  @override
  void dispose() {
    userBlockIndex.removeListener(_blocksChanged);
    super.dispose();
  }

  Future<void> _load(int page, {bool refresh = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      if (page == 1) _error = null;
    });

    try {
      final result = await widget.loader(page, refresh: refresh);
      if (!mounted) return;
      setState(() {
        if (page > 1 && (result.page.current != page || result.items.isEmpty)) {
          _hasNext = false;
          return;
        }
        if (page == 1) {
          _items.clear();
        }
        _items.addAll(result.items);
        // 当前页以响应为准:请求第 5 页可能被站点回落到第 1 页
        _page = result.page.current;
        _hasNext = result.page.hasNext;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _failedPage = page;
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _firstLoadDone = true;
        });
      }
    }
  }

  Future<void> refresh() => _load(1, refresh: true);

  @override
  Widget build(BuildContext context) {
    final items = _visibleItems;
    final err = _error;
    final headerCount = widget.header == null ? 0 : 1;
    final rowCount = widget.groupBuilder == null ? items.length : 1;
    Widget buildList({Widget? indicator}) => ListView.builder(
      primary: true,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: widget.padding.add(
        EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      ),
      itemCount:
          headerCount + (indicator != null || items.isEmpty ? 1 : rowCount + 1),
      itemBuilder: (context, rawIndex) {
        if (headerCount == 1 && rawIndex == 0) return widget.header!;
        if (indicator != null) {
          return SizedBox(height: 320, child: Center(child: indicator));
        }
        final index = rawIndex - headerCount;
        if (items.isEmpty) {
          Widget state;
          if (err is PageMessage) {
            state = StateView.forMessage(
              err,
              onPassword: () => _unlock(err),
              onLogin: () async {
                await Navigator.of(context).pushNamed('/login');
                if (mounted) await refresh();
              },
            );
          } else if (err != null) {
            state = StateView.error(err, onRetry: refresh);
          } else {
            state = _items.isNotEmpty
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('已隐藏黑名单用户的帖子'),
                      if (_hasNext)
                        AppButton(
                          label: '继续加载',
                          variant: AppButtonVariant.plain,
                          onPressed: _loading ? null : () => _load(_page + 1),
                        ),
                    ],
                  )
                : StateView.empty(message: widget.emptyMessage);
          }
          return SizedBox(height: 320, child: state);
        }
        if (index < rowCount) {
          final group = widget.groupBuilder;
          if (group != null) {
            return group(
              context,
              items.map((e) => widget.itemBuilder(context, e)).toList(),
            );
          }
          return GroupedSlice(
            first: index == 0,
            last: index == rowCount - 1,
            child: PlainRowScope(
              inset: AppSpace.groupedRowInset,
              child: widget.itemBuilder(context, items[index]),
            ),
          );
        }
        if (err != null) {
          return Padding(
            padding: EdgeInsets.only(
              top: ListEndTokens.markerPadding(
                widget.precedingBottomPadding?.call(items.last) ?? 0,
              ),
              bottom: ListEndTokens.markerGap,
            ),
            child: Center(
              child: AppButton(
                label: '加载失败，重试',
                variant: AppButtonVariant.plain,
                onPressed: () => _load(_failedPage ?? _page + 1, refresh: true),
              ),
            ),
          );
        }
        return ListFooter(
          loading: _loading,
          exhausted: !_hasNext,
          precedingBottomPadding:
              widget.precedingBottomPadding?.call(items.last) ?? 0,
        );
      },
    );
    return ChhersRefreshIndicator(
      onRefresh: refresh,
      child: BrowsePaginationObserver(
        enabled: !_loading && _hasNext && _error == null,
        threshold: 320,
        onLoadMore: () => _load(_page + 1),
        child: ChhersLoadingTransition(
          placeholderBuilder: (indicator) => buildList(indicator: indicator),
          child: _firstLoadDone || items.isNotEmpty ? buildList() : null,
        ),
      ),
    );
  }
}
