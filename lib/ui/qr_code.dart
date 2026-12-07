// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// QR 3.x constructor adapted for Dart 3.12. SPDX-License-Identifier: GPL-3.0-only
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import 'shape.dart';

/// Dark modules on white in both themes, including the standard quiet zone.
class QrCodeView extends StatelessWidget {
  const QrCodeView({super.key, required this.data, this.size = 240});

  final String data;
  final double size;
  static const _quietZone = 4;

  static QrCode? _encode(String data) {
    try {
      return QrCode.fromData(
        data: data,
        errorCorrectLevel: QrErrorCorrectLevel.M,
      );
    } on InputTooLongException {
      return null;
    }
  }

  static bool fits(String data) => _encode(data) != null;

  @override
  Widget build(BuildContext context) {
    final code = _encode(data);
    if (code == null) return SelectableText(data, textAlign: TextAlign.center);
    final image = QrImage(code);
    return Semantics(
      image: true,
      label: data,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: size),
        child: AspectRatio(
          aspectRatio: 1,
          child: DecoratedBox(
            decoration: const ShapeDecoration(
              shape: AppShape.md,
              color: Colors.white,
            ),
            child: CustomPaint(painter: _QrPainter(image)),
          ),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final module = size.shortestSide / (count + QrCodeView._quietZone * 2);
    final origin = module * QrCodeView._quietZone;
    final path = Path();
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (image.isDark(y, x)) {
          path.addRect(
            Rect.fromLTWH(
              origin + x * module,
              origin + y * module,
              module,
              module,
            ),
          );
        }
      }
    }
    canvas.drawPath(path, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.image != image;
}
