// Adapted from FlClash at 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Changed: Flutter Material imports, reduced motion and a pointer-origin reveal.
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'dart:ui' as ui show Image;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Switches the theme in one frame and fades the frame before it out on top,
/// instead of lerping [ThemeData] and rebuilding every dependent each frame.
class ThemeTransition extends StatefulWidget {
  const ThemeTransition({
    super.key,
    this.duration = kThemeAnimationDuration,
    this.reduceMotion = false,
    this.suspended,
    required this.child,
  });

  final Duration duration;
  final bool reduceMotion;
  final ValueListenable<bool>? suspended;
  final Widget child;

  /// Reveals the updated theme outward from a global pointer position.
  /// Completes after the change callback and its visual transition finish.
  static Future<void> revealFrom(
    BuildContext context, {
    required Offset origin,
    required Future<void> Function() change,
  }) {
    final state = context.findAncestorStateOfType<_ThemeTransitionState>();
    return state == null ? change() : state._revealFrom(origin, change);
  }

  @override
  State<ThemeTransition> createState() => _ThemeTransitionState();
}

class _ThemeTransitionState extends State<ThemeTransition>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _revealDuration = Duration(milliseconds: 450);
  late final _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..addStatusListener(_handleStatus);
  final _fadeKey = GlobalKey();
  ThemeData? _theme;
  ui.Image? _snapshot;
  Size? _snapshotSize;
  Offset? _pendingOrigin;
  Offset? _origin;
  TickerFuture? _transition;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.suspended?.addListener(_suspensionChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.suspended != null) return;
    switch (state) {
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        _releaseSnapshot();
      case _:
    }
  }

  void _suspensionChanged() {
    if (widget.suspended!.value) _releaseSnapshot();
  }

  void _releaseSnapshot() {
    _controller.stop();
    final fade = _fadeKey.currentContext?.findRenderObject();
    if (fade is _RenderThemeTransition) fade.releaseSnapshot();
    setState(_drop);
  }

  Future<void> _revealFrom(
    Offset origin,
    Future<void> Function() change,
  ) async {
    _pendingOrigin = origin;
    try {
      await change();
      // Let the target's rebuild consume the
      // origin before clearing an unchanged request or awaiting the animation.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      try {
        await _transition?.orCancel;
      } on TickerCanceled {
        // A new theme, reduced motion or disposal replaces the current frame.
      }
    } finally {
      _pendingOrigin = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if ((widget.reduceMotion || MediaQuery.disableAnimationsOf(context))) {
      _controller.stop();
      _drop();
    }
    final theme = Theme.of(context);
    final previous = _theme;
    _theme = theme;
    if (previous != null && previous != theme) {
      _capture();
    }
  }

  @override
  void didUpdateWidget(covariant ThemeTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.suspended != widget.suspended) {
      oldWidget.suspended?.removeListener(_suspensionChanged);
      widget.suspended?.addListener(_suspensionChanged);
      if (widget.suspended?.value ?? false) _releaseSnapshot();
    }
    _controller.duration = _origin == null ? widget.duration : _revealDuration;
    if (widget.reduceMotion && !oldWidget.reduceMotion) {
      _controller.stop();
      _drop();
    }
  }

  void _capture() {
    final origin = _pendingOrigin;
    _pendingOrigin = null;
    if ((widget.suspended?.value ?? false) ||
        (widget.reduceMotion || MediaQuery.disableAnimationsOf(context))) {
      return;
    }
    switch (WidgetsBinding.instance.lifecycleState) {
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        return;
      case _:
    }
    final fade = _fadeKey.currentContext?.findRenderObject();
    if (fade is! _RenderThemeTransition) {
      return;
    }
    final image = fade.capture(MediaQuery.devicePixelRatioOf(context));
    if (image == null) {
      return;
    }
    _snapshot?.dispose();
    _snapshot = image;
    _snapshotSize = fade.size;
    _origin = origin == null ? null : fade.globalToLocal(origin);
    _controller.duration = _origin == null ? widget.duration : _revealDuration;
    _transition = _controller.forward(from: 0);
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      setState(_drop);
    }
  }

  void _drop() {
    _snapshot?.dispose();
    _snapshot = null;
    _snapshotSize = null;
    _origin = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.suspended?.removeListener(_suspensionChanged);
    _controller.dispose();
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ThemeTransitionLayer(
      key: _fadeKey,
      snapshot: _snapshot,
      snapshotSize: _snapshotSize,
      origin: _origin,
      progress: _controller,
      child: RepaintBoundary(child: widget.child),
    );
  }
}

