// A segmented capacity bar with a visible minimum for small categories.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/shape.dart';
import 'package:prism_ui/surface.dart';
import 'package:prism_ui/theme_data.dart';

class StorageUsageBar extends StatelessWidget {
  const StorageUsageBar({super.key, required this.segments, this.emptyColor});

  final List<({Color color, int bytes})> segments;
  final Color? emptyColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 12,
      child: CustomPaint(
        painter: _StorageBarPainter(
          segments: segments,
          emptyColor:
              emptyColor ??
              SurfaceLevel.inset.colorOf(Theme.of(context).colorScheme),
        ),
      ),
    );
  }
}

class _StorageBarPainter extends CustomPainter {
  const _StorageBarPainter({required this.segments, required this.emptyColor});

  final List<({Color color, int bytes})> segments;
  final Color emptyColor;

  static const _gap = 3.0;
  static const _minimumWidth = 10.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final total = segments.fold<int>(0, (sum, segment) => sum + segment.bytes);
    if (segments.isEmpty || total <= 0) {
      canvas.drawPath(
        AppShape.full.getOuterPath(Offset.zero & size),
        paint..color = emptyColor,
      );
      return;
    }
    final usable = (size.width - _gap * (segments.length - 1)).clamp(
      0.0,
      double.infinity,
    );
    final widths = [
      for (final segment in segments) usable * segment.bytes / total,
    ];
    var deficit = 0.0;
    for (var index = 0; index < widths.length; index++) {
      if (widths[index] < _minimumWidth) {
        deficit += _minimumWidth - widths[index];
        widths[index] = _minimumWidth;
      }
    }
    if (deficit > 0) {
      var widest = 0;
      for (var index = 1; index < widths.length; index++) {
        if (widths[index] > widths[widest]) widest = index;
      }
      widths[widest] = math.max(_minimumWidth, widths[widest] - deficit);
    }
    var x = 0.0;
    for (var index = 0; index < segments.length; index++) {
      paint.color = segments[index].color;
      final rect = Rect.fromLTWH(x, 0, widths[index], size.height);
      canvas.drawPath(AppShape.full.getOuterPath(rect), paint);
      x += widths[index] + _gap;
    }
  }

  @override
  bool shouldRepaint(_StorageBarPainter oldDelegate) =>
      oldDelegate.segments != segments || oldDelegate.emptyColor != emptyColor;
}
