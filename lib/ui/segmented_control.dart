// From FlClash deba70d80d2af509171f9c6465de9d14719f0399 / prism_ui cae9a435.
// Presentation imports adapted for FlSteamLua. SPDX-License-Identifier: GPL-3.0-only
import 'package:fl_steam_lua/ui/context.dart';
import 'package:fl_steam_lua/ui/shape.dart';
import 'package:fl_steam_lua/ui/surface.dart';
import 'package:fl_steam_lua/ui/typography.dart';

import 'button.dart';
import 'measure.dart';
import 'text_style.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class SegmentedControl<T> extends StatelessWidget {
  const SegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.size,
    this.stretches = false,
  }) : assert(!stretches || size != null, 'only a sized control stretches');

  static const double _height = 44;
  static const double _inset = 4;

  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final TonalButtonSize? size;
  final bool stretches;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final count = segments.length;
    final index = segments.indexWhere((segment) => segment.$1 == value);
    final size = this.size;
    final inset = size == null ? _inset : 2.0;
    final labelStyle = size == TonalButtonSize.compact
        ? AppTextStyle.footnote
        : AppTextStyle.subheadline;
    TextStyle styleOf({required bool emphasized}) {
      final style = labelStyle.of(context, emphasized: emphasized);
      return size == null ? style : style.toTabular;
    }

    List<int>? widths;
    if (size != null && !stretches) {
      final measure = MeasureScope.of(context);
      final style = styleOf(emphasized: true);
      widths = [
        for (final (_, label) in segments)
          measure.computeTextSize(Text(label, style: style)).width.ceil() +
              2 * (size == TonalButtonSize.compact ? 10 : 14),
      ];
    }
    final shares = widths ?? List.filled(count, 1);
    final whole = shares.fold(0, (sum, share) => sum + share);
    return Container(
      width: widths == null ? null : whole + 2 * inset,
      height: size?.button ?? _height,
      padding: EdgeInsets.all(inset),
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colorScheme),
        shape: AppShape.full,
      ),
      child: Stack(
        children: [
          if (index >= 0)
            TweenAnimationBuilder<Rect?>(
              tween: RectTween(
                end: Rect.fromLTWH(
                  shares.take(index).fold(0, (sum, share) => sum + share) /
                      whole,
                  0,
                  shares[index] / whole,
                  1,
                ),
              ),
              duration: context.motionDuration(
                const Duration(milliseconds: 250),
              ),
              curve: Curves.easeOutCubic,
              builder: (context, span, child) => Align(
                alignment: AlignmentDirectional(
                  span!.width < 1 ? 2 * span.left / (1 - span.width) - 1 : 0,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: span.width,
                  heightFactor: 1,
                  child: child,
                ),
              ),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: colorScheme.primary,
                  shape: AppShape.full,
                ),
              ),
            ),
          Row(
            children: [
              for (final (index, (option, label)) in segments.indexed)
                Expanded(
                  flex: shares[index],
                  child: Semantics(
                    selected: option == value,
                    button: true,
                    child: FocusRing(
                      shape: AppShape.full,
                      standsOff: option == value,
                      child: Material(
                        type: MaterialType.transparency,
                        shape: AppShape.full,
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          customBorder: AppShape.full,
                          mouseCursor: option == value
                              ? SystemMouseCursors.basic
                              : null,
                          splashFactory: option == value
                              ? NoSplash.splashFactory
                              : null,
                          // A null onTap would unfocus the selected segment.
                          onTap: option == value
                              ? () {}
                              : () => onChanged(option),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: context.motionDuration(
                                const Duration(milliseconds: 250),
                              ),
                              style: styleOf(emphasized: option == value)
                                  .copyWith(
                                    color: option == value
                                        ? colorScheme.onPrimary
                                        : colorScheme.onSurfaceVariant,
                                  ),
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
