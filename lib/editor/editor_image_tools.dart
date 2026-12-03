import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/editor_tokens.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../ui/app_button.dart';
import '../ui/chrome_button.dart';
import '../ui/editor_touch.dart';
import '../ui/press.dart';
import '../widgets/chhers_loader.dart';
import 'editor_document.dart';
import 'editor_drawer.dart';
import 'editor_image_block.dart';
import 'formatting_tutorial.dart';

class EditorObjectPanel extends StatefulWidget {
  const EditorObjectPanel({
    super.key,
    required this.block,
    required this.tutorial,
    required this.source,
    required this.onClose,
    required this.onDelete,
    this.intrinsicSize,
    this.member,
    this.enabled = true,
    this.onCrop,
    this.onLayoutChanged,
    this.onReplace,
    this.onSplit,
    this.onRemove,
  });

  final EditorBlock block;
  final FormattingTutorial tutorial;
  final ImageProvider? Function(EditorPhoto) source;
  final Size? Function(EditorPhoto)? intrinsicSize;
  final EditorPhoto? member;
  final bool enabled;
  final VoidCallback onClose;
  final VoidCallback? onCrop;
  final ValueChanged<ImageLayout>? onLayoutChanged;
  final VoidCallback? onReplace;
  final VoidCallback? onSplit;
  final VoidCallback? onRemove;
  final VoidCallback onDelete;

  @override
  State<EditorObjectPanel> createState() => _EditorObjectPanelState();
}

class _EditorObjectPanelState extends State<EditorObjectPanel> {
  final _panel = GlobalKey();

