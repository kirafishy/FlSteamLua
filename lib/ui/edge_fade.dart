import 'package:flutter/material.dart';

enum FadeEdgeSide { top, bottom, both }

/// Fades a scrolling surface where it meets a fixed header or footer.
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
        final fraction = bounds.height <= 0
            ? 0.0
            : (extent / bounds.height).clamp(
                0.0,
                side == FadeEdgeSide.both ? 0.5 : 1.0,
              );
        if (fraction <= 0) {
          return const LinearGradient(
            colors: [Colors.white, Colors.white],
          ).createShader(bounds);
        }
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: switch (side) {
            FadeEdgeSide.top => const [Colors.transparent, Colors.white],
            FadeEdgeSide.bottom => const [Colors.white, Colors.transparent],
            FadeEdgeSide.both => const [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
          },
          stops: switch (side) {
            FadeEdgeSide.top => [0, fraction],
            FadeEdgeSide.bottom => [1 - fraction, 1],
            FadeEdgeSide.both => [0, fraction, 1 - fraction, 1],
          },
        ).createShader(bounds);
      },
      child: child,
    );
  }
}
