// Entrance timing adapted from FlClash ui/null_status.dart at
// 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7. SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../ui/steam_logo.dart';
import '../ui/theme_preview.dart';
import '../ui/ui.dart' as ui;

/// Four setup illustrations on a fixed canvas, using shared FlClash motion.
class QuickStartIllustration extends StatefulWidget {
  const QuickStartIllustration({super.key, required this.step});

  final int step;

  @override
  State<QuickStartIllustration> createState() => _QuickStartIllustrationState();
}

class _QuickStartIllustrationState extends State<QuickStartIllustration>
    with TickerProviderStateMixin {
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final _idle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entrance.value = 1;
      _idle.stop();
      _idle.value = 0;
      _started = true;
    } else if (!_started) {
      _started = true;
      _entrance.forward().then((_) {
        if (mounted && !MediaQuery.disableAnimationsOf(context)) {
          _idle.repeat(reverse: true);
        }
      });
    } else if (_entrance.isCompleted && !_idle.isAnimating) {
      _idle.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    _idle.dispose();
    super.dispose();
  }

  Widget _piece(
    String name, {
    required Widget child,
    Offset offset = Offset.zero,
    double delay = 0,
    double rotation = 0,
    bool slide = false,
  }) {
    final progress = _entrance.drive(
      CurveTween(curve: Interval(delay, delay + .65)),
    );
    final content = AnimatedBuilder(
      animation: Listenable.merge([progress, _idle]),
      child: child,
      builder: (_, child) {
        final drift = math.sin(_idle.value * math.pi * 2);
        return Transform.translate(
          offset: Offset(0, drift * (3 + delay * 4)),
          child: Transform.rotate(
            angle:
                rotation * Curves.easeOutCubic.transform(progress.value) +
                drift * .012,
            child: child,
          ),
        );
      },
    );
    return Transform.translate(
      offset: offset,
      child: slide
          ? ui.FadeSlideEnterTransition(
              key: ValueKey('quick-start-art-${widget.step}-$name'),
              animation: progress,
              distance: 24,
              axis: Axis.vertical,
              child: content,
            )
          : ui.FadeScaleEnterTransition(
              key: ValueKey('quick-start-art-${widget.step}-$name'),
              animation: progress,
              child: content,
            ),
    );
  }

  Widget _plate({
    required double width,
    required double height,
    required Color color,
    required Widget child,
    Color? border,
  }) => DecoratedBox(
    decoration: ShapeDecoration(
      color: color,
      shape: ui.AppShape.xxl.copyWith(
        side: border == null ? BorderSide.none : BorderSide(color: border),
      ),
    ),
    child: SizedBox(
      width: width,
      height: height,
      child: Center(child: child),
    ),
  );

  List<Widget> _appearance(ColorScheme colors) => [
    _piece(
      'screen',
      offset: const Offset(-8, -14),
      rotation: -.07,
      slide: true,
      child: ClipRSuperellipse(
        borderRadius: ui.AppRadius.lg,
        child: SizedBox(
          width: 236,
          height: 156,
          child: MiniSplitScreen(
            light: MiniScreen(
              colorScheme: ColorScheme.fromSeed(seedColor: colors.primary),
              floatingBar: true,
            ),
            dark: MiniScreen(
              colorScheme: ColorScheme.fromSeed(
                seedColor: colors.primary,
                brightness: Brightness.dark,
              ),
              floatingBar: true,
            ),
          ),
        ),
      ),
    ),
    _piece(
      'language',
      offset: const Offset(74, 69),
      delay: .16,
      rotation: .1,
      child: ui.ShapeBadge(
        shape: MaterialShapes.cookie4Sided,
        color: colors.primaryContainer,
        size: 96,
        child: ui.GlyphIcon(
          ui.AppGlyphs.language,
          size: 48,
          color: colors.onPrimaryContainer,
        ),
      ),
    ),
    _piece(
      'palette',
      offset: const Offset(-85, 78),
      delay: .25,
      child: ui.ShapeBadge(
        shape: MaterialShapes.flower,
        color: colors.tertiaryContainer,
        size: 56,
        child: ui.GlyphIcon(
          ui.AppGlyphs.palette,
          size: 28,
          color: colors.onTertiaryContainer,
        ),
      ),
    ),
  ];

  List<Widget> _downloads(ColorScheme colors) => [
    _piece(
      'cloud',
      offset: const Offset(28, -58),
      child: ui.ShapeBadge(
        shape: MaterialShapes.puffy,
        color: colors.secondaryContainer,
        size: 144,
        child: ui.GlyphIcon(
          ui.AppGlyphs.cloudDownload,
          size: 64,
          color: colors.onSecondaryContainer,
        ),
      ),
    ),
    _piece(
      'arrow',
      offset: const Offset(23, 33),
      delay: .12,
      slide: true,
      child: ui.GlyphIcon(
        ui.AppGlyphs.arrowDown,
        size: 32,
        color: colors.primary,
      ),
    ),
    _piece(
      'library',
      offset: const Offset(0, 87),
      delay: .2,
      slide: true,
      child: _plate(
        width: 204,
        height: 68,
        color: colors.primaryContainer,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 24,
          children: [
            SizedBox.square(
              dimension: 34,
              child: SteamLogo(color: colors.onPrimaryContainer),
            ),
            Container(
              width: 1,
              height: 30,
              color: colors.primary.withValues(alpha: .25),
            ),
            ui.GlyphIcon(
              ui.AppGlyphs.resources,
              size: 34,
              color: colors.onPrimaryContainer,
            ),
          ],
        ),
      ),
    ),
    _piece(
      'connection',
      offset: const Offset(-91, -31),
      delay: .28,
      child: ui.GlyphIcon(ui.AppGlyphs.link, size: 34, color: colors.tertiary),
    ),
  ];

  List<Widget> _components(ColorScheme colors) => [
    for (final (index, glyph, offset, color, ink) in [
      (
        0,
        ui.AppGlyphs.memory,
        const Offset(-55, -55),
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      (
        1,
        ui.AppGlyphs.puzzle,
        const Offset(55, -55),
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      (
        2,
        ui.AppGlyphs.cloudSync,
        const Offset(-55, 55),
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      (
        3,
        ui.AppGlyphs.bolt,
        const Offset(55, 55),
        colors.surfaceContainerHighest,
        colors.primary,
      ),
    ])
      _piece(
        'module-$index',
        offset: offset,
        delay: index * .08,
        rotation: index.isEven ? -.04 : .04,
        child: _plate(
          width: 96,
          height: 96,
          color: color,
          child: ui.GlyphIcon(glyph, size: 48, color: ink),
        ),
      ),
  ];

  List<Widget> _sources(ColorScheme colors) => [
    _piece(
      'link',
      offset: const Offset(-59, -12),
      rotation: -.24,
      slide: true,
      child: _plate(
        width: 112,
        height: 164,
        color: colors.secondaryContainer,
        child: Align(
          alignment: const Alignment(0, -.65),
          child: ui.GlyphIcon(
            ui.AppGlyphs.link,
            size: 38,
            color: colors.onSecondaryContainer,
          ),
        ),
      ),
    ),
    _piece(
      'collection',
      offset: const Offset(59, -12),
      delay: .1,
      rotation: .24,
      slide: true,
      child: _plate(
        width: 112,
        height: 164,
        color: colors.tertiaryContainer,
        child: Align(
          alignment: const Alignment(0, -.65),
          child: ui.GlyphIcon(
            ui.AppGlyphs.appsList,
            size: 38,
            color: colors.onTertiaryContainer,
          ),
        ),
      ),
    ),
    _piece(
      'code',
      offset: const Offset(0, 34),
      delay: .22,
      slide: true,
      child: _plate(
        width: 132,
        height: 174,
        color: colors.primaryContainer,
        border: colors.primary.withValues(alpha: .16),
        child: ui.GlyphIcon(
          ui.AppGlyphs.code,
          size: 60,
          color: colors.onPrimaryContainer,
        ),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: 280,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: switch (widget.step) {
              0 => _appearance(colors),
              1 => _downloads(colors),
              2 => _components(colors),
              _ => _sources(colors),
            },
          ),
        ),
      ),
    );
  }
}