  Widget _face((String, IconData) face, Color color, {ImageLayout? layout}) {
    final (label, icon) = face;
    final glyph = Icon(icon, size: 22, color: color);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (layout == null)
          glyph
        else
          editorChoiceGlyph(context, layout, glyph),
        const SizedBox(height: 4),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          style: AppType.caption.copyWith(color: color, height: 1.15),
        ),
      ],
    );
  }

  Widget _tile(
    AppTokens tokens,
    String action,
    (String, IconData) face,
    VoidCallback? onTap, {
    bool destructive = false,
  }) {
    final enabled = widget.enabled && onTap != null;
    final foreground = !enabled
        ? tokens.text3
        : destructive
        ? (tokens.isDark ? Radix.red11Dark : Radix.red11Light)
        : tokens.text;
    final radius = BorderRadius.circular(EditorDrawerMetrics.radius);
    return DecoratedBox(
      key: ValueKey('image-tool-$action'),
      decoration: BoxDecoration(color: tokens.surface2, borderRadius: radius),
      child: PressHighlight(
        semanticLabel: face.$1,
        onTap: enabled ? onTap : null,
        borderRadius: radius,
        child: SizedBox.expand(child: _face(face, foreground)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final block = widget.block;
    final image = block is ImageBlock ? block : null;
    final member = widget.member;
    final count = image?.photos.length ?? 0;
    final status = image == null
        ? '分隔线'
        : count == 1
        ? '图片'
        : member == null
        ? '组图（$count 张）'
        : '第 ${image.photos.indexOf(member) + 1} 张（组图共 $count 张）';
    final tiles = [
      if (image != null)
        if (count == 1 || member != null) ...[
          _tile(tokens, 'crop', ('裁剪', Icons.crop), widget.onCrop),
          _tile(tokens, 'replace', ('替换', Icons.swap_horiz), widget.onReplace),
          if (member != null)
            _tile(tokens, 'remove', ('移出', Icons.call_made), widget.onRemove),
        ] else ...[
          EditorDrawer(
            key: const ValueKey('image-tool-layout'),
            label: '版式，${image.layout.face.$1}',
            enabled: widget.enabled,
            above: _panel,
            optionHeight: 76,
            background: tokens.surface2,
            onOpenedByPress: widget.tutorial.markPressLearned,
            options: editorImageLayoutOptions(
              block: image,
              source: widget.source,
              intrinsicSize: widget.intrinsicSize,
              onChanged: (layout) => widget.onLayoutChanged?.call(layout),
            ),
            child: _face(
              ('版式', image.layout.face.$2),
              tokens.text,
              layout: image.layout,
            ),
          ),
          _tile(tokens, 'split', ('拆开', Icons.call_split), widget.onSplit),
        ],
      _tile(
        tokens,
        'delete',
        ('删除', AppIcons.trash),
        widget.onDelete,
        destructive: true,
      ),
    ];
    return TextFieldTapRegion(
      child: DecoratedBox(
        key: _panel,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          boxShadow: tokens.shadowE1,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Column(
            key: const ValueKey('editor-object-panel'),
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: EditorObjectTokens.statusHeight,
                child: Row(
                  children: [
                    Expanded(
                      child: ListenableBuilder(
                        listenable: widget.tutorial,
                        builder: (context, _) {
                          final hint =
                              image != null && !widget.tutorial.dragLearned;
                          return AnimatedSwitcher(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? AppMotion.reducedFade
                                : AppMotion.fade,
                            layoutBuilder: (current, _) => Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: current,
                            ),
                            child: Row(
                              key: ValueKey(
                                hint ? 'editor-object-drag-hint' : status,
                              ),
                              spacing: 7,
                              children: [
                                if (hint)
                                  Icon(
                                    Icons.open_with,
                                    size: 16,
                                    color: tokens.accent,
                                  ),
                                Flexible(
                                  child: Text(
                                    hint ? '按住 1 秒拖动，可以换位置、合成组图' : status,
                                    style: AppType.footnote.copyWith(
                                      color: tokens.text2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    PressHighlight(
                      key: const ValueKey('editor-object-close'),
                      semanticLabel: '取消选中',
                      onTap: widget.onClose,
                      borderRadius: BorderRadius.circular(AppRadii.full),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.fill,
                          shape: BoxShape.circle,
                        ),
                        child: SizedBox.square(
                          dimension: 32,
                          child: Icon(
                            Icons.close,
                            size: 16,
                            color: tokens.text2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: EditorDrawerMetrics.height,
                child: Row(
                  spacing: 6,
                  children: [
                    for (final tile in tiles) Expanded(child: tile),
                    for (var i = tiles.length; i < 5; i++) const Spacer(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EditorImageCaptionField extends StatefulWidget {
  const EditorImageCaptionField({
    super.key,
    required this.caption,
    required this.onChanged,
    required this.onDone,
  });

  final String caption;
  final ValueChanged<String> onChanged;
  final VoidCallback onDone;

  @override
  State<EditorImageCaptionField> createState() =>
      _EditorImageCaptionFieldState();
}

class _EditorImageCaptionFieldState extends State<EditorImageCaptionField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      EditorTouch.notifyFromUserFocus(context, _focus);
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: EditorTouchGuard(
        focusNode: _focus,
        builder: (context, focus, onEditorTap) => TextFormField(
          key: const ValueKey('image-caption-field'),
          autofocus: true,
          focusNode: focus,
          initialValue: widget.caption,
          onTap: onEditorTap,
          onTapAlwaysCalled: true,
          onChanged: widget.onChanged,
          onFieldSubmitted: (_) => widget.onDone(),
          onTapOutside: (_) => widget.onDone(),
          textAlign: TextAlign.center,
          textInputAction: TextInputAction.done,
          style: AppType.footnote.copyWith(color: tokens.text),
          decoration: InputDecoration(
            hintText: '写说明',
            hintStyle: AppType.footnote.copyWith(color: tokens.text3),
            isDense: true,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          ),
        ),
      ),
    );
  }
}

const _fullCrop = Rect.fromLTRB(0, 0, 1, 1);

Future<Rect?> showEditorImageCrop(
  BuildContext context, {
  required ImageProvider image,
  Rect initialCrop = _fullCrop,
}) => Navigator.of(context).push(
  MaterialPageRoute<Rect>(
    fullscreenDialog: true,
    builder: (_) => _CropPage(provider: image, initialCrop: initialCrop),
  ),
);

class _CropPage extends StatefulWidget {
  const _CropPage({required this.provider, required this.initialCrop});

  final ImageProvider provider;
  final Rect initialCrop;

  @override
  State<_CropPage> createState() => _CropPageState();
}

enum _CropRatio {
  original('原比例', null),
  square('1:1', 1),
  landscape('4:3', 4 / 3),
  portrait('3:4', 3 / 4),
  wide('16:9', 16 / 9);

  const _CropRatio(this.label, this.value);

  final String label;
  final double? value;
}

class _CropPageState extends State<_CropPage> {
  static const _handleRadius = 22.0;
  late Rect _crop = widget.initialCrop;
  _CropRatio _ratio = _CropRatio.original;
  ImageStream? _stream;
  ImageInfo? _image;
  bool _failed = false;
  Offset? _dragPoint;
  late final _listener = ImageStreamListener((imageInfo, _) {
    final previous = _image;
    final image = imageInfo.image;
    final original = image.width / image.height;
    final cropped = original * _crop.width / _crop.height;
    setState(() {
      _image = imageInfo;
      if (previous == null && (cropped - original).abs() > .001) {
        _ratio = _CropRatio.values.firstWhere(
          (ratio) =>
              ratio.value != null && (ratio.value! - cropped).abs() < .01,
          orElse: () => _CropRatio.original,
        );
      }
    });
    previous?.dispose();
  }, onError: (_, _) => setState(() => _failed = true));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = widget.provider.resolve(
      createLocalImageConfiguration(context),
    );
    if (next.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = next;
    next.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _image?.dispose();
    super.dispose();
  }

  double get _normalizedRatio {
    final image = _image!.image;
    final original = image.width / image.height;
    return (_ratio.value ?? original) / original;
  }

  void _choose(_CropRatio ratio) {
    if (_image == null || _ratio == ratio) return;
    setState(() {
      final center = _crop.center;
      final maxWidth = 2 * math.min(center.dx, 1 - center.dx);
      final maxHeight = 2 * math.min(center.dy, 1 - center.dy);
      final scale =
          _crop.width / math.min(maxWidth, maxHeight * _normalizedRatio);
      _ratio = ratio;
      final width =
          math.min(maxWidth, maxHeight * _normalizedRatio) *
          scale.clamp(0.0, 1.0).toDouble();
      _crop = Rect.fromCenter(
        center: center,
        width: width,
        height: width / _normalizedRatio,
      ).intersect(_fullCrop);
    });
    HapticFeedback.selectionClick();
  }

  void _resize(int corner, Offset point, Size size) {
    final left = corner.isEven;
    final top = corner < 2;
    final fixed = Offset(
      left ? _crop.right : _crop.left,
      top ? _crop.bottom : _crop.top,
    );
    final ratio = _normalizedRatio;
    final spanX = (point.dx - fixed.dx) * (left ? -1 : 1);
    final spanY = (point.dy - fixed.dy) * (top ? -1 : 1);
    final maxWidth = math.min(
      left ? fixed.dx : 1 - fixed.dx,
      (top ? fixed.dy : 1 - fixed.dy) * ratio,
    );
    final minWidth = math.min(
      maxWidth,
      math.max(24 / size.width, 24 / size.height * ratio),
    );
    // Project the touch onto the ratio-constrained diagonal in screen pixels.
    final widthScale = size.width;
    final heightScale = size.height / ratio;
    final desired =
        (spanX * widthScale * widthScale +
            spanY * ratio * heightScale * heightScale) /
        (widthScale * widthScale + heightScale * heightScale);
    final width = desired.clamp(minWidth, maxWidth);
    final height = width / ratio;
    setState(
      () => _crop = Rect.fromLTWH(
        left ? fixed.dx - width : fixed.dx,
        top ? fixed.dy - height : fixed.dy,
        width,
        height,
      ).intersect(_fullCrop),
    );
  }

  Rect _inPixels(Size size) => Rect.fromLTWH(
    _crop.left * size.width,
    _crop.top * size.height,
    _crop.width * size.width,
    _crop.height * size.height,
  );

  Offset _corner(int index) => switch (index) {
    0 => _crop.topLeft,
    1 => _crop.topRight,
    2 => _crop.bottomLeft,
    _ => _crop.bottomRight,
  };

  Widget _handle(int index, Size size) {
    const labels = ['左上角', '右上角', '左下角', '右下角'];
    final corner = _corner(index);
    final expand = Offset(index.isEven ? -.02 : .02, index < 2 ? -.02 : .02);
    final tokens = AppTokens.of(context);
    return Positioned(
      left: corner.dx * size.width,
      top: corner.dy * size.height,
      child: Semantics(
        label: labels[index],
        onIncrease: () => _resize(index, corner + expand, size),
        onDecrease: () => _resize(index, corner - expand, size),
        child: CallbackShortcuts(
          bindings: {
            for (final (key, step) in [
              (LogicalKeyboardKey.arrowLeft, const Offset(-.02, 0)),
              (LogicalKeyboardKey.arrowRight, const Offset(.02, 0)),
              (LogicalKeyboardKey.arrowUp, const Offset(0, -.02)),
              (LogicalKeyboardKey.arrowDown, const Offset(0, .02)),
            ])
              SingleActivator(key): () => _resize(index, corner + step, size),
          },
          child: Focus(
            child: Builder(
              builder: (context) => GestureDetector(
                key: ValueKey('image-crop-corner-$index'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanStart: (_) => _dragPoint = _corner(index),
                onPanUpdate: (details) {
                  final delta = details.delta;
                  final next =
                      (_dragPoint ?? _corner(index)) +
                      Offset(delta.dx / size.width, delta.dy / size.height);
                  _dragPoint = next;
                  _resize(index, next, size);
                },
                onPanEnd: (_) => _dragPoint = null,
                onPanCancel: () => _dragPoint = null,
                child: SizedBox.square(
                  dimension: 2 * _handleRadius,
                  child: Focus.of(context).hasFocus
                      ? Center(
                          child: Icon(
                            Icons.circle_outlined,
                            size: 28,
                            color: tokens.accent,
                          ),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(ImageInfo info) => Padding(
    padding: const EdgeInsets.all(2),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final image = info.image;
        final viewport = constraints
            .deflate(const EdgeInsets.all(_handleRadius))
            .biggest;
        final size = applyBoxFit(
          BoxFit.contain,
          Size(image.width.toDouble(), image.height.toDouble()),
          viewport,
        ).destination;
        if (size.isEmpty) return const SizedBox.shrink();
        return Center(
          child: SizedBox(
            width: size.width + 2 * _handleRadius,
            height: size.height + 2 * _handleRadius,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  left: _handleRadius,
                  top: _handleRadius,
                  right: _handleRadius,
                  bottom: _handleRadius,
                  child: CustomPaint(
                    foregroundPainter: _CropMask(_inPixels(size)),
                    child: RawImage(image: image, fit: BoxFit.fill),
                  ),
                ),
                for (var index = 0; index < 4; index++) _handle(index, size),
              ],
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final image = _image;
    return Scaffold(
      backgroundColor: tokens.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                children: [
                  ChromeButton(
                    icon: AppIcons.dismiss,
                    tooltip: '取消裁剪',
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      '裁剪',
                      textAlign: TextAlign.center,
                      style: AppType.headline.copyWith(color: tokens.text),
                    ),
                  ),
                  AppButton(
                    label: '完成',
                    variant: AppButtonVariant.plain,
                    small: true,
                    onPressed: image == null
                        ? null
                        : () => Navigator.pop(context, _crop),
                  ),
                ],
              ),
            ),
            Expanded(
              child: image != null
                  ? _preview(image)
                  : Center(
                      child: _failed
                          ? Text(
                              '无法打开图片',
                              style: AppType.body.copyWith(color: tokens.text2),
                            )
                          : ChhersSpinner(active: true, color: tokens.accent),
                    ),
            ),
            if (image != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final ratio in _CropRatio.values)
                      Semantics(
                        selected: ratio == _ratio,
                        child: AppButton(
                          label: ratio.label,
                          small: true,
                          variant: ratio == _ratio
                              ? AppButtonVariant.tinted
                              : AppButtonVariant.quiet,
                          onPressed: () => _choose(ratio),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CropMask extends CustomPainter {
  const _CropMask(this.crop);

  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final dim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(crop);
    canvas.drawPath(
      dim,
      Paint()..color = Radix.slate1Dark.withValues(alpha: .62),
    );
    final line = Paint()
      ..color = Radix.whiteA12.withValues(alpha: .8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = AppSpace.hairline;
    canvas.drawRect(crop, line);
    for (final fraction in [1 / 3, 2 / 3]) {
      final x = crop.left + crop.width * fraction;
      final y = crop.top + crop.height * fraction;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), line);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), line);
    }
    line
      ..color = Radix.whiteA12
      ..strokeWidth = 2;
    final grip = math.min(14.0, math.min(crop.width, crop.height) / 3);
    for (final (corner, dx, dy) in [
      (crop.topLeft, grip, grip),
      (crop.topRight, -grip, grip),
      (crop.bottomLeft, grip, -grip),
      (crop.bottomRight, -grip, -grip),
    ]) {
      canvas.drawLine(corner, corner + Offset(dx, 0), line);
      canvas.drawLine(corner, corner + Offset(0, dy), line);
    }
  }

  @override
  bool shouldRepaint(_CropMask oldDelegate) => oldDelegate.crop != crop;
}
