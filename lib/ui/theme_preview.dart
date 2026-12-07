// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Provider inputs are explicit; the miniature adapts the desktop FlSteamLua shell.
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:ui' show ImageFilter;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'context.dart';
import 'icons/icons.dart';
import 'list.dart';
import 'liquid_glass.dart';
import 'localization.dart';
import 'metrics.dart';
import 'selection_mark.dart';
import 'shape.dart';
import 'surface.dart';

enum MiniTabAnimation { slide, fade }

class Info {
  const Info({required this.label, this.glyph});

  final String label;
  final Glyph? glyph;
}

class InfoHeader extends StatelessWidget {
  const InfoHeader({super.key, required this.info, this.actions = const []});

  final Info info;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: baseInfoEdgeInsetsOf(context),
    child: Row(
      children: [
        Expanded(
          child: Row(
            spacing: 12,
            children: [
              if (info.glyph case final glyph?)
                GlyphIcon(glyph, color: context.colorScheme.onSurfaceVariant),
              Flexible(
                child: Text(
                  info.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.cardHeaderStyle,
                ),
              ),
            ],
          ),
        ),
        ...actions,
      ],
    ),
  );
}

class PreviewChoice<T> {
  const PreviewChoice({
    required this.value,
    required this.label,
    required this.pictogram,
  });

  final T value;
  final String label;
  final Widget pictogram;
}

class PreviewChoiceGroup<T> extends StatelessWidget {
  const PreviewChoiceGroup({
    super.key,
    required this.info,
    required this.choices,
    required this.value,
    required this.onChanged,
    this.keyBuilder,
  });

  final Info info;
  final List<PreviewChoice<T>> choices;
  final T value;
  final ValueChanged<T> onChanged;
  final Key? Function(T value)? keyBuilder;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InfoHeader(info: info),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: generateGroup([
            for (final choice in choices)
              DecorationListItem(
                key: keyBuilder?.call(choice.value),
                leading: ExcludeSemantics(child: choice.pictogram),
                title: Text(choice.label),
                isSelected: choice.value == value,
                trailing: choice.value == value ? const SelectionCheck() : null,
                onPressed: () => onChanged(choice.value),
              ),
          ]),
        ),
      ],
    );
  }
}

/// The whole desktop preview, scaled to the appearance choice's icon size.
class MiniScreenThumb extends StatelessWidget {
  const MiniScreenThumb({super.key, required this.screen});

  final Widget screen;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 48,
    height: 30,
    child: ClipRSuperellipse(
      borderRadius: AppRadius.xs,
      child: FittedBox(child: SizedBox(width: 640, height: 400, child: screen)),
    ),
  );
}

enum _MiniPage { dashboard, library, cloud, tools }

/// A text-free desktop sketch using this application's surface colors.
/// The four destinations exercise the selected page transition.
class MiniScreen extends StatelessWidget {
  const MiniScreen({
    super.key,
    required this.colorScheme,
    required this.floatingBar,
    this.liquidGlass = false,
    this.sidebarBlur = false,
    this.selected = 0,
    this.previous,
    this.progress = 1,
    this.tabAnimation = MiniTabAnimation.slide,
    this.onSelect,
  });

  static const int destinationCount = 4;
  static const double aspectRatio = 16 / 10;

