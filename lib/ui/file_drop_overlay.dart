// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'context.dart';
import 'icons/icons.dart';
import 'loading.dart';

class FileDropOverlay extends StatelessWidget {
  const FileDropOverlay({
    super.key,
    required this.message,
    this.glyph = AppGlyphs.upload,
    this.description,
    this.loading = false,
  });

  final String message;
  final Glyph glyph;
  final String? description;
  final bool loading;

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
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Semantics(
              liveRegion: loading,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loading)
                    CommonCircleLoading(size: 44, color: colorScheme.primary)
                  else
                    GlyphIcon(glyph, size: 44, color: colorScheme.primary),
                  const SizedBox(height: 16),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (description case final description?) ...[
                    const SizedBox(height: 8),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
