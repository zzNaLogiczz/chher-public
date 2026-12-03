import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Keeps a retained route's viewport independent of another route's IME.
class RouteImeGeometry extends StatefulWidget {
  const RouteImeGeometry({super.key, required this.child});

  final Widget child;

  @override
  State<RouteImeGeometry> createState() => _RouteImeGeometryState();
}

class _RouteImeGeometryState extends State<RouteImeGeometry> {
  MediaQueryData? _lastOwnMedia;
  bool _yielded = false;
  bool _waitingForOwnFocus = false;

  bool get _editableHasFocus {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus is FocusScopeNode) return false;
    final target = focus.context;
    // Focus can still point into the outgoing subtree until focus changes
    // are flushed. Only look up the editor in an attached render subtree.
    if (target is! Element || target.renderObject?.attached != true) {
      return false;
    }
    final editor = target.findAncestorWidgetOfExactType<EditableText>();
    return editor != null && !editor.readOnly;
  }

  bool get _ownsFocus =>
      FocusScope.of(context, createDependency: false).hasFocus;

  void _focusChanged() {
    if (_ownsFocus && _editableHasFocus) setState(() {});
  }

  void _watchFocus(bool watch) {
    if (watch == _waitingForOwnFocus) return;
    _waitingForOwnFocus = watch;
    final focus = FocusManager.instance;
    if (watch) {
      focus.addListener(_focusChanged);
    } else {
      focus.removeListener(_focusChanged);
    }
  }

  @override
  void dispose() {
    _watchFocus(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final active = ModalRoute.isActiveOf(context) ?? true;

    if (!active) {
      // An exiting page keeps receiving the metrics for its own transition.
      _yielded = false;
    } else if (!current) {
      // Overlay mutes retained entries below an opaque route. A translucent
      // route can also take text focus, as the docked reply editor does.
      if (!TickerMode.valuesOf(context).enabled) {
        _yielded = true;
      } else if (_editableHasFocus) {
        _yielded = !_ownsFocus;
      }
    } else if (_yielded &&
        (media.viewInsets.bottom == 0 || (_ownsFocus && _editableHasFocus))) {
      _yielded = false;
    }

    _watchFocus(current && _yielded);
    if (!_yielded) {
      _lastOwnMedia = media;
      return MediaQuery(data: media, child: widget.child);
    }

    // Predictive back can reveal this page before it becomes current. Once
    // current, a remaining platform inset belongs to the outgoing editor
    // until our own field takes focus or the platform finishes hiding the IME.
    final previous = _lastOwnMedia;
    final inset = current ? 0.0 : previous?.viewInsets.bottom ?? 0.0;
    final padding =
        previous != null &&
            previous.viewPadding.bottom == media.viewPadding.bottom &&
            previous.viewInsets.bottom == inset
        ? previous.padding.bottom
        : math.max(0.0, media.viewPadding.bottom - inset);
    return MediaQuery(
      data: media.copyWith(
        viewInsets: media.viewInsets.copyWith(bottom: inset),
        padding: media.padding.copyWith(bottom: padding),
      ),
      child: widget.child,
    );
  }
}