  final ColorScheme colorScheme;
  final bool floatingBar;
  final bool liquidGlass;
  final bool sidebarBlur;
  final int selected;
  final int? previous;
  final double progress;
  final MiniTabAnimation tabAnimation;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final labels = [
      texts.dashboard,
      texts.library,
      texts.cloudSaves,
      texts.tools,
    ];
    final sketch = SizedBox.expand(
      child: CustomPaint(
        painter: _MiniScreenPainter(
          colorScheme: colorScheme,
          floatingBar: floatingBar,
          liquidGlass: liquidGlass,
          sidebarBlur: sidebarBlur,
          selected: selected,
          previous: previous,
          progress: progress,
          tabAnimation: tabAnimation,
        ),
      ),
    );
    final onSelect = this.onSelect;
    if (onSelect == null) return sketch;
    return LayoutBuilder(
      builder: (_, constraints) {
        final geometry = _MiniGeometry(
          constraints.biggest,
          floatingBar: floatingBar,
        );
        return Stack(
          children: [
            sketch,
            for (var i = 0; i < destinationCount; i++)
              Positioned.fromRect(
                rect: geometry.destination(i),
                child: Semantics(
                  button: true,
                  selected: selected == i,
                  label: labels[i],
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: ValueKey('theme-preview-destination-$i'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onSelect(i),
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

class MiniSplitScreen extends StatelessWidget {
  const MiniSplitScreen({super.key, required this.light, required this.dark});

  final Widget light;
  final Widget dark;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      light,
      ClipPath(clipper: _DiagonalClipper(), child: dark),
    ],
  );
}

class _DiagonalClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * .7, 0)
    ..lineTo(size.width, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(size.width * .3, size.height)
    ..close();

  @override
  bool shouldReclip(_DiagonalClipper oldClipper) => false;
}

class _MiniGeometry {
  _MiniGeometry(this.size, {required bool floatingBar})
    : unit = size.width / 64 {
    caption = Rect.fromLTWH(0, 0, size.width, unit * 2.4);
    final gap = floatingBar ? unit * .7 : 0.0;
    sidebar = Rect.fromLTRB(
      gap,
      caption.bottom + gap,
      unit * 14 - gap,
      size.height - gap,
    );
    page = Rect.fromLTRB(unit * 14, caption.bottom, size.width, size.height);
  }

  final Size size;
  final double unit;
  late final Rect caption;
  late final Rect sidebar;
  late final Rect page;

  Rect navigationRow(int index) => Rect.fromLTWH(
    sidebar.left + unit * .6,
    sidebar.top + unit * (5 + 4 * index),
    sidebar.width - unit * 1.2,
    unit * 3.2,
  );

  Rect footerRow(int index) => Rect.fromLTWH(
    sidebar.left + unit * .6,
    sidebar.bottom - unit * (4 * (2 - index)),
    sidebar.width - unit * 1.2,
    unit * 2.8,
  );

  Rect destination(int index) => navigationRow(index);
}

class _MiniScreenPainter extends CustomPainter {
  const _MiniScreenPainter({
    required this.colorScheme,
    required this.floatingBar,
    required this.liquidGlass,
    required this.sidebarBlur,
    required this.selected,
    required this.previous,
    required this.progress,
    required this.tabAnimation,
  });

  final ColorScheme colorScheme;
  final bool floatingBar;
  final bool liquidGlass;
  final bool sidebarBlur;
  final int selected;
  final int? previous;
  final double progress;
  final MiniTabAnimation tabAnimation;

  bool get _glass => floatingBar && liquidGlass;

  static void fill(Canvas canvas, Rect rect, Color color, ShapeBorder shape) {
    ShapeDecoration(color: color, shape: shape)
        .createBoxPainter(() {})
        .paint(canvas, rect.topLeft, ImageConfiguration(size: rect.size));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final g = _MiniGeometry(size, floatingBar: floatingBar);
    final ink = _PreviewInk(canvas, colorScheme, g.unit);
    canvas.drawRect(Offset.zero & size, Paint()..color = colorScheme.surface);
    if (sidebarBlur) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-.8, -.85),
            radius: 1.35,
            colors: [
              colorScheme.primary.withValues(alpha: .12),
              colorScheme.surface,
            ],
          ).createShader(Offset.zero & size),
      );
    }
    _paintPages(canvas, g, ink);
    _paintSidebar(canvas, g, ink);
    _paintCaption(canvas, g, ink);
    final border = Paint()
      ..color = colorScheme.outlineVariant.withValues(alpha: .6)
      ..strokeWidth = g.unit * .08
      ..style = PaintingStyle.stroke;
    canvas.drawRect((Offset.zero & size).deflate(g.unit * .04), border);
  }

  void _paintCaption(Canvas canvas, _MiniGeometry g, _PreviewInk ink) {
    canvas.drawRect(
      g.caption,
      Paint()..color = colorScheme.surfaceContainerLow,
    );
    final u = g.unit;
    ink.line(
      Rect.fromLTWH(1.2 * u, .9 * u, 5 * u, .55 * u),
      color: colorScheme.onSurfaceVariant.withValues(alpha: .45),
    );
    for (var i = 0; i < 3; i++) {
      ink.dot(
        Offset(g.size.width - (1.5 + i * 1.6) * u, g.caption.center.dy),
        .34 * u,
        color: ink.faint,
      );
    }
    canvas.drawLine(
      g.caption.bottomLeft,
      g.caption.bottomRight,
      Paint()
        ..color = colorScheme.outlineVariant.withValues(alpha: .5)
        ..strokeWidth = u * .07,
    );
  }

  void _paintSidebar(Canvas canvas, _MiniGeometry g, _PreviewInk ink) {
    final u = g.unit;
    final shape = floatingBar ? AppShape.all(u * 1.6) : AppShape.none;
    final background = sidebarBlur
        ? colorScheme.surfaceContainerLow.withValues(alpha: .65)
        : colorScheme.surfaceContainerLow;
    if (_glass) {
      final path = shape.getOuterPath(g.sidebar);
      final style = LiquidGlassStyle.pill(colorScheme);
      canvas
        ..save()
        ..clipPath(path)
        ..saveLayer(
          g.sidebar,
          Paint()
            ..imageFilter = ImageFilter.blur(sigmaX: u * .4, sigmaY: u * .4),
        );
      canvas.drawRect(
        g.sidebar,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colorScheme.primary.withValues(alpha: .14), background],
          ).createShader(g.sidebar),
      );
      canvas
        ..restore()
        ..drawPath(path, Paint()..color = style.tint)
        ..drawPath(
          path,
          Paint()
            ..color = colorScheme.outlineVariant.withValues(alpha: .5)
            ..style = PaintingStyle.stroke
            ..strokeWidth = u * .08,
        )
        ..restore();
    } else {
      fill(canvas, g.sidebar, background, shape);
    }
    if (!floatingBar) {
      canvas.drawLine(
        g.sidebar.topRight,
        g.sidebar.bottomRight,
        Paint()
          ..color = colorScheme.outlineVariant.withValues(alpha: .6)
          ..strokeWidth = u * .07,
      );
    }
    ink.line(
      Rect.fromLTWH(
        g.sidebar.left + u * 1.2,
        g.sidebar.top + u * 1.6,
        u * 6.8,
        u * .7,
      ),
      color: colorScheme.onSurface.withValues(alpha: .52),
    );
    for (var i = 0; i < MiniScreen.destinationCount; i++) {
      _navigation(ink, g.navigationRow(i), active: i == selected, index: i);
    }
    for (var i = 0; i < 2; i++) {
      _navigation(ink, g.footerRow(i), index: i + 1);
    }
  }

  void _navigation(
    _PreviewInk ink,
    Rect rect, {
    bool active = false,
    required int index,
  }) {
    final u = ink.unit;
    if (active) {
      ink.block(rect, colorScheme.primary.withValues(alpha: .1), radius: .8);
    }
    final color = active
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant.withValues(alpha: .55);
    ink.dot(Offset(rect.left + 1.3 * u, rect.center.dy), .5 * u, color: color);
    ink.line(
      Rect.fromLTWH(
        rect.left + 2.8 * u,
        rect.center.dy - .28 * u,
        (index.isEven ? 6 : 4.8) * u,
        .56 * u,
      ),
      color: color,
    );
  }

  void _paintPages(Canvas canvas, _MiniGeometry g, _PreviewInk ink) {
    canvas.drawRect(
      g.page,
      Paint()..color = SurfaceLevel.page.colorOf(colorScheme),
    );
    canvas.save();
    canvas.clipRect(g.page);
    final previous = this.previous;
    if (previous == null) {
      _paintPage(canvas, g, ink, selected, 0);
    } else if (tabAnimation == MiniTabAnimation.fade) {
      _paintPage(canvas, g, ink, previous, 0, opacity: 1 - progress);
      _paintPage(canvas, g, ink, selected, 0, opacity: progress);
    } else {
      final direction = previous > selected ? -1 : 1;
      _paintPage(
        canvas,
        g,
        ink,
        previous,
        -direction * g.page.width * progress,
      );
      _paintPage(
        canvas,
        g,
        ink,
        selected,
        direction * g.page.width * (1 - progress),
      );
    }
    canvas.restore();
  }

  void _paintPage(
    Canvas canvas,
    _MiniGeometry g,
    _PreviewInk ink,
    int index,
    double offset, {
    double opacity = 1,
  }) {
    if (opacity <= 0) return;
    canvas.saveLayer(
      g.page,
      Paint()..color = Colors.white.withValues(alpha: opacity),
    );
    canvas.translate(offset, 0);
    final content = Rect.fromLTRB(
      g.page.left + g.unit * 1.6,
      g.page.top + g.unit * 1.5,
      g.page.right - g.unit * 1.8,
      g.page.bottom - g.unit * 1.5,
    );
    _PageSketch(ink, content).paint(_MiniPage.values[index]);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MiniScreenPainter oldDelegate) =>
      oldDelegate.colorScheme != colorScheme ||
      oldDelegate.floatingBar != floatingBar ||
      oldDelegate.liquidGlass != liquidGlass ||
      oldDelegate.sidebarBlur != sidebarBlur ||
      oldDelegate.selected != selected ||
      oldDelegate.previous != previous ||
      oldDelegate.progress != progress ||
      oldDelegate.tabAnimation != tabAnimation;
}

