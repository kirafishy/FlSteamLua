// FlClash theme composition at 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Provider inputs replaced by parameters. SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'color.dart';
import 'font.dart';
import 'metrics.dart';
import 'shape.dart';
import 'surface.dart';
import 'typography.dart';

// Same input cache as FlClash manager/theme_manager.dart. Theme composition
// contains state properties that make freshly built ThemeData unequal, so an
// unrelated settings notification would otherwise trigger ThemeCrossFade.
final _appThemes = <Brightness, ({Object inputs, ThemeData theme})>{};

ThemeData buildAppTheme({
  Brightness brightness = Brightness.light,
  Color seedColor = const Color(0xff007aff),
  ColorStyle colorStyle = ColorStyle.vivid,
  bool pureBlack = false,
  String? fontFamily,
}) {
  final locales = [
    const Locale('zh'),
    ...WidgetsBinding.instance.platformDispatcher.locales,
  ];
  final inputs = (
    seedColor,
    colorStyle,
    pureBlack,
    fontFamily,
    defaultTargetPlatform,
    locales.join(','),
  );
  final cached = _appThemes[brightness];
  if (cached != null && cached.inputs == inputs) return cached.theme;
  final colors = seededColorScheme(
    seedColor: seedColor,
    brightness: brightness,
    style: colorStyle,
  ).toPureBlack(pureBlack);
  final theme = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colors,
    fontFamily: fontFamily,
    fontFamilyFallback: appFontFamilyFallback(
      platform: defaultTargetPlatform,
      locales: locales,
    ),
    extensions: [
      if (brightness == Brightness.dark) ElevatedColorScheme(colors.elevated),
    ],
    cardTheme: const CardThemeData(margin: EdgeInsets.zero),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 450),
    ),
  ).withAppShapes.withAppSurfaces.withAppTypography;
  _appThemes[brightness] = (inputs: inputs, theme: theme);
  return theme;
}

class CommonMinFilledButtonTheme extends StatelessWidget {
  const CommonMinFilledButtonTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FilledButtonTheme(
    data: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ).merge(FilledButtonTheme.of(context).style),
    ),
    child: child,
  );
}

class CommonMinIconButtonTheme extends StatelessWidget {
  const CommonMinIconButtonTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => IconButtonTheme(
    data: IconButtonThemeData(
      style: IconButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        iconSize: 20.ap(context),
      ).merge(IconButtonTheme.of(context).style),
    ),
    child: child,
  );
}

class SliderDefaultsM3 extends SliderThemeData {
  SliderDefaultsM3(this.context) : super(trackHeight: 16.0);

  final BuildContext context;
  late final ColorScheme _colors = Theme.of(context).colorScheme;

  @override
  Color? get activeTrackColor => _colors.primary;

  @override
  Color? get inactiveTrackColor => _colors.secondaryContainer;

  @override
  Color? get secondaryActiveTrackColor =>
      _colors.primary.withValues(alpha: 0.54);

  @override
  Color? get disabledActiveTrackColor => _colors.onSurface.opacity38;

  @override
  Color? get disabledInactiveTrackColor => _colors.onSurface.opacity12;

  @override
  Color? get disabledSecondaryActiveTrackColor => _colors.onSurface.opacity38;

  @override
  Color? get activeTickMarkColor => _colors.onPrimary;

  @override
  Color? get inactiveTickMarkColor => _colors.onSecondaryContainer;

  @override
  Color? get disabledActiveTickMarkColor => _colors.onInverseSurface;

  @override
  Color? get disabledInactiveTickMarkColor => _colors.onSurface;

  @override
  Color? get thumbColor => _colors.primary;

  @override
  Color? get disabledThumbColor => _colors.onSurface.opacity38;

  @override
  Color? get overlayColor =>
      WidgetStateColor.resolveWith((Set<WidgetState> states) {
        if (states.contains(WidgetState.dragged)) {
          return _colors.primary.opacity10;
        }
        if (states.contains(WidgetState.hovered)) {
          return _colors.primary.withValues(alpha: 0.08);
        }
        if (states.contains(WidgetState.focused)) {
          return _colors.primary.opacity10;
        }

        return Colors.transparent;
      });

  @override
  TextStyle? get valueIndicatorTextStyle => AppTextStyle.subheadline
      .of(context, emphasized: true)
      .copyWith(color: _colors.onInverseSurface);

  @override
  Color? get valueIndicatorColor => _colors.inverseSurface;

  @override
  SliderComponentShape? get valueIndicatorShape =>
      const RoundedRectSliderValueIndicatorShape();

  @override
  SliderComponentShape? get thumbShape => const HandleThumbShape();

  @override
  SliderTrackShape? get trackShape => const GappedSliderTrackShape();

  @override
  SliderComponentShape? get overlayShape => const RoundSliderOverlayShape();

  @override
  SliderTickMarkShape? get tickMarkShape =>
      const RoundSliderTickMarkShape(tickMarkRadius: 4.0 / 2);

  @override
  WidgetStateProperty<Size?>? get thumbSize {
    return WidgetStateProperty.resolveWith((Set<WidgetState> states) {
      if (states.contains(WidgetState.disabled)) {
        return const Size(4.0, 44.0);
      }
      if (states.contains(WidgetState.hovered)) {
        return const Size(4.0, 44.0);
      }
      if (states.contains(WidgetState.focused)) {
        return const Size(2.0, 44.0);
      }
      if (states.contains(WidgetState.pressed)) {
        return const Size(2.0, 44.0);
      }
      return const Size(4.0, 44.0);
    });
  }

  @override
  double? get trackGap => 6.0;
}
