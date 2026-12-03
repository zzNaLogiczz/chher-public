import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../attachments/attachment_controller.dart';
import '../design/editor_tokens.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../ui/press.dart';
import '../widgets/chhers_loader.dart';
import 'editor_document.dart';
import 'editor_drawer.dart';
import 'editor_image_layout.dart';
import 'editor_object_gesture.dart';

extension EditorImageLayoutFace on ImageLayout {
  (String, IconData) get face => switch (this) {
    ImageLayout.sequential => ('逐张', Icons.filter_none),
    ImageLayout.sideBySide => ('左右', Icons.view_week_outlined),
    ImageLayout.stacked => ('上下', Icons.view_agenda_outlined),
    ImageLayout.triptych => ('三联', Icons.view_column_outlined),
    ImageLayout.oneLargeTwoSmall => ('一大两小', Icons.dashboard_outlined),
    ImageLayout.gridFour => ('田字', Icons.grid_view_outlined),
    ImageLayout.grid => ('宫格', Icons.grid_on),
    ImageLayout.oneLargeThreeSmall => ('一大三小', Icons.dashboard_outlined),
    ImageLayout.oneLargeFourSmall => ('一大四小', Icons.dashboard_outlined),
    ImageLayout.originalRatio => ('原比例', Icons.aspect_ratio),
  };
}

ImageCollageGeometry? _photoGeometry(
  ImageLayout layout,
  List<EditorPhoto> photos,
  Size? Function(EditorPhoto)? intrinsicSize,
) => imageCollageGeometry(
  layout,
  photos.length,
  croppedSize: (index) {
    final photo = photos[index];
    return editorImageCropRect(
      intrinsicSize?.call(photo) ?? const Size(4, 3),
      photo.crop,
    ).size;
  },
);

BoxFit _photoFit(
  ImageLayout layout,
  EditorPhoto photo,
  Size? Function(EditorPhoto)? intrinsicSize,
) {
  if (layout != ImageLayout.originalRatio) return BoxFit.cover;
  return intrinsicSize?.call(photo) == null ? BoxFit.contain : BoxFit.fill;
}

List<EditorDrawerOption> editorImageLayoutOptions({
  required ImageBlock block,
  required ImageProvider? Function(EditorPhoto) source,
  required ValueChanged<ImageLayout> onChanged,
  Size? Function(EditorPhoto)? intrinsicSize,
}) => [
  for (final layout in imageLayoutsFor(block.photos.length))
    EditorDrawerOption(
      id: 'image-layout-${layout.name}',
      label: layout.face.$1,
      selected: layout == block.layout,
      onTap: () => onChanged(layout),
      child: _LayoutOption(
        layout: layout,
        block: block,
        source: source,
        intrinsicSize: intrinsicSize,
      ),
    ),
];

class _LayoutOption extends StatelessWidget {
  const _LayoutOption({
    required this.layout,
    required this.block,
    required this.source,
    required this.intrinsicSize,
  });