class _PreviewInk {
  const _PreviewInk(this.canvas, this.colors, this.unit);
  final Canvas canvas;
  final ColorScheme colors;
  final double unit;

  Color get card => SurfaceLevel.card.colorOf(colors);
  Color get faint => colors.onSurfaceVariant.withValues(alpha: .16);
  Color get muted => colors.onSurfaceVariant.withValues(alpha: .4);
  Color get strong => colors.onSurface.withValues(alpha: .65);

  void block(Rect rect, Color color, {double radius = 1.4}) =>
      _MiniScreenPainter.fill(canvas, rect, color, AppShape.all(unit * radius));

  void dot(Offset center, double radius, {Color? color}) =>
      canvas.drawCircle(center, radius, Paint()..color = color ?? muted);

  void line(Rect rect, {Color? color}) =>
      block(rect, color ?? muted, radius: 100);
}

/// Abstract surfaces and marks preview the theme without miniature UI copy.
class _PageSketch {
  _PageSketch(this.ink, this.content);
  final _PreviewInk ink;
  final Rect content;
  double get width => content.width / ink.unit;
  ColorScheme get colors => ink.colors;

  Rect r(double x, double y, double w, double h) => Rect.fromLTWH(
    content.left + x * ink.unit,
    content.top + y * ink.unit,
    w * ink.unit,
    h * ink.unit,
  );

