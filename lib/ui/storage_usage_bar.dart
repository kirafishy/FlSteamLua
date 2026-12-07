// Shared capacity bar extracted from DataManagementPage; preserves its rendering.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class StorageUsageBar extends StatelessWidget {
  const StorageUsageBar({super.key, required this.segments, this.emptyColor});

  final List<({Color color, int bytes})> segments;
  final Color? emptyColor;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 12,
    child: CustomPaint(
      painter: _StorageBarPainter(
        segments: segments,
        emptyColor:
            emptyColor ?? Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
    ),
  );
}

class _StorageBarPainter extends CustomPainter {
  _StorageBarPainter({required this.segments, required this.emptyColor});

  final List<({Color color, int bytes})> segments;
  final Color emptyColor;

  static const _gap = 3.0;
  static const _minimumWidth = 10.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final radius = Radius.circular(size.height / 2);
    final total = segments.fold<int>(0, (sum, segment) => sum + segment.bytes);
    if (segments.isEmpty || total <= 0) {
      paint.color = emptyColor;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, radius),
        paint,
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
      widths[widest] = (widths[widest] - deficit).clamp(
        _minimumWidth,
        double.infinity,
      );
    }
    var x = 0.0;
    for (var index = 0; index < segments.length; index++) {
      paint.color = segments[index].color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 0, widths[index], size.height),
          radius,
        ),
        paint,
      );
      x += widths[index] + _gap;
    }
  }

  @override
  bool shouldRepaint(_StorageBarPainter oldDelegate) =>
      oldDelegate.segments != segments || oldDelegate.emptyColor != emptyColor;
}