  final ImageLayout layout;
  final ImageBlock block;
  final ImageProvider? Function(EditorPhoto) source;
  final Size? Function(EditorPhoto)? intrinsicSize;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    const side = 44.0;
    final photos = block.photos;
    final geometry = _photoGeometry(layout, photos, intrinsicSize);
    final count = math.min(3, photos.length);
    final height = (side - (count - 1) * 2) / count;
    final size = geometry?.size ?? const Size.square(side);
    final cells =
        geometry?.cells ??
        [
          for (var i = 0; i < count; i++)
            Rect.fromLTWH(0, i * (height + 2), side, height),
        ];
    final scale = side / math.max(size.width, size.height);
    final origin = Offset(
      (side - size.width * scale) / 2,
      (side - size.height * scale) / 2,
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: side,
          child: Stack(
            children: [
              for (final (index, cell) in cells.indexed)
                Positioned.fromRect(
                  rect: Rect.fromLTRB(
                    cell.left * scale + origin.dx,
                    cell.top * scale + origin.dy,
                    cell.right * scale + origin.dx,
                    cell.bottom * scale + origin.dy,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: EditorPhotoPreview(
                      image: source(photos[index]),
                      crop: photos[index].crop,
                      fill: true,
                      fit: _photoFit(layout, photos[index], intrinsicSize),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        Text(
          layout.face.$1,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.caption.copyWith(
            color: layout == block.layout ? t.accent : t.text,
          ),
        ),
      ],
    );
  }
}

class EditorImageView extends StatelessWidget {
  const EditorImageView({
    super.key,
    required this.block,
    required this.source,
    required this.items,
    this.intrinsicSize,
    this.selected = false,
    this.selectedPhoto,
    this.dimmedPhoto,
    this.dimmed = false,
    this.mediaKey,
    this.memberRevealKey,
    this.compactPhotoWrapper,
    this.mediaWrapper,
    this.captionField,
    this.enabled = false,
    this.compact = false,
    this.bounceLayoutTag = false,
    this.onLayoutTagSettled,
    this.onSelect,
    this.onCaption,
    this.onLayoutChanged,
    this.onRetry,
  });

  final ImageBlock block;
  final ImageProvider? Function(EditorPhoto) source;
  final Map<int, ComposeImage> items;
  final Size? Function(EditorPhoto)? intrinsicSize;
  final bool selected;
  final int? selectedPhoto;
  final int? dimmedPhoto;
  final bool dimmed;
  final GlobalKey? mediaKey;
  final GlobalKey? memberRevealKey;
  final Widget Function(EditorPhoto, Widget)? compactPhotoWrapper;
  final Widget Function(Widget)? mediaWrapper;
  final Widget? captionField;
  final bool enabled;
  final bool compact;
  final bool bounceLayoutTag;
  final VoidCallback? onLayoutTagSettled;
  final ValueChanged<EditorPhoto?>? onSelect;
  final VoidCallback? onCaption;
  final ValueChanged<ImageLayout>? onLayoutChanged;
  final ValueChanged<int>? onRetry;

  bool get _group => block.photos.length > 1;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final first = block.photos.firstOrNull;
    final caption = block.caption;
    final hasCaption = caption != null && caption.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (first == null)
            const ListTile(leading: Icon(AppIcons.image), title: Text('图片'))
          else if (compact || !enabled)
            _media(context, null)
          else
            EditorObjectPress(
              selected: selected && selectedPhoto == null,
              radius: EditorObjectTokens.radius,
              builder: _media,
            ),
          if (!compact && captionField != null)
            captionField!
          else if (compact && !hasCaption)
            const SizedBox(height: EditorObjectTokens.captionHeight)
          else if (first != null && (!compact || hasCaption))
            PressHighlight(
              key: ValueKey('image-caption-placeholder-${first.id}'),
              semanticLabel: hasCaption ? '编辑图片说明' : '写说明',
              onTap: enabled && !compact ? onCaption : null,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: EditorObjectTokens.captionHeight,
                ),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    hasCaption ? caption : '写说明',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.footnote.copyWith(
                      color: hasCaption
                          ? t.text2.withValues(alpha: dimmed ? .28 : 1)
                          : t.text3,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _media(BuildContext context, EditorObjectPressState? press) {
    final photos = block.photos;
    final geometry = _photoGeometry(block.layout, photos, intrinsicSize);
    final selectedIndex = photos.indexWhere((p) => p.id == selectedPhoto);
    Widget boxedMedia;
    if (geometry == null) {
      boxedMedia = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: EditorObjectTokens.photoGap,
        children: [
          for (final (index, photo) in photos.indexed)
            _tile(context, press, photo, index),
        ],
      );
    } else {
      boxedMedia = AspectRatio(
        aspectRatio: geometry.size.aspectRatio,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = constraints.maxWidth / geometry.size.width;
            Widget cell(int index) {
              final rect = geometry.cells[index];
              const outer = Radius.circular(EditorObjectTokens.radius);
              const inner = Radius.circular(EditorObjectTokens.memberRadius);
              final left = rect.left == 0;
              final top = rect.top == 0;
              final right = rect.right == geometry.size.width;
              final bottom = rect.bottom == geometry.size.height;
              return Positioned.fromRect(
                key: ValueKey(photos[index].id),
                rect: Rect.fromLTWH(
                  rect.left * scale,
                  rect.top * scale,
                  rect.width * scale,
                  rect.height * scale,
                ),
                child: _tile(
                  context,
                  press,
                  photos[index],
                  index,
                  fill: true,
                  corners: BorderRadius.only(
                    topLeft: left && top ? outer : inner,
                    topRight: right && top ? outer : inner,
                    bottomLeft: left && bottom ? outer : inner,
                    bottomRight: right && bottom ? outer : inner,
                  ),
                ),
              );
            }

            return Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < photos.length; i++)
                  if (i != selectedIndex) cell(i),
                if (selectedIndex >= 0) cell(selectedIndex),
              ],
            );
          },
        ),
      );
    }
    final media = Stack(
      key: mediaKey ?? ValueKey('editor-image-media-${photos.first.id}'),
      clipBehavior: Clip.none,
      children: [
        if (press != null && _group)
          Positioned.fill(
            child: EditorObjectGesture(
              key: ValueKey('editor-image-group-${photos.first.id}'),
              block: block,
              press: press,
              label: '组图，${photos.length} 张',
              selected: selected && selectedPhoto == null,
              onTap: () => onSelect?.call(null),
              child: const SizedBox.expand(),
            ),
          ),
        boxedMedia,
        if (_group && !compact)
          Positioned(
            right: 8,
            top: 8,
            child: _LayoutTag(
              key: ValueKey('editor-image-layout-tag-${photos.first.id}'),
              block: block,
              enabled: enabled,
              bounce: bounceLayoutTag,
              onSettled: onLayoutTagSettled,
              source: source,
              intrinsicSize: intrinsicSize,
              onChanged: onLayoutChanged,
            ),
          ),
      ],
    );
    return mediaWrapper?.call(media) ?? media;
  }

  Widget _tile(
    BuildContext context,
    EditorObjectPressState? press,
    EditorPhoto photo,
    int index, {
    bool fill = false,
    BorderRadius? corners,
  }) {
    final t = AppTokens.of(context);
    final item = items[photo.id];
    final failed = item?.state == AttachmentState.failed && !item!.deferred;
    final pending = item?.pending == true && !item!.deferred;
    final memberSelected = selectedPhoto == photo.id;
    final radius = fill
        ? EditorObjectTokens.memberRadius
        : EditorObjectTokens.radius;
    final tile = ClipRRect(
      borderRadius: corners ?? BorderRadius.circular(radius),
      child: Stack(
        children: [
          EditorPhotoPreview(
            image: source(photo),
            crop: photo.crop,
            fill: fill,
            fit: _photoFit(block.layout, photo, intrinsicSize),
            opacity: dimmed || dimmedPhoto == photo.id ? .28 : 1,
          ),
          if (!compact && (pending || failed))
            Positioned(
              right: 8,
              bottom: 8,
              child: PressHighlight(
                semanticLabel: failed ? '重试上传' : null,
                onTap: failed && enabled ? () => onRetry?.call(photo.id) : null,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.glassOnImage,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    child: failed
                        ? Text(
                            '重试',
                            style: AppType.footnote.copyWith(
                              color: Radix.whiteA12,
                            ),
                          )
                        : const ChhersSpinner(
                            active: true,
                            size: 16,
                            color: Radix.whiteA12,
                          ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final key = ValueKey('editor-image-photo-${photo.id}');
    final content = memberSelected
        ? EditorObjectOutline(radius: radius, child: tile)
        : tile;
    if (press == null) {
      return KeyedSubtree(
        key: key,
        child: compactPhotoWrapper?.call(photo, content) ?? content,
      );
    }
    Widget gesture(EditorObjectPressState target) => EditorObjectGesture(
      key: key,
      block: block,
      press: target,
      label: _group ? '第 ${index + 1} 张图片' : '图片',
      selected: selected && (selectedPhoto == null || memberSelected),
      member: memberSelected ? photo : null,
      memberSelected: memberSelected,
      onTap: () => onSelect?.call(_group && selected ? photo : null),
      child: memberSelected && memberRevealKey != null
          ? SizedBox(key: memberRevealKey, child: content)
          : content,
    );
    return memberSelected
        ? EditorObjectPress(
            selected: false,
            radius: radius,
            outline: false,
            builder: (_, target) => gesture(target),
          )
        : gesture(press);
  }
}

class _LayoutTag extends StatefulWidget {
  const _LayoutTag({
    super.key,
    required this.block,
    required this.enabled,
    required this.bounce,
    required this.source,
    this.onSettled,
    this.onChanged,
    this.intrinsicSize,
  });

  final ImageBlock block;
  final bool enabled;
  final bool bounce;
  final ImageProvider? Function(EditorPhoto) source;
  final VoidCallback? onSettled;
  final Size? Function(EditorPhoto)? intrinsicSize;
  final ValueChanged<ImageLayout>? onChanged;

  @override
  State<_LayoutTag> createState() => _LayoutTagState();
}

class _LayoutTagState extends State<_LayoutTag>
    with SingleTickerProviderStateMixin {
  late final _bounce =
      AnimationController(
        vsync: this,
        duration: EditorObjectTokens.tagBounce * 2,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onSettled?.call();
      });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.bounce &&
        !MediaQuery.disableAnimationsOf(context) &&
        !_bounce.isAnimating &&
        _bounce.value == 0) {
      _bounce.forward();
    }
  }

  @override
  void didUpdateWidget(covariant _LayoutTag oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bounce &&
        !oldWidget.bounce &&
        !MediaQuery.disableAnimationsOf(context)) {
      _bounce.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final (label, icon) = widget.block.layout.face;
    return AnimatedBuilder(
      animation: _bounce,
      builder: (_, child) {
        final phase = _bounce.value == 1 ? 0.0 : (_bounce.value * 2) % 1;
        final lift = !widget.bounce || MediaQuery.disableAnimationsOf(context)
            ? 0.0
            : math.sin(math.pi * phase) * (1 - phase);
        return Transform.scale(scale: 1 + .21 * lift, child: child);
      },
      child: TextFieldTapRegion(
        child: EditorDrawer(
          label: '版式，$label',
          enabled: widget.enabled && widget.onChanged != null,
          showHandle: false,
          optionHeight: 76,
          background: t.glassOnImage,
          radius: AppRadii.full,
          options: editorImageLayoutOptions(
            block: widget.block,
            source: widget.source,
            intrinsicSize: widget.intrinsicSize,
            onChanged: (layout) => widget.onChanged?.call(layout),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 11, 0),
            child: SizedBox(
              height: 28,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Icon(icon, size: 15, color: Radix.whiteA12),
                  Text(
                    label,
                    style: AppType.caption.copyWith(
                      color: Radix.whiteA12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class EditorPhotoPreview extends StatelessWidget {
  const EditorPhotoPreview({
    super.key,
    required this.image,
    this.crop,
    this.fill = false,
    this.fit = BoxFit.cover,
    this.opacity = 1,
  });

  final ImageProvider? image;
  final Rect? crop;
  final bool fill;
  final BoxFit fit;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final placeholder = SizedBox(
      height: fill ? double.infinity : 144,
      width: double.infinity,
      child: ColoredBox(
        color: t.fill.withValues(alpha: t.fill.a * opacity),
        child: Icon(
          AppIcons.image,
          color: t.text3.withValues(alpha: t.text3.a * opacity),
          size: 24,
        ),
      ),
    );
    final provider = image;
    final crop = this.crop;
    if (provider == null) return placeholder;
    if (crop != null) {
      return _CroppedPreview(
        image: provider,
        crop: crop,
        fill: fill,
        fit: fit,
        opacity: opacity,
        placeholder: placeholder,
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: fill ? double.infinity : EditorObjectTokens.previewMaxHeight,
      ),
      child: Image(
        image: provider,
        width: double.infinity,
        height: fill ? double.infinity : null,
        fit: fit,
        opacity: opacity == 1 ? null : AlwaysStoppedAnimation(opacity),
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sync) =>
            frame == null ? placeholder : child,
        errorBuilder: (context, error, stack) => placeholder,
      ),
    );
  }
}

class _CroppedPreview extends StatefulWidget {
  const _CroppedPreview({
    required this.image,
    required this.crop,
    required this.fill,
    required this.fit,
    required this.opacity,
    required this.placeholder,
  });

  final ImageProvider image;
  final Rect crop;
  final bool fill;
  final BoxFit fit;
  final double opacity;
  final Widget placeholder;

  @override
  State<_CroppedPreview> createState() => _CroppedPreviewState();
}

class _CroppedPreviewState extends State<_CroppedPreview> {
  ImageStream? _stream;
  ImageInfo? _info;
  late final _listener = ImageStreamListener((info, _) {
    final previous = _info;
    setState(() => _info = info);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }, onError: (_, _) {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _CroppedPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.image != oldWidget.image) _resolve();
  }

  void _resolve() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _stream = stream..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _info?.image;
    if (image == null) return widget.placeholder;
    final source = editorImageCropRect(
      Size(image.width.toDouble(), image.height.toDouble()),
      widget.crop,
    );
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: constraints.maxWidth,
        height: widget.fill
            ? constraints.maxHeight
            : math.min(
                EditorObjectTokens.previewMaxHeight,
                constraints.maxWidth / source.size.aspectRatio,
              ),
        child: CustomPaint(
          painter: _CropPainter(_info!, source, widget.opacity, widget.fit),
        ),
      ),
    );
  }
}

class _CropPainter extends CustomPainter {
  const _CropPainter(this.info, this.source, this.opacity, this.fit);

  final ImageInfo info;
  final Rect source;
  final double opacity;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    final fitted = applyBoxFit(fit, source.size, size);
    canvas.drawImageRect(
      info.image,
      Alignment.center.inscribe(fitted.source, source),
      Alignment.center.inscribe(fitted.destination, Offset.zero & size),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Radix.whiteA12.withValues(alpha: opacity),
    );
  }

  @override
  bool shouldRepaint(covariant _CropPainter oldDelegate) =>
      info != oldDelegate.info ||
      source != oldDelegate.source ||
      fit != oldDelegate.fit ||
      opacity != oldDelegate.opacity;
}
