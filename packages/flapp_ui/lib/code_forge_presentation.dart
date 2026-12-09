import 'package:code_forge/code_forge.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'icons.dart';
import 'l10n.dart';
import 'markdown.dart';
import 'palette.dart';

/// Renders CodeForge's editor affordances with the shared UI components.
class FlappCodeForgePresentation implements CodeForgePresentation {
  const FlappCodeForgePresentation();

  @override
  Widget buildSurface(
    BuildContext context, {
    required Widget child,
    Color? color,
    ShapeBorder? shape,
    EdgeInsetsGeometry? margin,
    Color? surfaceTintColor,
    double? elevation,
  }) {
    final surface = prism.Surface(
      color: color ?? prism.Theme.of(context).colorScheme.surface,
      shape: shape,
      elevation: elevation ?? 0,
      child: child,
    );
    return margin == null ? surface : Padding(padding: margin, child: surface);
  }

  @override
  Widget buildAction(
    BuildContext context, {
    required Widget child,
    required VoidCallback onPressed,
    String? tooltip,
    BorderRadius? borderRadius,
    Color? hoverColor,
    Color? focusColor,
    Color? splashColor,
  }) {
    final action = prism.PressSurface(
      fill: const Color(0x00000000),
      shape: prism.AppShape.of(borderRadius ?? prism.AppRadius.sm),
      look: prism.PressLook.tint,
      ringColor: focusColor,
      inkColor: splashColor,
      onPressed: onPressed,
      child: child,
    );
    return tooltip == null
        ? action
        : prism.Tooltip(message: tooltip, child: action);
  }

  @override
  Widget buildMarkdown(
    BuildContext context, {
    required String data,
    required TextStyle textStyle,
    required Map<String, TextStyle> syntaxTheme,
    required String language,
    Color? codeBackgroundColor,
    Color? codeBorderColor,
  }) => FlappMarkdown(
    data: data,
    textStyle: textStyle,
    syntaxTheme: syntaxTheme,
    language: language,
    codeBackgroundColor: codeBackgroundColor,
    codeBorderColor: codeBorderColor,
  );

  @override
  Future<Color?> pickColor(
    BuildContext context, {
    required Color initialColor,
  }) => prism.showFloatingDialog<Color>(
    context: context,
    child: _EditorColorDialog(initialColor: initialColor),
  );

  @override
  Widget buildGlyph(
    BuildContext context,
    CodeForgeGlyph glyph, {
    Color? color,
    double? size,
  }) => GlyphIcon(
    switch (glyph) {
      CodeForgeGlyph.cut => Glyphs.cut,
      CodeForgeGlyph.copy => Glyphs.copy,
      CodeForgeGlyph.paste => Glyphs.paste,
      CodeForgeGlyph.selectAll => Glyphs.selectAll,
      CodeForgeGlyph.error => AppGlyphs.error,
      CodeForgeGlyph.warning => AppGlyphs.warning,
      CodeForgeGlyph.info || CodeForgeGlyph.hint => AppGlyphs.info,
      CodeForgeGlyph.check => Glyphs.check,
      CodeForgeGlyph.close => Glyphs.close,
      CodeForgeGlyph.lightbulb => AppGlyphs.wrench,
      CodeForgeGlyph.foldPrevious => AppGlyphs.chevronUp,
    },
    color: color,
    size: size,
  );

  @override
  Widget buildCompletionGlyph(
    BuildContext context,
    CompletionItemType type, {
    Color? color,
    double? size,
  }) => GlyphIcon(
    switch (type) {
      CompletionItemType.text => AppGlyphs.font,
      CompletionItemType.method ||
      CompletionItemType.function ||
      CompletionItemType.constructor ||
      CompletionItemType.typeParameter => AppGlyphs.code,
      CompletionItemType.field ||
      CompletionItemType.variable ||
      CompletionItemType.property => AppGlyphs.sliders,
      CompletionItemType.class_ ||
      CompletionItemType.struct => AppGlyphs.layers,
      CompletionItemType.interface => AppGlyphs.puzzle,
      CompletionItemType.module ||
      CompletionItemType.folder => AppGlyphs.resources,
      CompletionItemType.unit ||
      CompletionItemType.value_ => AppGlyphs.textSize,
      CompletionItemType.enum_ => AppGlyphs.appsList,
      CompletionItemType.keyword => AppGlyphs.key,
      CompletionItemType.snippet => AppGlyphs.rules,
      CompletionItemType.color => AppGlyphs.palette,
      CompletionItemType.file => AppGlyphs.profiles,
      CompletionItemType.reference => AppGlyphs.link,
      CompletionItemType.enumMember => AppGlyphs.listAdd,
      CompletionItemType.constant => AppGlyphs.lock,
      CompletionItemType.event => AppGlyphs.bolt,
      CompletionItemType.operator => AppGlyphs.swap,
    },
    color: color ?? completionItemColors[type],
    size: size,
  );
}

class _EditorColorDialog extends StatefulWidget {
  const _EditorColorDialog({required this.initialColor});

  final Color initialColor;

  @override
  State<_EditorColorDialog> createState() => _EditorColorDialogState();
}

class _EditorColorDialogState extends State<_EditorColorDialog> {
  late final _rgb = ValueNotifier(widget.initialColor.withValues(alpha: 1));
  late double _alpha = widget.initialColor.a;

  Color get _color => _rgb.value.withValues(alpha: _alpha);

  @override
  void dispose() {
    _rgb.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = FlappLocalizations.of(context);
    final uiLabels = prism.UiLocalizations.of(context);
    return prism.AlertDialog(
      title: labels.color,
      actions: [
        prism.TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(uiLabels.cancel),
        ),
        prism.TextButton(
          onPressed: () => Navigator.pop(context, _color),
          child: Text(uiLabels.submit),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Palette(controller: _rgb),
          ValueListenableBuilder(
            valueListenable: _rgb,
            builder: (context, color, _) => HexColorField(
              color: color,
              onChanged: (value) => _rgb.value = value,
            ),
          ),
          Text(
            '${labels.opacity} ${(_alpha * 100).round()}%',
            style: prism.AppTextStyle.subheadline.of(context),
          ),
          Semantics(
            label: labels.opacity,
            child: prism.Slider(
              value: _alpha,
              label: '${(_alpha * 100).round()}%',
              onChanged: (value) => setState(() => _alpha = value),
            ),
          ),
        ],
      ),
    );
  }
}
