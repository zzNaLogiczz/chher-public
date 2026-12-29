/// 长图:用帖子页的组件在屏幕外一块一块排版、截下来,在后台拼成 JPEG。
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../design/display_text.dart';
import '../design/museum_tokens.dart';
import '../design/reading.dart';
import '../design/tokens.dart';
import '../di.dart';
import '../core/app_log.dart';
import '../data/thread_conversation_index.dart';
import '../models/models.dart';
import '../museum/museum_export_data.dart';
import '../museum/museum_jpeg.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';
import '../museum/museum_web.dart' show museumExportDate;
import 'cached_net_image.dart';
import 'museum_exhibit.dart';
import 'post_card.dart';
import 'print_scope.dart';

const museumImageWidth = 360.0;

/// 长图永远只有一张:平时两倍像素,太高了往下降,降到一倍半还装不下就不出。
const _maxRatio = 2.0, _minRatio = 1.5;
const _quality = 80;

/// 单次截图最高这么多像素,再高分几截。
const _sliceRows = 1024;

/// 一帧里量这么多块。
const _batch = 6;

/// 测试里调小,不用真造几万像素高的内容。
@visibleForTesting
int museumImageMaxRows = museumJpegMaxHeight;

/// 放不下时界面上的两句话。
const museumImageTooLongText = '太长了，一张图放不下，可以用网页或挑几楼';
const museumFloorTooLongText = '太长，放不下';

/// 一张长图里放哪些楼。
sealed class MuseumImageScope {
  const MuseumImageScope();
}

class MuseumOpeningScope extends MuseumImageScope {
  const MuseumOpeningScope();
}

class MuseumAuthorScope extends MuseumImageScope {
  const MuseumAuthorScope();
}

class MuseumThreadScope extends MuseumImageScope {
  const MuseumThreadScope();
}

class MuseumPickedScope extends MuseumImageScope {
  const MuseumPickedScope(this.pids);
  final Set<int> pids;
}

/// 一楼连同楼里的回复。
class MuseumFloorScope extends MuseumImageScope {
  const MuseumFloorScope(this.pid);
  final int pid;
}

/// [pid] 这一楼下面的全部回复,按原顺序。
List<Post> museumRepliesOf(
  List<Post> posts,
  ThreadConversationIndex index,
  int pid,
) {
  final ids = {pid};
  final out = <Post>[];
  for (final post in posts) {
    final target = index.directTargetFor(post.pid);
    if (post.pid != pid && target != null && ids.contains(target.pid)) {
      ids.add(post.pid);
      out.add(post);
    }
  }
  return out;
}

/// 长图里的一楼。
class MuseumImageFloor {
  const MuseumImageFloor(this.post, {this.nested = false, this.replyTo});
  final Post post;
  final bool nested;
  final String? replyTo;
}

List<MuseumImageFloor> museumImageFloors(
  MuseumEntry entry,
  List<Post> posts,
  MuseumImageScope scope,
) {
  final index = ThreadConversationIndex.build(tid: entry.tid, posts: posts);
  List<MuseumImageFloor> branch(Post root) => [
    MuseumImageFloor(root),
    for (final reply in museumRepliesOf(posts, index, root.pid))
      MuseumImageFloor(
        reply,
        nested: true,
        replyTo:
            index.postsByPid[index.directTargetFor(reply.pid)?.pid]?.author,
      ),
  ];
  final opening = posts.where(postIsOpening).firstOrNull;
  switch (scope) {
    case MuseumOpeningScope():
      return [if (opening != null) MuseumImageFloor(opening)];
    case MuseumAuthorScope():
      return [
        for (final post in posts)
          if (postIsOpening(post) ||
              (post.authorUid != null && post.authorUid == entry.authorUid))
            MuseumImageFloor(post),
      ];
    case MuseumThreadScope():
      final out = <MuseumImageFloor>[];
      final seen = <int>{};
      for (final post in [
        ?opening,
        ...index.roots.where((p) => !postIsOpening(p)),
      ]) {
        if (!seen.add(post.pid)) continue;
        if (postIsOpening(post)) {
          out.add(MuseumImageFloor(post));
          continue;
        }
        for (final floor in branch(post)) {
          if (floor.post.pid == post.pid || seen.add(floor.post.pid)) {
            out.add(floor);
          }
        }
      }
      // 回复链接不上任何根楼的,排在最后,不能漏。
      for (final post in posts) {
        if (seen.add(post.pid)) out.add(MuseumImageFloor(post));
      }
      return out;
    case MuseumPickedScope(:final pids):
      return [
        for (final post in posts)
          if (pids.contains(post.pid)) MuseumImageFloor(post),
      ];
    case MuseumFloorScope(:final pid):
      final root = index.postsByPid[pid];
      return root == null ? const [] : branch(root);
  }
}

