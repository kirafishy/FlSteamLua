import 'package:flutter/material.dart';

import 'context.dart';
import 'icons/icons.dart';

class FileDropOverlay extends StatelessWidget {
  const FileDropOverlay({
    super.key,
    required this.message,
    this.glyph = AppGlyphs.upload,
  });

  final String message;
  final Glyph glyph;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.primaryContainer.withValues(alpha: .95),
          border: Border.all(color: colorScheme.primary, width: 2),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlyphIcon(glyph, size: 44, color: colorScheme.primary),
              const SizedBox(height: 16),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
