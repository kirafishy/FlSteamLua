// Uses FlClash motion and shape primitives at 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Horizontal page notices keep their content at its final size while revealing.
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:ui' show lerpDouble;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'context.dart';
import 'motion.dart';
import 'shape.dart';

typedef NoticeClose = Future<void> Function();

final _noticeExpansion = SpringCurve(
  SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 340),
  ),
  seconds: .34,
);

/// A page-width notification that opens from a persistent toolbar control.
/// It uses no route or modal barrier, so the page remains interactive.
class ToolbarNotice extends StatefulWidget {
  const ToolbarNotice({
    super.key,
    required this.targetBuilder,
    required this.noticeBuilder,
    required this.boundsOf,
    required this.color,
    this.duration = const Duration(seconds: 6),
  });

  final Widget Function(VoidCallback toggle, bool expanded) targetBuilder;
  final Widget Function(BuildContext context, NoticeClose close) noticeBuilder;
  final Rect? Function() boundsOf;
  final Color color;
  final Duration duration;

  @override
  State<ToolbarNotice> createState() => _ToolbarNoticeState();
}

class _ToolbarNoticeState extends State<ToolbarNotice>
    with SingleTickerProviderStateMixin {
  final _overlay = OverlayPortalController();
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
    reverseDuration: const Duration(milliseconds: 300),
  );
  Timer? _timer;
  bool _active = true;
  bool _painted = false;
  bool _openedAutomatically = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = TickerMode.valuesOf(context).enabled;
    _motion.duration = context.motionDuration(
      const Duration(milliseconds: 450),
    );
    _motion.reverseDuration = context.motionDuration(
      const Duration(milliseconds: 300),
    );
    if (!_active) {
      _timer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_active) {
          _motion.value = 0;
          _overlay.hide();
        }
      });
    } else if (_painted && !_openedAutomatically) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sourcePainted());
    }
  }

  void _sourcePainted() {
    if (!mounted) return;
    _painted = true;
    if (!_active || _openedAutomatically) return;
    _openedAutomatically = true;
    _open();
  }

  void _open() {
    if (!_active || !_painted) return;
    _timer?.cancel();
    _overlay.show();
    setState(() {});
    _motion.forward();
    _timer = Timer(widget.duration, _close);
  }

  Future<void> _close() async {
    _timer?.cancel();
    try {
      await _motion.reverse().orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted && _motion.isDismissed) {
      _overlay.hide();
      setState(() {});
    }
  }

  void _toggle() => _overlay.isShowing ? unawaited(_close()) : _open();

  @override
  void dispose() {
    _timer?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _overlay,
    overlayChildBuilder: (context, info) {
      final target = widget.boundsOf();
      if (target == null) return const SizedBox.shrink();
      final anchor = MatrixUtils.transformRect(
        info.childPaintTransform,
        Offset.zero & info.childSize,
      );
      return Positioned(
        left: target.left,
        top: target.top,
        width: target.width,
        child: _NoticeReveal(
          animation: _motion,
          anchor: anchor.shift(-target.topLeft),
          color: widget.color,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: target.height),
            child: Material(
              type: MaterialType.transparency,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: context.colorScheme.onErrorContainer),
                child: widget.noticeBuilder(context, _close),
              ),
            ),
          ),
        ),
      );
    },
    child: _NoticePaintObserver(
      onPainted: _sourcePainted,
      child: widget.targetBuilder(_toggle, _overlay.isShowing),
    ),
  );
}

class _NoticePaintObserver extends SingleChildRenderObjectWidget {
  const _NoticePaintObserver({required this.onPainted, required super.child});
  final VoidCallback onPainted;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNoticePaintObserver(onPainted);
}

class _RenderNoticePaintObserver extends RenderProxyBox {
  _RenderNoticePaintObserver(this.onPainted);
  final VoidCallback onPainted;
  bool _reported = false;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (_reported) return;
    _reported = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onPainted();
    });
  }
}

class _NoticeReveal extends SingleChildRenderObjectWidget {
  const _NoticeReveal({
    required this.animation,
    required this.anchor,
    required this.color,
    required super.child,
  });
  final Animation<double> animation;
  final Rect anchor;
  final Color color;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNoticeReveal(animation, anchor, color);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderNoticeReveal renderObject,
  ) {
    renderObject
      ..anchor = anchor
      ..color = color;
  }
}

class _RenderNoticeReveal extends RenderProxyBox {
  _RenderNoticeReveal(this.animation, this._anchor, this._color);
  final Animation<double> animation;
  Rect _anchor;
  Color _color;

  set anchor(Rect value) {
    if (_anchor == value) return;
    _anchor = value;
    markNeedsPaint();
  }

  set color(Color value) {
    if (_color == value) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    animation.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    animation.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  Rect get paintBounds => super.paintBounds.expandToInclude(_anchor);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      animation.value >= .8 && super.hitTest(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    final value = animation.value;
    final horizontal = _noticeExpansion.transform(
      (value / .72).clamp(0.0, 1.0),
    );
    final vertical = const Interval(
      .4,
      1,
      curve: Curves.easeOutCubic,
    ).transform(value);
    final contentOpacity = const Interval(
      .62,
      1,
      curve: Curves.easeOut,
    ).transform(value);
    final target = Offset.zero & size;
    final origin = Offset.lerp(_anchor.topLeft, target.topLeft, horizontal)!;
    final rect = Rect.fromLTWH(
      origin.dx,
      origin.dy,
      lerpDouble(_anchor.width, target.width, horizontal)!,
      lerpDouble(_anchor.height, target.height, vertical)!,
    ).shift(offset);
    final radius = lerpDouble(
      _anchor.shortestSide / 2,
      AppCorner.md,
      vertical,
    )!;
    context.canvas.drawPath(
      AppShape.all(radius).getOuterPath(rect),
      Paint()..color = _color,
    );
    if (contentOpacity == 0) return;
    context.pushClipPath(
      true,
      offset,
      rect.shift(-offset),
      AppShape.all(radius).getOuterPath(rect.shift(-offset)),
      (context, offset) => context.pushOpacity(
        offset,
        Color.getAlphaFromOpacity(contentOpacity),
        super.paint,
      ),
    );
  }
}
