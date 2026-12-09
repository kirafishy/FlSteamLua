// FlClash-style inline status notice. SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/icons/icons.dart';

import 'feedback.dart';
import 'icons.dart';

class CommonNotice extends StatelessWidget {
  const CommonNotice({
    super.key,
    required this.message,
    this.level = MessageLevel.error,
  });

  final String message;
  final MessageLevel level;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final (background, foreground, glyph) = switch (level) {
      MessageLevel.info => (
        colorScheme.surfaceContainerHigh,
        colorScheme.onSurface,
        AppGlyphs.info,
      ),
      MessageLevel.success => (
        colorScheme.successContainer,
        colorScheme.onSuccessContainer,
        AppGlyphs.checkCircle,
      ),
      MessageLevel.warning => (
        colorScheme.warningContainer,
        colorScheme.onWarningContainer,
        AppGlyphs.warning,
      ),
      MessageLevel.error => (
        colorScheme.errorContainer,
        colorScheme.onErrorContainer,
        AppGlyphs.error,
      ),
    };
    return DecoratedBox(
      decoration: ShapeDecoration(color: background, shape: AppShape.md),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlyphIcon(glyph, size: 20, color: foreground),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: AppTextStyle.body
                    .of(context)
                    .copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
