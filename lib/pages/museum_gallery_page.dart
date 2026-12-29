/// 图集:一件藏品的正文图,按楼分组。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../design/icons.dart';
import '../design/museum_tokens.dart';
import '../design/surfaces.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../di.dart';
import '../models/models.dart';
import '../museum/museum_reader.dart';
import '../ui/chrome_button.dart';
import '../ui/nav_bar.dart';
import '../ui/press.dart';
import '../widgets/chhers_loader.dart';
import '../widgets/image_grid.dart';
import '../widgets/net_image.dart';

/// 返回值是「回到这一楼」点中的 pid。
Future<int?> openMuseumGallery(BuildContext context, int tid) => Navigator.of(
  context,
).push(MaterialPageRoute<int>(builder: (_) => MuseumGalleryPage(tid: tid)));

/// 一楼的正文图;引用里的、表情、头像都不算。
typedef MuseumGalleryFloor = ({
  int pid,
  int floor,
  String author,
  List<String> urls,
});

Future<List<MuseumGalleryFloor>> museumGalleryFloors(
  MuseumReader reader,
) async {
  final out = <MuseumGalleryFloor>[];
  for (var page = 1; ; page++) {
    final detail = await reader.loadPage(page, null, false);
    for (final post in detail.posts) {
      final urls = [
        for (final block in post.content)
          if (block is ImageBlock) block.url,
      ];
      if (urls.isEmpty) continue;
      out.add((
        pid: post.pid,
        floor: post.floorIsKnown ? post.floor : 0,
        author: post.author,
        urls: urls,
      ));
    }
    if (!detail.page.hasNext) return out;
  }
}

/// 图集里到底有没有图(引用里的不算):找到第一张就停。
Future<bool> museumHasGalleryImages(MuseumReader reader) async {
  for (var page = 1; ; page++) {
    final detail = await reader.loadPage(page, null, false);
    if (detail.posts.any((p) => p.content.any((b) => b is ImageBlock))) {
      return true;
    }
    if (!detail.page.hasNext) return false;
  }
}

class MuseumGalleryPage extends StatefulWidget {
  const MuseumGalleryPage({super.key, required this.tid});

  final int tid;

  @override
  State<MuseumGalleryPage> createState() => _MuseumGalleryPageState();
}

/// 列表里的一项:组头,或一排三张。
typedef _Row = ({MuseumGalleryFloor floor, int offset, int start, bool header});

