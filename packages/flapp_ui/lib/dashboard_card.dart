// Dashboard card vocabulary from FlClash
// 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7, with application-neutral data.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:material_new_shapes/material_new_shapes.dart';
import 'package:prism_ui/shapes/shapes.dart' as prism_shapes;

import 'icons.dart';

enum DashboardDensity {
  standard,
  compact,
  mobile;

  bool get isDesktop => this != mobile;
  bool get isCompact => this == compact;

  static DashboardDensity of(double width, {double height = double.infinity}) {
    if (width < 640) return mobile;
    if (width < 1040 || height < 824) return compact;
    return standard;
  }
}

class DashboardDensityScope extends InheritedWidget {
  const DashboardDensityScope({
    super.key,
    required this.density,
    required this.scale,
    required super.child,
  });

  final DashboardDensity density;
  final double scale;

  static DashboardDensityScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashboardDensityScope>();

  static DashboardDensity of(BuildContext context) =>
      _of(context)?.density ??
      DashboardDensity.of(MediaQuery.sizeOf(context).width);

  static double scaleOf(BuildContext context) => _of(context)?.scale ?? 1;

  @override
  bool updateShouldNotify(DashboardDensityScope oldWidget) =>
      density != oldWidget.density || scale != oldWidget.scale;
}

EdgeInsets dashboardCardPadding(DashboardDensity density) => switch (density) {
  DashboardDensity.standard => const EdgeInsets.symmetric(
    horizontal: 22,
    vertical: 20,
  ),
  DashboardDensity.compact => const EdgeInsets.symmetric(
    horizontal: 20,
    vertical: 16,
  ),
  DashboardDensity.mobile => const EdgeInsets.symmetric(
    horizontal: 20,
    vertical: 18,
  ),
};

class DashboardColors {
  const DashboardColors._({
    required this.page,
    required this.card,
    required this.tone,
    required this.tone2,
    required this.ok,
    required this.okContainer,
    required this.onOkContainer,
    required this.warn,
    required this.warnContainer,
    required this.onWarnContainer,
  });

  factory DashboardColors.of(BuildContext context) {
    final colorScheme = context.colorScheme;
    final card = SurfaceLevel.card.colorOf(colorScheme);
    return DashboardColors._(
      page: SurfaceLevel.page.colorOf(colorScheme),
      card: card,
      tone: SurfaceLevel.block.colorOf(colorScheme),
      tone2: SurfaceLevel.inset.colorOf(colorScheme),
      ok: colorScheme.success,
      okContainer: colorScheme.successContainer,
      onOkContainer: colorScheme.onSuccessContainer,
      warn: colorScheme.warning,
      warnContainer: colorScheme.warningContainer,
      onWarnContainer: colorScheme.onWarningContainer,
    );
  }

  final Color page;
  final Color card;
  final Color tone;
  final Color tone2;
  final Color ok;
  final Color okContainer;
  final Color onOkContainer;
  final Color warn;
  final Color warnContainer;
  final Color onWarnContainer;
}

abstract final class DashboardShadows {
  static List<BoxShadow> e1(BuildContext context) =>
      context.colorScheme.brightness == Brightness.dark
      ? const [
          BoxShadow(
            color: Color(0x80000000),
            offset: Offset(0, 1),
            blurRadius: 1,
          ),
          BoxShadow(
            color: Color(0x8c000000),
            offset: Offset(0, 10),
            blurRadius: 20,
            spreadRadius: -6,
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x0d000000),
            offset: Offset(0, 0.5),
            blurRadius: 1,
          ),
          BoxShadow(
            color: Color(0x0a000000),
            offset: Offset(0, 2),
            blurRadius: 5,
          ),
          BoxShadow(
            color: Color(0x17000000),
            offset: Offset(0, 12),
            blurRadius: 24,
            spreadRadius: -7,
          ),
        ];
}

abstract final class DashboardText {
  static TextStyle cardTitle(BuildContext context) => AppTextStyle.footnote
      .of(context, emphasized: true)
      .copyWith(color: context.colorScheme.onSurfaceVariant);