String _clock(DateTime at) =>
    '${at.month}月${at.day}日 ${'${at.hour}'.padLeft(2, '0')}:'
    '${'${at.minute}'.padLeft(2, '0')}';

/// 出处里说明这张图里是什么的那一行。
String museumScopeLine(MuseumImageScope scope, List<MuseumImageFloor> floors) {
  if (floors.isEmpty) return '';
  final first = floors.first.post;
  switch (scope) {
    case MuseumOpeningScope():
      final extra = [
        if (!(first.rating?.isEmpty ?? true)) '评分',
        if (first.comments.isNotEmpty) '点评',
      ];
      return extra.isEmpty ? '主楼' : '主楼 · 含${extra.join('和')}';
    case MuseumAuthorScope():
      return '楼主的楼 · ${floors.length} 楼';
    case MuseumThreadScope():
      return '整帖 · ${floors.length} 楼';
    case MuseumPickedScope():
      return '挑选的 ${floors.length} 楼';
    case MuseumFloorScope():
      final time = first.time == null ? first.timeRaw : _clock(first.time!);
      final replies = floors.length - 1;
      return [
        first.author,
        time,
        if (replies > 0) '含 $replies 条回复',
      ].where((s) => s.isNotEmpty).join(' · ');
  }
}

/// 不带协议和 www 的原帖地址。
String museumSourceUrl(int tid) => 'chiphell.com/thread-$tid-1-1.html';

