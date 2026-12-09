import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

class OnlineCover extends StatelessWidget {
  const OnlineCover({
    super.key,
    required this.url,
    this.height,
    this.fit = BoxFit.cover,
  });
  final String url;
  final double? height;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) {
    return flapp.AppImage(
      url: url,
      height: height,
      fit: fit,
      placeholderGlyph: flapp.AppGlyphs.photos,
    );
  }
}

String onlineFileSize(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
    : '${(bytes / 1024).toStringAsFixed(1)} KB';