  static TextStyle label(BuildContext context, {Color? color}) => AppTextStyle
      .caption1
      .of(context)
      .copyWith(
        color: color ?? context.colorScheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle figure(BuildContext context, AppTextStyle style) => style
      .of(context, emphasized: true)
      .copyWith(
        letterSpacing: -0.02 * style.size,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle rowTitle(BuildContext context) =>
      AppTextStyle.subheadline.of(context, emphasized: true);
}

class DashboardCard extends StatelessWidget {
  const DashboardCard({
    super.key,
    this.padding,
    this.onTap,
    this.semanticLabel,
    this.clipBehavior = Clip.none,
    required this.child,
  });

  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Clip clipBehavior;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final density = DashboardDensityScope.of(context);
    const shape = AppShape.xxl;
    final content = Padding(
      padding: padding ?? dashboardCardPadding(density),
      child: child,
    );
    return Semantics(
      container: true,
      label: semanticLabel,
      child: Container(
        clipBehavior: clipBehavior,
        decoration: ShapeDecoration(
          color: DashboardColors.of(context).card,
          shape: shape,
          shadows: DashboardShadows.e1(context),
        ),
        child: SurfaceScope(
          level: SurfaceLevel.card,
          child: PressSurface(
            fill: Colors.transparent,
            shape: shape,
            onPressed: onTap,
            inert: onTap == null,
            clipsChild: clipBehavior != Clip.none,
            child: content,
          ),
        ),
      ),
    );
  }
}

class DashboardCardHeader extends StatelessWidget {
  const DashboardCardHeader({
    super.key,
    this.glyph,
    required this.title,
    this.leading = const [],
    this.trailing = const [],
    this.chevron = false,
  });

  static const height = 24.0;
  static const glyphSize = 18.0;

