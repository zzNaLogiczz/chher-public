/// 藏品模式的帖子页:打开方式、展签凹槽、底部胶囊、只留复制的长按菜单。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:solar_icons/solar_icons.dart';

import '../design/display_text.dart';
import '../design/icons.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/thread_page_tokens.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../models/models.dart';
import '../models/poll.dart';
import '../museum/museum_marks.dart';
import '../museum/museum_models.dart';
import '../museum/museum_reader.dart';
import '../museum/museum_rules.dart';
import '../pages/thread_detail_page.dart';
import '../ui/feedback.dart';
import '../ui/press.dart';
import '../ui/reading_bar.dart';
import '../ui/sheet_scaffold.dart';
import 'chhers_loader.dart';
import 'museum_rows.dart';
import 'museum_share_sheet.dart';
import 'museum_sheets.dart';

/// 用存下的页打开帖子页;一页都没有时打开弹层。在线的话顺带核对一次。
/// [search]、[searchPid] 是馆内搜索点进来的:抽屉带着词打开,选中那一楼。
Future<void> openMuseumExhibit(
  BuildContext context,
  int tid, {
  String? search,
  int? searchPid,
}) async {
  final entry = museumStore[tid];
  if (entry == null) return;
  if (entry.pages == 0) return showMuseumSheet(context, tid);
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          _ExhibitRoute(tid: tid, search: search, searchPid: searchPid),
    ),
  );
}

/// 只在打开时建一次阅读器;补存换了清单,帖子页自己原地重读。
class _ExhibitRoute extends StatefulWidget {
  const _ExhibitRoute({required this.tid, this.search, this.searchPid});

  final int tid;
  final String? search;
  final int? searchPid;

  @override
  State<_ExhibitRoute> createState() => _ExhibitRouteState();
}

class _ExhibitRouteState extends State<_ExhibitRoute> {
  late final _reader = MuseumReader(
    store: museumStore,
    tid: widget.tid,
    dispatch: museumDispatch,
  );

  @override
  void initState() {
    super.initState();
    unawaited(museumStore.loadMarks(widget.tid));
    unawaited(museumDownloader.refreshExcerpt(widget.tid));
    unawaited(museumDownloader.check(widget.tid));
  }

  @override
  Widget build(BuildContext context) {
    final entry = museumStore[widget.tid];
    return ThreadDetailPage(
      tid: widget.tid,
      title: entry?.title ?? '',
      fid: entry?.fid,
      exhibit: true,
      loadPage: _reader.loadPage,
      loadGoto: _reader.loadGoto,
      initialSearch: widget.search,
      initialSearchPid: widget.searchPid,
    );
  }
}

/// 藏品页下面的帖子组件据此画屏蔽说明;普通帖子页没有它。
class MuseumExhibitScope extends InheritedWidget {
  const MuseumExhibitScope({
    super.key,
    required this.tid,
    required super.child,
  });

  final int tid;

  static MuseumExhibitScope? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MuseumExhibitScope>();

  @override
  bool updateShouldNotify(MuseumExhibitScope old) => tid != old.tid;
}

/// 入藏后才被屏蔽的楼:名字下面一行琥珀色说明。
class MuseumPostNote extends StatelessWidget {
  const MuseumPostNote({
    super.key,
    required this.tid,
    required this.pid,
    required this.opening,
  });

  final int tid, pid;
  final bool opening;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: museumStore,
    builder: (context, _) {
      final mark = museumStore.marksInMemory(tid)[pid];
      if (mark == null ||
          mark.atCapture ||
          mark.kind != MuseumMarkKind.suppressed) {
        return const SizedBox.shrink();
      }
      final t = AppTokens.of(context);
      final color = MuseumTokens.amber(t);
      final whole =
          opening && museumStore[tid]?.status.state == MuseumStatusState.banned;
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: _NoteLine(
          color: color,
          text: museumFloorNote(mark.reason, mark.foundAt, thread: whole),
        ),
      );
    },
  );
}

class _NoteLine extends StatelessWidget {
  const _NoteLine({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Icon(AppIcons.forbidden, size: 14, color: color),
      ),
      const SizedBox(width: 5),
      Expanded(
        child: Text(
          text,
          style: AppType.footnote.copyWith(height: 1.55, color: color),
        ),
      ),
    ],
  );
}

