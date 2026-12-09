import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/icons/icons.dart';

import 'icons.dart';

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
        decoration: ShapeDecoration(
          color: colorScheme.primaryContainer.withValues(alpha: .95),
          shape: AppShape.md.copyWith(
            side: BorderSide(color: colorScheme.primary, width: 2),
          ),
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
                    ActivityIndicator(size: 44, color: colorScheme.primary)
                  else
                    GlyphIcon(glyph, size: 44, color: colorScheme.primary),
                  const SizedBox(height: 16),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: AppTextStyle.title3.of(context),
                  ),
                  if (description case final description?) ...[
                    const SizedBox(height: 8),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(color: colorScheme.onPrimaryContainer),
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