  final Glyph? glyph;
  final String title;
  final List<Widget> leading;
  final List<Widget> trailing;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final style = AppTextStyle.footnote
        .of(context, emphasized: true)
        .copyWith(color: colorScheme.onSurfaceVariant);
    final start = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        ...leading,
      ],
    );
    return SizedBox(
      height: height * MediaQuery.textScalerOf(context).scale(14) / 14,
      child: Row(
        spacing: 8,
        children: [
          if (glyph case final glyph?)
            GlyphIcon(
              glyph,
              size: glyphSize,
              color: colorScheme.onSurfaceVariant,
            ),
          Expanded(
            child: Row(
              children: [
                Expanded(child: start),
                if (trailing.isNotEmpty || chevron)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      ...trailing,
                      if (chevron)
                        GlyphIcon(
                          AppGlyphs.chevronForward,
                          size: 18,
                          color: colorScheme.onSurfaceVariant,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class DashboardBlock extends StatelessWidget {
  const DashboardBlock({
    super.key,
    required this.radius,
    this.color,
    this.padding = EdgeInsets.zero,
    this.onTap,
    this.semanticLabel,
    required this.child,
  });

  final double radius;
  final Color? color;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = AppShape.all(radius);
    final content = Padding(padding: padding, child: child);
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: SurfaceScope(
        level: SurfaceLevel.block,
        child: PressSurface(
          fill: color ?? DashboardColors.of(context).tone,
          shape: shape,
          onPressed: onTap,
          inert: onTap == null,
          child: content,
        ),
      ),
    );
  }
}

class ShapeBadge extends StatelessWidget {
  const ShapeBadge({
    super.key,
    required this.shape,
    required this.color,
    required this.size,
    this.rotation = 0,
    this.ring,
    this.child,
  });

  final ShapeBadgeKind shape;
  final Color color;
  final double size;
  final double rotation;
  final BorderSide? ring;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: ShapePainter(
      path: shapePathOf(shape),
      color: color,
      rotation: rotation,
      ring: ring,
    ),
    child: SizedBox.square(
      dimension: size,
      child: child == null ? null : Center(child: child),
    ),
  );
}

enum ShapeBadgeKind { cookie12Sided, cookie4Sided, flower, puffy }

final _shapePaths = <ShapeBadgeKind, Path>{};

Path shapePathOf(ShapeBadgeKind shape) => _shapePaths.putIfAbsent(
  shape,
  () => switch (shape) {
    ShapeBadgeKind.cookie12Sided =>
      prism_shapes.MaterialShapes.cookie12Sided.toPath(),
    ShapeBadgeKind.cookie4Sided => MaterialShapes.cookie4Sided.toPath(),
    ShapeBadgeKind.flower => MaterialShapes.flower.toPath(),
    ShapeBadgeKind.puffy => MaterialShapes.puffy.toPath(),
  },
);

class ShapePainter extends CustomPainter {
  const ShapePainter({
    required this.path,
    required this.color,
    this.rotation = 0,
    this.ring,
  });

  final Path path;
  final Color color;
  final double rotation;
  final BorderSide? ring;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..rotate(rotation)
      ..scale(size.width, size.height)
      ..translate(-0.5, -0.5)
      ..drawPath(path, Paint()..color = color);
    if (ring case final ring?) {
      _strokeUnitShape(canvas, path, size.width, ring);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ShapePainter oldDelegate) =>
      oldDelegate.path != path ||
      oldDelegate.color != color ||
      oldDelegate.rotation != rotation ||
      oldDelegate.ring != ring;
}

void _strokeUnitShape(
  Canvas canvas,
  Path path,
  double extent,
  BorderSide side,
) {
  final scale = 1 + side.width * side.strokeAlign / extent;
  canvas
    ..save()
    ..translate(0.5, 0.5)
    ..scale(scale)
    ..translate(-0.5, -0.5)
    ..drawPath(path, side.toPaint()..strokeWidth = side.width / extent / scale)
    ..restore();
}

enum DashboardChipTone { idle, ok, warn }

class DashboardChip extends StatelessWidget {
  const DashboardChip({
    super.key,
    required this.label,
    this.tone = DashboardChipTone.idle,
    this.dot = false,
  });

  final String label;
  final DashboardChipTone tone;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final colors = DashboardColors.of(context);
    final (background, foreground) = switch (tone) {
      DashboardChipTone.idle => (colors.tone, colorScheme.onSurfaceVariant),
      DashboardChipTone.ok => (colors.okContainer, colors.onOkContainer),
      DashboardChipTone.warn => (colors.warnContainer, colors.onWarnContainer),
    };
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: ShapeDecoration(color: background, shape: AppShape.full),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (dot)
            DecoratedBox(
              decoration: ShapeDecoration(
                color: foreground,
                shape: AppShape.circle,
              ),
              child: const SizedBox.square(dimension: 6),
            ),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}

class DashboardSwitchRow extends StatelessWidget {
  const DashboardSwitchRow({
    super.key,
    required this.glyph,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.iconSize = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.radius = AppCorner.lg,
    this.color,
    this.showIcon = true,
    this.onTap,
  });

  final Glyph glyph;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final double iconSize;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;
  final bool showIcon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return DashboardBlock(
      radius: radius,
      color: color,
      padding: padding,
      onTap: onTap ?? (onChanged == null ? null : () => onChanged!(!value)),
      semanticLabel: title,
      child: Row(
        spacing: 12,
        children: [
          if (showIcon)
            AnimatedContainer(
              duration: context.motionDuration(
                const Duration(milliseconds: 220),
              ),
              width: iconSize,
              height: iconSize,
              decoration: ShapeDecoration(
                color: value
                    ? colorScheme.primary
                    : colorScheme.surfaceContainerLowest,
                shape: value ? AppShape.sm : AppShape.circle,
              ),
              child: Center(
                child: GlyphIcon(
                  glyph,
                  size: iconSize * 0.5,
                  color: value
                      ? colorScheme.onPrimary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                if (subtitle case final subtitle?)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: Switch.trackWidth,
            height: Switch.trackHeight,
            child: OverflowBox(
              alignment: Alignment.center,
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: Switch(
                value: value,
                onChanged: onChanged,
                semanticLabel: title,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DashboardIconButton extends StatelessWidget {
  const DashboardIconButton({
    super.key,
    required this.glyph,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.selectedBackgroundColor,
    this.selectedForegroundColor,
    this.icon,
    this.iconSize = 18,
  });

  final Glyph glyph;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? selectedBackgroundColor;
  final Color? selectedForegroundColor;
  final Widget? icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final background = selectedBackgroundColor ?? colors.primary;
    final foreground = selectedForegroundColor ?? colors.onPrimary;
    final buttonTheme = ButtonTheme.of(context).icon;
    final buttonSize =
        buttonTheme?.fixedSize ??
        buttonTheme?.minimumSize ??
        const Size.square(40);
    return SizedBox(
      width: buttonSize.width,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        isSelected: selected,
        iconSize: iconSize,
        style: ButtonStyle.from(
          padding: EdgeInsets.zero,
          minimumSize: buttonSize,
          fixedSize: buttonSize,
          tapTargetSize: buttonTheme?.tapTargetSize ?? TapTargetSize.shrinkWrap,
          backgroundColor: selected ? background : Colors.transparent,
          disabledBackgroundColor: selected ? background : Colors.transparent,
          foregroundColor: selected ? foreground : colors.onSurfaceVariant,
          disabledForegroundColor: selected
              ? foreground.withValues(alpha: .38)
              : null,
          shape: AppShape.full,
        ),
        icon: icon ?? GlyphIcon(glyph, size: iconSize),
      ),
    );
  }
}

String dashboardCount(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