class _MuseumGalleryPageState extends State<MuseumGalleryPage> {
  final _scroll = ValueNotifier<double>(0);
  List<_Row>? _rows;
  var _urls = <String>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var floors = const <MuseumGalleryFloor>[];
    try {
      floors = await museumGalleryFloors(
        MuseumReader(
          store: museumStore,
          tid: widget.tid,
          dispatch: museumDispatch,
        ),
      );
    } catch (_) {
      // 页面读坏了:图集空着,正文页自己会说。
    }
    if (!mounted) return;
    final rows = <_Row>[];
    final urls = <String>[];
    for (final floor in floors) {
      final offset = urls.length;
      rows.add((floor: floor, offset: offset, start: 0, header: true));
      for (var i = 0; i < floor.urls.length; i += 3) {
        rows.add((floor: floor, offset: offset, start: i, header: false));
      }
      urls.addAll(floor.urls);
    }
    setState(() {
      _rows = rows;
      _urls = urls;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _open(int index, MuseumGalleryFloor Function(int) floorAt) {
    var current = index;
    unawaited(
      openImageViewer(
        context,
        urls: _urls,
        initialIndex: index,
        onPageChanged: (i) => current = i,
        actionLabel: '回到这一楼',
        onAction: (i) => Navigator.of(context).pop(floorAt(current).pid),
      ),
    );
  }

  MuseumGalleryFloor _floorAt(int index) {
    var at = 0;
    for (final row in _rows!) {
      if (!row.header) continue;
      at = row.offset;
      if (index < at + row.floor.urls.length) return row.floor;
    }
    return _rows!.last.floor;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final rows = _rows;
    return Scaffold(
      backgroundColor: t.bg,
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              _scroll.value = notification.metrics.pixels;
              return false;
            },
            child: ListView.builder(
              padding: EdgeInsets.only(
                top: top + NavOverlay.barHeight,
                bottom: MediaQuery.paddingOf(context).bottom + 24,
              ),
              itemCount: rows == null ? 2 : rows.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) return _header(t);
                if (rows == null) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 80),
                    child: Center(child: ChhersLoader()),
                  );
                }
                final row = rows[index - 1];
                if (row.header) return _floorHeader(t, row.floor);
                return _tiles(t, row);
              },
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: NavOverlay(
              leading: ChromeButton(
                icon: AppIcons.back,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              inlineTitle: '图集',
              scrollOffset: _scroll,
              collapseAt: 48,
              background: t.bg,
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(AppTokens t) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('图集', style: MuseumTokens.listTitle.copyWith(color: t.text)),
        if (_rows != null) ...[
          const SizedBox(height: 4),
          Text(
            '${museumStore[widget.tid]?.title ?? ''} · ${_urls.length} 张',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.footnote.copyWith(color: t.text3),
          ),
        ],
      ],
    ),
  );

  Widget _floorHeader(AppTokens t, MuseumGalleryFloor floor) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 22, 28, 10),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: floor.floor == 1
                ? '主楼'
                : floor.floor > 0
                ? '#${floor.floor}'
                : '回复',
            style: AppType.subhead.copyWith(
              color: t.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(
            text: '  ${floor.author} · ${floor.urls.length} 张',
            style: AppType.footnote.copyWith(color: t.text3),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );

  Widget _tiles(AppTokens t, _Row row) {
    final count = row.floor.urls.length;
    final first = row.start == 0, last = row.start + 3 >= count;
    final width = MediaQuery.sizeOf(context).width;
    // 左右 12、卡片内边距 6、两道 4 的缝。
    final cell = (width - 24 - 12 - 8) / 3;
    // 只按宽限解码,横图要多给一点。
    final decode = (cell * MediaQuery.devicePixelRatioOf(context) * 1.5)
        .round();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: DecoratedBox(
        decoration: AppFaces.sheetSlice(t, first: first, last: last),
        child: Padding(
          padding: EdgeInsets.fromLTRB(6, first ? 6 : 4, 6, last ? 6 : 0),
          child: Row(
            children: [
              for (var column = 0; column < 3; column++) ...[
                if (column > 0) const SizedBox(width: 4),
                if (row.start + column < count)
                  _tile(
                    row,
                    row.start + column,
                    cell,
                    decode,
                    _corners(column, first: first, last: last),
                  )
                else
                  SizedBox(width: cell),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static BorderRadius _corners(
    int column, {
    required bool first,
    required bool last,
  }) {
    Radius at(bool corner) =>
        corner ? MuseumTokens.tileCornerRadius : MuseumTokens.tileRadius;
    return BorderRadius.only(
      topLeft: at(first && column == 0),
      topRight: at(first && column == 2),
      bottomLeft: at(last && column == 0),
      bottomRight: at(last && column == 2),
    );
  }

  Widget _tile(_Row row, int i, double cell, int decode, BorderRadius corners) {
    final index = row.offset + i;
    return PressScale(
      key: ValueKey('museum-tile-$index'),
      scale: AppPressScale.content,
      semanticLabel: '查看第 ${index + 1} 张图片',
      onTap: () => _open(index, _floorAt),
      child: ClipRRect(
        borderRadius: corners,
        // 图没到或读不出来时格子也要占住。
        child: SizedBox.square(
          dimension: cell,
          child: NetImage(
            url: row.floor.urls[i],
            width: cell,
            height: cell,
            decodeWidth: decode,
            dimInDark: true,
          ),
        ),
      ),
    );
  }
}