  void paint(_MiniPage page) {
    ink.line(r(.2, 1, 12, 1), color: ink.strong);
    ink.dot(
      r(width - 2.8, .2, 2.8, 2.8).center,
      1.4 * ink.unit,
      color: ink.card,
    );
    ink.dot(r(width - 2.8, .2, 2.8, 2.8).center, .3 * ink.unit);
    switch (page) {
      case _MiniPage.dashboard:
        _dashboard(5);
      case _MiniPage.library:
        _library(5);
      case _MiniPage.cloud:
        _cloud(5);
      case _MiniPage.tools:
        _tools(5);
    }
  }

  void _dashboard(double top) {
    ink.block(r(0, top, width, 9.3), ink.card);
    ink.line(r(1.5, top + 1.6, 7, .7));
    ink.line(r(1.5, top + 3.4, 17, 1.1), color: ink.strong);
    ink.line(r(1.5, top + 6.5, 11, .6), color: ink.faint);
    final accent = r(width - 10, top + 1.6, 6, 6);
    ink.dot(
      accent.center,
      3.8 * ink.unit,
      color: colors.primary.withValues(alpha: .1),
    );
    ink.dot(accent.center, 2.5 * ink.unit, color: colors.primary);
    ink.dot(accent.center, .55 * ink.unit, color: colors.onPrimary);

    top += 10.6;
    final half = (width - 1.3) / 2;
    for (var i = 0; i < 2; i++) {
      final x = i * (half + 1.3);
      ink.block(r(x, top, half, 8.2), ink.card);
      ink.line(r(x + 1.3, top + 1.3, 8 - i * 1.5, .65));
      ink.block(
        r(x + 1.3, top + 3.1, half - 2.6, 3.7),
        i == 0 ? colors.primaryContainer : colors.secondaryContainer,
        radius: .8,
      );
    }
    top += 9.5;
    ink.block(r(0, top, width, 4.5), ink.card);
    ink.dot(
      r(1.5, top + 1.2, 2.1, 2.1).center,
      1.05 * ink.unit,
      color: colors.primary,
    );
    ink.line(r(5, top + 1.9, 8, .7));
    _switch(width - 5.5, top + 1.3);
  }