class _Header extends StatelessWidget {
  const _Header(this.entry);
  final MuseumEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatForumName(entry.forumName ?? ''),
            style: MuseumTokens.printForum.copyWith(color: t.text3),
          ),
          const SizedBox(height: 4),
          Text(
            normalizeDisplayText(entry.title),
            style: MuseumTokens.printTitle.copyWith(color: t.text),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer(this.entry, this.line);
  final MuseumEntry entry;
  final String line;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final source = MuseumTokens.printSource.copyWith(color: t.text3);
    final posted = entry.postedAt;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: t.separator, width: .5)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Chhers 馆藏  '),
                    TextSpan(
                      text: museumNo(entry.no),
                      style: TextStyle(color: t.text3),
                    ),
                  ],
                ),
                style: MuseumTokens.printBrand.copyWith(color: t.text2),
              ),
              Text(line, style: source),
              Text('原帖 ${museumSourceUrl(entry.tid)}', style: source),
              Text(
                [
                  if (posted != null) '${museumExportDate(posted)} 发帖',
                  '${museumExportDate(entry.archivedAt)} 入藏',
                ].join(' · '),
                style: source,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一楼拆成头、每块内容、尾,一帧排一块。
List<Widget> _pieces(MuseumEntry entry, MuseumImageFloor floor, Widget? poll) {
  final post = floor.post;
  final opening = postIsOpening(post);
  final author = post.authorUid != null && post.authorUid == entry.authorUid;
  final hide = floor.nested;
  final blocks = post.lock != null ? const <ContentBlock>[] : post.content;
  final images = [
    for (final block in blocks)
      if (block is ImageBlock) block.url,
  ];
  var image = 0;
  var first = true;
  final out = <Widget>[
    PostCard.header(
      post: post,
      isOpening: opening,
      isAuthor: author,
      nested: floor.nested,
      replyToAuthor: floor.replyTo,
    ),
  ];
  for (final (i, block) in blocks.indexed) {
    if (hide && block is QuoteBlock && !block.isNotice) continue;
    out.add(
      PostCard.block(
        post: post,
        isOpening: opening,
        isAuthor: author,
        nested: floor.nested,
        replyToAuthor: first ? floor.replyTo : null,
        contentBlock: block,
        contentIndex: i,
        gallery: images,
        galleryIndex: block is ImageBlock ? image++ : 0,
        paragraphGapBefore: !first && !opening,
      ),
    );
    first = false;
  }
  out.add(
    PostCard.footer(
      post: post,
      isOpening: opening,
      isAuthor: author,
      nested: floor.nested,
      pollCard: opening ? poll : null,
    ),
  );
  return out;
}

class _Slice extends SingleChildRenderObjectWidget {
  const _Slice({super.key, required this.color, super.child});

  final Color color;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSlice(color);
}

class _RenderSlice extends RenderRepaintBoundary {
  _RenderSlice(this.color);
  final Color color;

  @override
  void paint(PaintingContext context, Offset offset) {
    // 块高不是整数像素时,多出来的那一行也要有底色,接缝才看不见。
    context.canvas.drawRect(
      offset & Size(size.width + 1, size.height + 1),
      Paint()..color = color,
    );
    super.paint(context, offset);
  }

  /// 从第 [top] 行像素起截 [rows] 行。
  Future<ui.Image> slice(int top, int rows, int width, double ratio) =>
      (layer! as OffsetLayer).toImage(
        Rect.fromLTWH(
          0,
          top / ratio,
          (width - .5) / ratio,
          (rows - .5) / ratio,
        ),
        pixelRatio: ratio,
      );
}

/// 屏幕外的一块排版台,宽度固定,高度随内容。
class _Stage {
  _Stage(
    BuildContext context, {
    required MuseumEntry entry,
    required double ratio,
    Map<String, Size>? sizes,
  }) {
    final t = AppTokens.of(context);
    final media = MediaQuery.of(context).copyWith(
      size: const Size(museumImageWidth, 800),
      devicePixelRatio: ratio,
      padding: EdgeInsets.zero,
      viewPadding: EdgeInsets.zero,
      viewInsets: EdgeInsets.zero,
      disableAnimations: true,
    );
    final themes = InheritedTheme.capture(from: context, to: null);
    _overlay = OverlayEntry(
      builder: (_) => Positioned(
        left: -museumImageWidth * 4,
        top: 0,
        width: museumImageWidth,
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: themes.wrap(
              MediaQuery(
                data: media,
                child: MuseumExhibitScope(
                  tid: entry.tid,
                  child: PrintScope(
                    sizes: sizes,
                    child: ValueListenableBuilder(
                      valueListenable: _current,
                      builder: (context, value, _) => _Slice(
                        key: _key,
                        color: t.bg,
                        child: Material(
                          key: ValueKey(value.$1),
                          color: t.bg,
                          child: value.$2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_overlay);
  }

  final _current = ValueNotifier<(int, Widget)>((0, const SizedBox.shrink()));
  final _key = GlobalKey();
  late final OverlayEntry _overlay;
  var _generation = 0;

  Element get element => _key.currentContext! as Element;
  _RenderSlice get boundary => element.findRenderObject()! as _RenderSlice;

  Future<void> frame() {
    WidgetsBinding.instance.scheduleFrame();
    return WidgetsBinding.instance.endOfFrame;
  }

  /// 换上 [piece] 并等它排完。
  Future<void> show(Widget piece) {
    _current.value = (++_generation, piece);
    return frame();
  }

  void dispose() {
    _overlay
      ..remove()
      ..dispose();
    _current.dispose();
  }
}

class MuseumImageCancelled implements Exception {
  const MuseumImageCancelled();
}

/// 一倍半像素也装不进一张图。
class MuseumImageTooLong implements Exception {
  const MuseumImageTooLong();
}

/// 这张图用几倍像素;装不下返回 null。[height] 是逻辑高度,
/// [pieces] 是分几块截:每块都可能多占一两行。
double? museumImageRatio(double height, int pieces) {
  final room = museumImageMaxRows - 2 * pieces;
  // 宽要是整数像素。
  final width = (math.min(_maxRatio, room / height) * museumImageWidth).floor();
  return width < museumImageWidth * _minRatio ? null : width / museumImageWidth;
}

typedef _Measured = ({double height, int pieces, double photo});

/// 一个范围排出来多大。
class MuseumImageSize {
  const MuseumImageSize(this.height, this.pieces, this.photo);

  final double height;
  final int pieces;

  /// 照片占的逻辑面积。
  final double photo;

  double? get ratio => museumImageRatio(height, pieces);
  bool get fits => ratio != null;

  /// 大约多少字节:文字和照片每像素的重量不一样。
  int get bytes {
    final scale = ratio ?? _minRatio;
    final area = math.max(0, museumImageWidth * height - photo);
    return ((area * _textBytes + photo * _photoBytes) * scale * scale).round();
  }
}

const _textBytes = .06, _photoBytes = .2;

/// 量一件藏品各个范围的高度。每帧只排几块,每楼只量一次。
class MuseumImageMeter {
  MuseumImageMeter(this.entry, this.posts, {this.poll});

  final MuseumEntry entry;
  final List<Post> posts;
  final Widget? poll;

  final _floors = <(int, bool), _Measured>{};
  final _sizes = <String, Size>{};
  Future<void> _queue = Future.value();

  /// 放不下时量到超了就停,[MuseumImageSize.height] 只是量过的部分。
  Future<MuseumImageSize> measure(
    BuildContext context,
    MuseumImageScope scope,
  ) {
    final result = _queue.then((_) {
      if (!context.mounted) throw const MuseumImageCancelled();
      return _measure(context, scope);
    });
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _loadSizes(Iterable<String> urls) async {
    for (final url in urls) {
      if (_sizes.containsKey(url)) continue;
      final file = storedImageFile?.call(url);
      if (file == null) continue;
      try {
        final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        _sizes[url] = Size(
          descriptor.width.toDouble(),
          descriptor.height.toDouble(),
        );
        descriptor.dispose();
        buffer.dispose();
      } catch (_) {
        // 解不开的按占位框算,排版时也是它。
      }
    }
  }

  Future<MuseumImageSize> _measure(
    BuildContext context,
    MuseumImageScope scope,
  ) async {
    final floors = museumImageFloors(entry, posts, scope);
    final metrics = ReadingMetrics.of(context);
    var height = 0.0, photo = 0.0;
    var count = 0;
    void add(_Measured floor) {
      height += floor.height;
      count += floor.pieces;
      photo += floor.photo;
    }

    final waiting = <MuseumImageFloor>[];
    for (final floor in floors) {
      final known = _floors[(floor.post.pid, floor.nested)];
      known == null ? waiting.add(floor) : add(known);
    }
    final stage = _Stage(
      context,
      entry: entry,
      ratio: _maxRatio,
      sizes: _sizes,
    );
    try {
      final head = GlobalKey(), foot = GlobalKey();
      final frame = <Widget>[
        KeyedSubtree(key: head, child: _Header(entry)),
        KeyedSubtree(
          key: foot,
          child: _Footer(entry, museumScopeLine(scope, floors)),
        ),
      ];
      var at = 0;
      var first = true;
      while (first ||
          (at < waiting.length &&
              museumImageRatio(math.max(1, height), count) != null)) {
        final batch = <(MuseumImageFloor, GlobalKey, List<Widget>)>[];
        var pieces = 0;
        while (at < waiting.length && pieces < _batch) {
          final floor = waiting[at++];
          final list = _floorPieces(entry, floor, poll, metrics);
          pieces += list.length;
          batch.add((floor, GlobalKey(), list));
        }
        await _loadSizes([
          for (final (floor, _, _) in batch) ..._photos(floor.post.content),
        ]);
        if (!context.mounted) throw const MuseumImageCancelled();
        await stage.show(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (first) ...frame,
              for (final (_, key, list) in batch)
                Column(
                  key: key,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: list,
                ),
            ],
          ),
        );
        if (first) {
          height += head.currentContext!.size!.height;
          height += foot.currentContext!.size!.height;
          count += 2;
          first = false;
        }
        for (final (floor, key, list) in batch) {
          final width = floor.nested ? 290.0 : 320.0;
          final measured = (
            height: key.currentContext!.size!.height,
            pieces: list.length,
            photo: [
              for (final url in _photos(floor.post.content))
                width * width / (_sizes[url]?.aspectRatio ?? 4 / 3),
            ].fold(0.0, (a, b) => a + b),
          );
          add(_floors[(floor.post.pid, floor.nested)] = measured);
        }
      }
    } finally {
      stage.dispose();
    }
    return MuseumImageSize(height, count, photo);
  }
}

/// 正文里的照片网址,连引用里的。
Iterable<String> _photos(List<ContentBlock> content) sync* {
  for (final block in content) {
    if (block is ImageBlock) yield block.url;
    if (block is QuoteBlock) yield* _photos(block.children);
  }
}

/// 一楼的各块,楼里的回复缩进。
List<Widget> _floorPieces(
  MuseumEntry entry,
  MuseumImageFloor floor,
  Widget? poll,
  ReadingMetrics metrics,
) => [
  for (final piece in _pieces(entry, floor, poll))
    floor.nested
        ? Padding(
            padding: EdgeInsets.only(
              left: metrics.threadBodyInset,
              right: metrics.commentGutter,
            ),
            child: piece,
          )
        : piece,
];

// 顶层函数:送进后台的闭包只带数据。
MuseumJpegStream Function() _startWork(String path, int width) =>
    () => startMuseumJpeg(File(path), width, quality: _quality);

MuseumJpegStream Function() _appendWork(
  String path,
  MuseumJpegStream state,
  TransferableTypedData rows,
) =>
    () => appendMuseumJpeg(File(path), state, rows.materialize().asUint8List());

void Function() _finishWork(String path, MuseumJpegStream state) =>
    () => finishMuseumJpeg(File(path), state);

String _scopeName(MuseumImageScope scope) => switch (scope) {
  MuseumOpeningScope() => '主楼',
  MuseumAuthorScope() => '楼主的楼',
  MuseumThreadScope() => '整帖',
  MuseumPickedScope() => '挑几楼',
  MuseumFloorScope() => '单楼',
};

/// 排版、截图、编码,出一张图;没有楼返回 null,装不下抛 [MuseumImageTooLong]。
///
/// [context] 用来取主题和阅读设置;它还挂着时这一趟才继续。
Future<File?> renderMuseumImage(
  BuildContext context, {
  required MuseumEntry entry,
  required List<Post> posts,
  required MuseumImageScope scope,
  required Directory out,
  Widget? poll,
  MuseumImageMeter? meter,
  ValueChanged<double>? onProgress,
}) async {
  final floors = museumImageFloors(entry, posts, scope);
  if (floors.isEmpty) return null;
  final watch = Stopwatch()..start();
  final size = await (meter ?? MuseumImageMeter(entry, posts, poll: poll))
      .measure(context, scope);
  var ratio = size.ratio;
  if (ratio == null) throw const MuseumImageTooLong();
  final path = '${out.path}/museum.jpg';
  MuseumJpegStream state;
  while (true) {
    if (!context.mounted) throw const MuseumImageCancelled();
    try {
      state = await _draw(
        context,
        entry: entry,
        floors: floors,
        scope: scope,
        path: path,
        ratio: ratio!,
        poll: poll,
        onProgress: onProgress,
      );
      break;
    } on MuseumImageTooLong {
      // 排出来比量的高:退到最低倍再来一次。
      if (ratio! <= _minRatio) rethrow;
      ratio = _minRatio;
    }
  }
  final stem = [
    '馆藏',
    museumNo(entry.no),
    normalizeDisplayText(entry.title),
  ].join('-');
  // 单楼的带上楼层号,和整帖那张分得开。
  final root = floors.first.post;
  final suffix = scope is MuseumFloorScope && root.floorIsKnown
      ? '-#${root.floor}'
      : '';
  final file = await File(
    path,
  ).rename('${out.path}/${museumFileName(stem, 'jpg', suffix: suffix)}');
  AppLog.i(
    'MUSEUM',
    '长图 ${_scopeName(scope)} ${state.width}x${state.height} '
        '${await file.length()} ${watch.elapsedMilliseconds}ms',
  );
  return file;
}

/// 一块一块截,截一段就写一段,内存不随长度增长。
Future<MuseumJpegStream> _draw(
  BuildContext context, {
  required MuseumEntry entry,
  required List<MuseumImageFloor> floors,
  required MuseumImageScope scope,
  required String path,
  required double ratio,
  required Widget? poll,
  required ValueChanged<double>? onProgress,
}) async {
  final metrics = ReadingMetrics.of(context);
  final pieces = <Widget>[
    _Header(entry),
    for (final floor in floors) ..._floorPieces(entry, floor, poll, metrics),
    _Footer(entry, museumScopeLine(scope, floors)),
  ];
  final width = (museumImageWidth * ratio).round();
  final compute = museumStore.compute;
  var state = await compute(_startWork(path, width));
  if (!context.mounted) throw const MuseumImageCancelled();
  final stage = _Stage(context, entry: entry, ratio: ratio);

  Future<void> capture(Widget piece) async {
    if (!context.mounted) throw const MuseumImageCancelled();
    await stage.show(piece);
    final held = <(ImageStream, ImageStreamListener)>[];
    try {
      // 图解出来以后换个 key 重排,图片组件就直接拿到缓存里的那张。
      final waits = <Future<void>>[];
      void visit(Element element) {
        if (element.widget case Image(:final image)) {
          final done = Completer<void>();
          final listener = ImageStreamListener(
            (info, _) {
              info.dispose();
              if (!done.isCompleted) done.complete();
            },
            onError: (_, _) {
              if (!done.isCompleted) done.complete();
            },
          );
          final stream = image.resolve(createLocalImageConfiguration(element));
          held.add((stream, listener));
          stream.addListener(listener);
          waits.add(done.future);
        }
        element.visitChildren(visit);
      }

      stage.element.visitChildren(visit);
      if (waits.isNotEmpty) {
        await Future.wait(
          waits,
        ).timeout(const Duration(seconds: 20), onTimeout: () => const []);
        await stage.show(piece);
        await stage.frame();
      }
      final rows = (stage.boundary.size.height * ratio - .001).ceil();
      if (state.height + rows > museumImageMaxRows) {
        throw const MuseumImageTooLong();
      }
      for (var top = 0; top < rows; top += _sliceRows) {
        final image = await stage.boundary.slice(
          top,
          math.min(_sliceRows, rows - top),
          width,
          ratio,
        );
        final TransferableTypedData pixels;
        try {
          final data = await image.toByteData();
          pixels = TransferableTypedData.fromList([data!.buffer.asUint8List()]);
        } finally {
          image.dispose();
        }
        state = await compute(_appendWork(path, state, pixels));
      }
    } finally {
      for (final (stream, listener) in held) {
        stream.removeListener(listener);
      }
    }
  }

  try {
    for (final (i, piece) in pieces.indexed) {
      await capture(piece);
      onProgress?.call((i + 1) / (pieces.length + 1));
    }
    await compute(_finishWork(path, state));
    onProgress?.call(1);
    return state;
  } finally {
    stage.dispose();
  }
}