/// 入藏时就被屏蔽的楼:论坛的提示照样放着,说明原文没存下。
class MuseumCapturedNotice extends StatelessWidget {
  const MuseumCapturedNotice(this.notice, {super.key});

  final String notice;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: AppFaces.well(t, radius: 12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Text(
              notice,
              style: AppType.footnote.copyWith(color: t.text3),
            ),
          ),
        ),
        const SizedBox(height: 6),
        _NoteLine(color: t.text3, text: '入藏时就已被屏蔽，没能存下原文'),
      ],
    );
  }
}

/// 打不开的帖子递上馆藏里的那份。
class MuseumRescueCard extends StatelessWidget {
  const MuseumRescueCard({super.key, required this.tid});

  final int tid;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: museumStore,
    builder: (context, _) {
      final entry = museumStore[tid];
      if (entry == null || entry.pages == 0) return const SizedBox.shrink();
      final t = AppTokens.of(context);
      return DecoratedBox(
        decoration: AppFaces.sheet(t),
        child: Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  '馆藏里存着一份',
                  style: AppType.footnote.copyWith(
                    fontWeight: FontWeight.w600,
                    color: t.accent,
                  ),
                ),
              ),
              MuseumCompactRow(
                entry: entry,
                meta: Text(
                  '${museumNo(entry.no)} ${museumArchivedOn(entry.archivedAt)}'
                  ' · ${entry.floors} 楼 · ${entry.images} 张图',
                  style: AppType.caption.copyWith(
                    fontWeight: FontWeight.w400,
                    color: t.text3,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: PressScale(
                  onTap: () => openMuseumExhibit(context, tid),
                  semanticLabel: '打开藏品',
                  child: DecoratedBox(
                    decoration: AppFaces.satin(t, radius: 24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(
                        child: Text(
                          '打开藏品',
                          style: AppType.subhead.copyWith(
                            fontWeight: FontWeight.w600,
                            color: t.onAccent,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 「北窗 · 2026年12月6日发帖 · 桌面与外设」
String museumByline(MuseumEntry entry) => [
  entry.author,
  if (entry.postedAt case final at?) '${at.year}年${at.month}月${at.day}日发帖',
  if (entry.forumName case final name?) formatForumName(name),
].where((part) => part.isNotEmpty).join(' · ');

/// 存下的投票只能看。
ThreadPoll museumPoll(ThreadPoll poll) => ThreadPoll(
  tid: poll.tid,
  multiple: poll.multiple,
  maxChoices: poll.maxChoices,
  participantCount: poll.participantCount,
  deadline: poll.deadline,
  resultsAfterVote: poll.resultsAfterVote,
  alreadyVoted: poll.alreadyVoted,
  closed: poll.closed,
  ended: poll.ended,
  options: poll.options,
);

/// 标题下面的展签凹槽,点开是展签弹层。
class MuseumPlaque extends StatelessWidget {
  const MuseumPlaque({super.key, required this.tid});

  final int tid;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: museumStore,
    builder: (context, _) {
      final entry = museumStore[tid];
      if (entry == null) return const SizedBox.shrink();
      final t = AppTokens.of(context);
      return PressScale(
        key: const ValueKey('museum-plaque'),
        scale: AppPressScale.content,
        semanticLabel: '展签',
        onTap: () => showMuseumSheet(context, tid, inExhibit: true),
        child: DecoratedBox(
          decoration: AppFaces.well(t),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    MuseumNumber(entry.no, size: AppType.sizeFootnote),
                    const Spacer(),
                    Text(
                      '展签',
                      style: AppType.caption.copyWith(
                        fontWeight: FontWeight.w400,
                        color: t.text3,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(AppIcons.forward, size: 12, color: t.text3),
                  ],
                ),
                const SizedBox(height: 8),
                MuseumFacts(museumLabelRows(t, entry)),
                ?museumLabelNote(t, entry),
                if (entry.newReplies > 0 &&
                    entry.status.state != MuseumStatusState.gone)
                  _NewReplies(entry: entry),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 展签底部「论坛上多了 3 条回复」和「补存」。
class _NewReplies extends StatelessWidget {
  const _NewReplies({required this.entry});

  final MuseumEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Column(
      children: [
        const SizedBox(height: 10),
        ColoredBox(
          color: t.separator,
          child: const SizedBox(width: double.infinity, height: .5),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '论坛上多了 ${entry.newReplies} 条回复',
                style: AppType.footnote.copyWith(color: t.text2),
              ),
            ),
            if (entry.supplementing)
              const ChhersLoader(size: ChhersLoaderSize.list, delayed: false)
            else
              PressScale(
                semanticLabel: '补存',
                onTap: () => museumDownloader.supplement(entry.tid),
                child: DecoratedBox(
                  decoration: AppFaces.thumb(t, radius: 15),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 30),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          '补存',
                          style: AppType.footnote.copyWith(
                            fontWeight: FontWeight.w600,
                            color: t.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 长按楼层:只有复制。
Future<void> showMuseumPostMenu(
  BuildContext context,
  Post post, {
  required int tid,
  required int replies,
}) {
  final text = post.content
      .whereType<TextBlock>()
      .map((block) => block.text)
      .join('\n\n')
      .trim();
  final number = museumStore[tid]?.no;
  return showAppSheet<void>(
    context,
    builder: (context) => SheetScaffold(
      showClose: false,
      title: '${post.author} 的这一楼',
      contextLine: text.isEmpty ? null : text.replaceAll(RegExp(r'\s+'), ' '),
      trailing: number == null
          ? null
          : Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: MuseumNumber(number),
              ),
            ),
      body: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MuseumFloorShareRows(tid: tid, pid: post.pid, replies: replies),
            MuseumSheetRow(
              icon: SolarIconsOutline.copy,
              label: '复制文字',
              onTap: () async {
                if (text.isEmpty) {
                  AppToast.show(context, '没有可复制的文字');
                  return;
                }
                await Clipboard.setData(ClipboardData(text: text));
                if (!context.mounted) return;
                AppToast.show(context, '已复制');
                Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// 藏品页的底部胶囊:原帖 / 搜这件藏品 / 评论。几何和阅读工具栏一致。
class MuseumExhibitBar extends StatelessWidget {
  const MuseumExhibitBar({
    super.key,
    required this.gone,
    required this.onOriginal,
    required this.onSearch,
    required this.count,
    required this.inComments,
    required this.onShowComments,
    required this.onBackToTop,
  });

  /// 原帖已经没了。
  final bool gone;
  final VoidCallback onOriginal, onSearch, onShowComments, onBackToTop;
  final int? count;
  final bool inComments;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    const top = ThreadPageTokens.readingBarFadeHeight;
    final height = ReadingBar.heightFor(
      bottomPadding: bottom,
      threadStyle: true,
    );
    Widget cell(
      String label,
      VoidCallback? onTap,
      Widget child, {
      double inset = 10,
    }) => PressScale(
      onTap: onTap,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Center(widthFactor: 1, heightFactor: 1, child: child),
        ),
      ),
    );
    final small = AppType.footnote.copyWith(
      color: t.text2,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, top / height],
          colors: [t.bg.withValues(alpha: 0), t.bg],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          top,
          16,
          bottom + ThreadPageTokens.readingBarBottomPadding,
        ),
        child: DecoratedBox(
          key: const ValueKey('reading-float'),
          decoration: AppFaces.floating(t),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                Opacity(
                  opacity: gone ? .6 : 1,
                  child: cell(
                    '原帖',
                    gone ? null : onOriginal,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          gone
                              ? SolarIconsOutline.linkBroken
                              : SolarIconsOutline.link,
                          size: 20,
                          color: gone ? t.text3 : t.text2,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '原帖',
                          style: small.copyWith(
                            color: gone ? t.text3 : t.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: cell(
                    '在这件藏品里搜索',
                    onSearch,
                    Row(
                      children: [
                        Icon(AppIcons.search, size: 18, color: t.text3),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '在这件藏品里搜索…',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.subhead.copyWith(color: t.text3),
                          ),
                        ),
                      ],
                    ),
                    inset: 2,
                  ),
                ),
                cell(
                  inComments ? '回到顶部' : '查看评论',
                  inComments ? onBackToTop : onShowComments,
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        inComments ? AppIcons.up : AppIcons.comments,
                        size: 21,
                        color: t.text,
                      ),
                      if (!inComments && (count ?? 0) > 0) ...[
                        const SizedBox(width: 6),
                        Text('$count', style: small),
                      ],
                    ],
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