class _ThemeTransitionLayer extends SingleChildRenderObjectWidget {
  const _ThemeTransitionLayer({
    super.key,
    required this.snapshot,
    required this.snapshotSize,
    required this.origin,
    required this.progress,
    super.child,
  });

  final ui.Image? snapshot;
  final Size? snapshotSize;
  final Offset? origin;
  final Animation<double> progress;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderThemeTransition(snapshot, snapshotSize, origin, progress);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderThemeTransition renderObject,
  ) {
    renderObject
      ..snapshot = snapshot
      ..snapshotSize = snapshotSize
      ..origin = origin
      ..progress = progress;
  }
}

class _RenderThemeTransition extends RenderProxyBox {
  _RenderThemeTransition(
    this._snapshot,
    this._snapshotSize,
    this._origin,
    this._progress,
  );

  @override
  bool get isRepaintBoundary => true;

  ui.Image? _snapshot;

  set snapshot(ui.Image? value) {
    if (identical(value, _snapshot)) {
      return;
    }
    _snapshot = value;
    markNeedsPaint();
  }

  void releaseSnapshot() {
    if (_snapshot == null) return;
    _snapshot = null;
    _snapshotSize = null;
    _origin = null;
    // The recorded overlay keeps its native image until its PictureLayer goes.
    // Child repaint boundaries retain their own layers for the next paint.
    layer?.removeAllChildren();
    markNeedsPaint();
  }

  Size? _snapshotSize;

  set snapshotSize(Size? value) {
    _snapshotSize = value;
  }

  Offset? _origin;

  set origin(Offset? value) {
    if (_origin == value) return;
    _origin = value;
    markNeedsPaint();
  }

  Animation<double> _progress;

  set progress(Animation<double> value) {
    if (identical(value, _progress)) {
      return;
    }
    if (attached) {
      _progress.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _progress = value;
    markNeedsPaint();
  }

  /// The frame on screen, fade included.
  ///
  /// The layer still holds it while the next frame builds; toImageSync
  /// asserts against a boundary that already needs paint.
  ui.Image? capture(double pixelRatio) {
    final layer = this.layer;
    if (!attached || !hasSize || layer is! OffsetLayer) {
      return null;
    }
    return layer.toImageSync(Offset.zero & size, pixelRatio: pixelRatio);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _progress.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final image = _snapshot;
    final weight = 1 - _progress.value;
    if (image == null || weight <= 0 || _snapshotSize != size) {
      return;
    }
    final rect = offset & size;
    final origin = _origin;
    if (origin != null) {
      final dx = math.max(origin.dx.abs(), (size.width - origin.dx).abs());
      final dy = math.max(origin.dy.abs(), (size.height - origin.dy).abs());
      final radius =
          math.sqrt(dx * dx + dy * dy) *
          Curves.easeOutCubic.transform(_progress.value);
      final outside = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect)
        ..addOval(Rect.fromCircle(center: offset + origin, radius: radius));
      // The new frame is already below. Replace only the area outside the
      // growing circle with the old frame, including its original alpha.
      context.canvas
        ..save()
        ..clipPath(outside)
        ..drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          rect,
          Paint()
            ..blendMode = BlendMode.src
            ..filterQuality = FilterQuality.low,
        )
        ..restore();
      return;
    }
    final fade = Color.fromRGBO(0, 0, 0, weight);
    // dstOut then plus mixes premultiplied pixels, so a translucent window
    // keeps its opacity through the fade where srcOver would raise it.
    context.canvas
      ..drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstOut
          ..color = fade,
      )
      ..drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        Paint()
          ..blendMode = BlendMode.plus
          ..color = fade
          ..filterQuality = FilterQuality.low,
      );
  }
}
