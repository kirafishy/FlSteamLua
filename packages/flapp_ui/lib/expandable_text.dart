// Adapted from FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Text preview and expansion compose Prism's surfaces, selection and buttons.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

/// Selectable text with an expansion action only when the preview is cut short.
class ExpandableText extends StatefulWidget {
  const ExpandableText({
    super.key,
    required this.text,
    required this.expandLabel,
    required this.collapseLabel,
    this.collapsedLines = 5,
    this.style,
  });

  final String text;
  final String expandLabel;
  final String collapseLabel;
  final int collapsedLines;
  final TextStyle? style;

  @override
  State<ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<ExpandableText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? prism.AppTextStyle.subheadline.of(context);
    final duration = prism.BuildContextExtension(context)
        .motionDuration(prism.midDuration);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: widget.text,
            style: MediaQuery.boldTextOf(context)
                ? style.merge(const TextStyle(fontWeight: FontWeight.bold))
                : style,
          ),
          maxLines: widget.collapsedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            prism.SelectionArea(
              child: AnimatedSize(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: Text(
                  widget.text,
                  maxLines: _expanded ? null : widget.collapsedLines,
                  overflow: _expanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ),
            if (overflows)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Semantics(
                  expanded: _expanded,
                  child: prism.TextButton(
                    style: const prism.ButtonStyle(shape: prism.AppShape.full),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Text(
                          _expanded ? widget.collapseLabel : widget.expandLabel,
                        ),
                        AnimatedRotation(
                          turns: _expanded ? .5 : 0,
                          duration: duration,
                          curve: Curves.easeOutCubic,
                          child: const GlyphIcon(Glyphs.chevronDown, size: 18),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A titled text preview for descriptions and installation instructions.
class ExpandableTextCard extends StatelessWidget {
  const ExpandableTextCard({
    super.key,
    required this.title,
    required this.text,
    required this.expandLabel,
    required this.collapseLabel,
    this.collapsedLines = 6,
  });

  final String title;
  final String text;
  final String expandLabel;
  final String collapseLabel;
  final int collapsedLines;

  @override
  Widget build(BuildContext context) => prism.Card(
    inert: true,
    shape: prism.AppShape.xl,
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: prism.AppTextStyle.headline.of(context)),
        const SizedBox(height: 8),
        ExpandableText(
          text: text,
          expandLabel: expandLabel,
          collapseLabel: collapseLabel,
          collapsedLines: collapsedLines,
        ),
      ],
    ),
  );
}