  void _library(double top) {
    final half = (width - 1.3) / 2;
    for (var i = 0; i < 4; i++) {
      final x = (i % 2) * (half + 1.3);
      final y = top + (i ~/ 2) * 12.7;
      ink.block(r(x, y, half, 11.3), ink.card);
      ink.block(
        r(x + .9, y + .9, half - 1.8, 6.4),
        i.isEven ? colors.primaryContainer : colors.secondaryContainer,
        radius: .9,
      );
      ink.line(r(x + 1.2, y + 8.4, half * .58, .75));
      ink.line(r(x + 1.2, y + 9.8, half * .37, .55), color: ink.faint);
    }
  }

  void _cloud(double top) {
    ink.block(r(0, top, width, 6.3), ink.card);
    ink.line(r(1.5, top + 1.4, 11, .8), color: ink.strong);
    ink.line(r(1.5, top + 3.8, width - 3, .7), color: ink.faint);
    ink.line(r(1.5, top + 3.8, width * .6, .7), color: colors.primary);
    top += 7.6;
    for (var i = 0; i < 3; i++) {
      final y = top + i * 6.2;
      ink.block(r(0, y, width, 5.1), ink.card);
      ink.dot(
        r(1.3, y + 1.2, 2.7, 2.7).center,
        1.35 * ink.unit,
        color: i == 0 ? colors.primaryContainer : ink.faint,
      );
      ink.line(r(5.5, y + 1.3, 13 - i * 1.4, .7));
      ink.line(r(5.5, y + 3.1, 8, .55), color: ink.faint);
      ink.line(
        r(width - 5.3, y + 2.1, 3.5, .7),
        color: colors.primary.withValues(alpha: .65),
      );
    }
  }

  void _tools(double top) {
    for (var group = 0; group < 2; group++) {
      final rows = group == 0 ? 3 : 2;
      ink.line(r(.6, top, group == 0 ? 8 : 6, .65), color: ink.muted);
      top += 1.8;
      ink.block(r(0, top, width, rows * 4.1), ink.card);
      for (var i = 0; i < rows; i++) {
        final y = top + i * 4.1;
        ink.dot(
          r(1.3, y + 1.5, 1.1, 1.1).center,
          .55 * ink.unit,
          color: i == 0 ? colors.primary : ink.muted,
        );
        ink.line(r(3.9, y + 1.7, 12 - i * 2, .7));
        if (group == 0 && i == 0) {
          _switch(width - 5.5, y + 1.1);
        } else {
          ink.dot(
            r(width - 2.7, y + 1.8, .6, .6).center,
            .3 * ink.unit,
            color: ink.faint,
          );
        }
        if (i < rows - 1) {
          ink.line(r(3.9, y + 4.05, width - 5.2, .05), color: ink.faint);
        }
      }
      top += rows * 4.1 + 2.5;
    }
  }

  void _switch(double x, double y) {
    ink.block(r(x, y, 3.8, 1.9), colors.primary, radius: 100);
    ink.dot(
      r(x + 2, y + .25, 1.4, 1.4).center,
      .7 * ink.unit,
      color: colors.onPrimary,
    );
  }
}
