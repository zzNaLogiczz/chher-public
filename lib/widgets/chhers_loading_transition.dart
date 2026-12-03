import 'package:flutter/material.dart';

import '../design/motion.dart';
import 'chhers_loader.dart';
import 'expressive_controls.dart';

/// Transitions from a visible waiting mark to the result.
class ChhersLoadingTransition extends StatefulWidget {
  const ChhersLoadingTransition({
    super.key,
    required this.child,
    this.size = ChhersLoaderSize.page,
    this.placeholderBuilder,
    this.animateOnMount = false,
    this.contentRevision,
    this.onContentReady,
    this.overlapExit = false,
    this.waiting = false,
  }) : assert(!waiting || overlapExit),
       sliver = false;

  const ChhersLoadingTransition.sliver({
    super.key,
    required this.child,
    required this.placeholderBuilder,
    this.contentRevision,
  }) : waiting = false,
       onContentReady = null,
       overlapExit = false,
       sliver = true,
       size = ChhersLoaderSize.page,
       animateOnMount = false;

  /// A null child indicates an outstanding load.
  final Widget? child;
  final ChhersLoaderSize size;
  final Widget Function(Widget indicator)? placeholderBuilder;
  final bool sliver;
  final bool animateOnMount;
  final bool overlapExit;

  /// Keeps a viewport mounted under the loading mark until its result arrives.
  final bool waiting;
  bool get _waiting => waiting || child == null;

  final Object? contentRevision;

  /// Runs after the result's first layout.
  final VoidCallback? onContentReady;

  @override
  State<ChhersLoadingTransition> createState() =>
      _ChhersLoadingTransitionState();
}

class _ChhersLoadingTransitionState extends State<ChhersLoadingTransition>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _exit = AnimationController(
    vsync: this,
    duration: AppMotion.loadingOut,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );

  bool _showing = false;
  bool _reveal = false;
  bool _contentReady = false;
  late bool _foreground = _isForeground(WidgetsBinding.instance.lifecycleState);

  bool _isForeground(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _exit.addStatusListener((status) {
      if (status == AnimationStatus.dismissed) {
        setState(() {
          _showing = false;
          _reveal = true;
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant ChhersLoadingTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget._waiting && !oldWidget._waiting) {
      _reveal = false;
      _contentReady = false;
      if (_showing) {
        _exit.forward();
      } else {
        _exit.value = 1;
      }
    } else if (!widget._waiting && oldWidget._waiting) {
      if (_showing && _foreground && TickerMode.valuesOf(context).enabled) {
        if (widget.overlapExit) {
          _exit.reverse(from: 15 / 16);
        } else {
          _exit.reverse();
        }
      } else {
        _showing = false;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _skipExit();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = _isForeground(state);
    if (!_foreground) setState(_skipExit);
  }

  void _skipExit() {
    if (widget._waiting || !_showing) return;
    _exit.stop();
    _showing = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (widget.overlapExit) {
      if (!widget._waiting) _reportContentLayout();
      return Stack(
        fit: StackFit.expand,
        children: [
          if (child != null)
            ExpressivePageReveal(
              active: !widget._waiting,
              startOnFirstFrame: true,
              animateOnMount: _showing || widget.animateOnMount,
              revision: widget.contentRevision,
              child: child,
            ),
          if (widget._waiting || _showing)
            Positioned.fill(
              key: const ValueKey('loading-mark'),
              child: _placeholder(waiting: widget._waiting),
            ),
        ],
      );
    }
    if (child == null || _showing) {
      return _placeholder(waiting: child == null);
    }

    _reportContentLayout();
    return ExpressivePageReveal(
      active: true,
      sliver: widget.sliver,
      animateOnMount: _reveal || widget.animateOnMount,
      revision: widget.contentRevision,
      child: child,
    );
  }

  Widget _placeholder({required bool waiting}) {
    final indicator = FadeTransition(
      opacity: _exit,
      child: ChhersLoader(
        size: widget.size,
        animate: waiting,
        onVisible: () => _showing = true,
      ),
    );
    final placeholder =
        widget.placeholderBuilder?.call(indicator) ?? Center(child: indicator);
    return widget.overlapExit
        ? ExcludeSemantics(
            excluding: !waiting,
            child: IgnorePointer(ignoring: !waiting, child: placeholder),
          )
        : placeholder;
  }

  void _reportContentLayout() {
    if (!_contentReady && widget.onContentReady != null) {
      _contentReady = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget._waiting && (!_showing || widget.overlapExit)) {
          widget.onContentReady?.call();
        }
      });
    }
  }
}
