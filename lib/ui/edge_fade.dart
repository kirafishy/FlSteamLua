// ignore: deprecated_member_use
import 'package:flutter/material.dart';

enum FadeEdgeSide { top, bottom, both, right }

/// Fades the edge of its child into the underlying surface.
class FadeEdge extends StatelessWidget {
  const FadeEdge({
    super.key,
    required this.child,
    this.extent = 24,
    this.side = FadeEdgeSide.top,
  });

  final Widget child;
  final double extent;
  final FadeEdgeSide side;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final horizontal = side == FadeEdgeSide.right;
        final length = horizontal ? bounds.width : bounds.height;
        final fraction = length <= 0
            ? 0.0
            : (extent / length).clamp(
                0.0,
                side == FadeEdgeSide.both ? 0.5 : 1.0,
              );
        if (fraction <= 0) {
          return const LinearGradient(
            colors: [Colors.white, Colors.white],
          ).createShader(bounds);
        }
        return LinearGradient(
          begin: horizontal ? Alignment.centerLeft : Alignment.topCenter,
          end: horizontal ? Alignment.centerRight : Alignment.bottomCenter,
          colors: switch (side) {
            FadeEdgeSide.top => const [Colors.transparent, Colors.white],
            FadeEdgeSide.bottom ||
            FadeEdgeSide.right => const [Colors.white, Colors.transparent],
            FadeEdgeSide.both => const [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
          },
          stops: switch (side) {
            FadeEdgeSide.top => [0, fraction],
            FadeEdgeSide.bottom || FadeEdgeSide.right => [1 - fraction, 1],
            FadeEdgeSide.both => [0, fraction, 1 - fraction, 1],
          },
        ).createShader(bounds);
      },
      child: child,
    );
  }
}
