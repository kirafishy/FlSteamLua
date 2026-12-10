import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart' as prism;
import 'package:prism_ui/prism_ui.dart' as prism;

/// A page action with Prism's press feedback and a fixed surface.
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    this.size = prism.TonalButtonSize.section,
    this.glyph,
    required this.label,
    required this.onPressed,
  });

  final prism.TonalButtonSize size;
  final prism.Glyph? glyph;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = prism.Theme.of(context).colorScheme;
    final grouped =
        context.dependOnInheritedWidgetOfExactType<_ActionButtonGroupScope>() !=
        null;
    final fill = grouped
        ? prism.Colors.transparent
        : prism.SurfaceContext(context).raisedSurfaceLevel.colorOf(colors);
    final glyph = this.glyph;
    return prism.ButtonTheme(
      data: prism.ButtonTheme.of(context).copyWith(
        filled: prism.ButtonStyle.from(
          backgroundColor: fill,
          disabledBackgroundColor: fill,
          foregroundColor: colors.onSurface,
          disabledForegroundColor: colors.onSurface.withValues(alpha: .38),
          minimumSize: Size.square(size.button),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          iconSize: size.icon,
          visualDensity: prism.VisualDensity.standard,
          tapTargetSize: prism.TapTargetSize.shrinkWrap,
          pressLook: prism.PressLook.tint,
          ringStandsOff: !grouped,
        ),
      ),
      child: glyph == null
          ? prism.FilledButton(onPressed: onPressed, child: Text(label))
          : prism.FilledButton.icon(
              onPressed: onPressed,
              icon: prism.GlyphIcon(glyph, fill: 1),
              label: Text(label),
            ),
    );
  }
}

/// A fixed action surface for pages that do not use a dragging press effect.
class ActionButtonGroup extends StatelessWidget {
  const ActionButtonGroup({
    super.key,
    this.size = prism.TonalButtonSize.bar,
    required this.children,
  });

  final prism.TonalButtonSize size;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = prism.Theme.of(context).colorScheme;
    return prism.Surface(
      color: prism.SurfaceContext(context).raisedSurfaceLevel.colorOf(colors),
      shape: prism.AppShape.full,
      child: _ActionButtonGroupScope(
        child: prism.ButtonTheme(
          data: prism.ButtonThemeData(
            icon: prism.ButtonStyle.from(
              backgroundColor: prism.Colors.transparent,
              disabledBackgroundColor: prism.Colors.transparent,
              foregroundColor: colors.onSurface,
              disabledForegroundColor: colors.onSurface.withValues(alpha: .38),
              fixedSize: Size.square(size.button),
              minimumSize: Size.square(size.button),
              padding: EdgeInsets.zero,
              iconSize: size.icon,
              visualDensity: prism.VisualDensity.standard,
              tapTargetSize: prism.TapTargetSize.shrinkWrap,
              pressLook: prism.PressLook.tint,
            ),
            filled: prism.ButtonStyle.from(
              backgroundColor: prism.Colors.transparent,
              disabledBackgroundColor: prism.Colors.transparent,
              foregroundColor: colors.onSurface,
              disabledForegroundColor: colors.onSurface.withValues(alpha: .38),
              minimumSize: Size.square(size.button),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              visualDensity: prism.VisualDensity.standard,
              tapTargetSize: prism.TapTargetSize.shrinkWrap,
              pressLook: prism.PressLook.tint,
            ),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

class _ActionButtonGroupScope extends InheritedWidget {
  const _ActionButtonGroupScope({required super.child});

  @override
  bool updateShouldNotify(_ActionButtonGroupScope oldWidget) => false;
}
