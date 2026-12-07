// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import 'icons/glyph.dart';

/// Renders the single-path Steam SVG supplied for the desktop caption.
class SteamLogo extends StatelessWidget {
  const SteamLogo({super.key, required this.color, this.size = 16});

  final Color color;
  final double size;
  static final Future<Path> _path = _loadPath();

  static Future<Path> _loadPath() async {
    final document = XmlDocument.parse(
      await rootBundle.loadString('assets/branding/steam.svg'),
    );
    return GlyphPath(
      document.findAllElements('path').single.getAttribute('d')!,
      solid: true,
    ).path;
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: FutureBuilder<Path>(
      future: _path,
      builder: (context, snapshot) => snapshot.hasData
          ? CustomPaint(painter: _SteamLogoPainter(snapshot.data!, color))
          : const SizedBox.expand(),
    ),
  );
}

class _SteamLogoPainter extends CustomPainter {
  const _SteamLogoPainter(this.path, this.color);
  final Path path;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 1024, size.height / 1024);
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SteamLogoPainter oldDelegate) =>
      oldDelegate.path != path || oldDelegate.color != color;
}
