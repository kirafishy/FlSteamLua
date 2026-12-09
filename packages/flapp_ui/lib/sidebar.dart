// Sidebar extensions adapted from FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'icons.dart';

const _compactWidth = 48.0;
const _expandedWidth = 220.0;
const _itemSize = 40.0;
const _itemGap = 4.0;
const _iconSize = 24.0;
const _labelGap = 12.0;
final _itemShape = AppShape.all(10);

class SidebarNavigationItem<T> {
  const SidebarNavigationItem({
    required this.value,
    required this.label,
    this.glyph,
    this.key,
    this.enabled = true,
    this.disabledTooltip,
  });

  final T value;
  final String label;
  final Glyph? glyph;
  final Key? key;
  final bool enabled;
  final String? disabledTooltip;
}

/// Sidebar selection inside a caller-owned layout and scroll view.
class SidebarNavigationList<T> extends StatelessWidget {
  const SidebarNavigationList({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.reduceMotion = false,
  });

  final List<SidebarNavigationItem<T>> items;
  final T? value;
  final ValueChanged<T> onChanged;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = value == null
        ? -1
        : items.indexWhere((item) => item.value == value);
    final fontSize = AppTextStyle.subheadline.size;
    final height =
        _itemSize + MediaQuery.textScalerOf(context).scale(fontSize) - fontSize;
    final style = AppTextStyle.subheadline.of(context);
    return Stack(
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, item) in items.indexed)
              _SidebarAction(
                key: item.key ?? ValueKey(item.value),
                height: height,
                selected: index == selectedIndex,
                reduceMotion: reduceMotion,
                tooltip: item.enabled
                    ? item.label
                    : item.disabledTooltip ?? item.label,
                onTap: item.enabled ? () => onChanged(item.value) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    spacing: _labelGap,
                    children: [
                      AnimatedGlyph(
                        glyph: item.glyph ?? AppGlyphs.appsList,
                        filled: index == selectedIndex,
                      ),
                      Expanded(
                        child: Text(
                          item.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: style.copyWith(
                            color: item.enabled
                                ? context.colorScheme.onSurface
                                : context.colorScheme.onSurface.opacity38,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        if (selectedIndex >= 0)
          SidebarSelectionIndicator(
            key: const ValueKey('sidebar-navigation-indicator'),
            color: context.colorScheme.primary,
            index: selectedIndex,
            start: 4,
            stride: height + _itemGap,
            reduceMotion: reduceMotion,
          ),
      ],
    );
  }
}

/// An action whose label and trailing content appear as the sidebar expands.
class SidebarFooterButton extends StatelessWidget {
  const SidebarFooterButton({
    super.key,
    required this.icon,
    required this.label,
    required this.progress,
    required this.onTap,
    this.trailing,
    this.compactBadgeCount,
    this.selected = false,
    this.reduceMotion = false,
  });

  final Widget icon;
  final String label;
  final double progress;
  final VoidCallback onTap;
  final Widget? trailing;
  final int? compactBadgeCount;
  final bool selected;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    const sideInset = (_compactWidth - _itemSize) / 2;
    const rowWidth = _expandedWidth - sideInset * 2;
    final fontSize = AppTextStyle.subheadline.size;
    final height =
        _itemSize + MediaQuery.textScalerOf(context).scale(fontSize) - fontSize;
    final labelOpacity = ((progress - .4) / .6).clamp(0.0, 1.0);
    final count = compactBadgeCount;
    final iconSlot = SizedBox.square(
      dimension: _iconSize,
      child: Center(child: icon),
    );
    final compactIcon = count != null && count > 0 && progress < .5
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              iconSlot,
              PositionedDirectional(
                top: -7,
                end: -8,
                child: TonalChip(
                  label: '$count',
                  color: context.colorScheme.error,
                  foregroundColor: context.colorScheme.onError,
                ),
              ),
            ],
          )
        : iconSlot;
    return _SidebarAction(
      height: height,
      selected: selected,
      reduceMotion: reduceMotion,
      tooltip: progress == 1 ? '' : label,
      onTap: onTap,
      child: ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: rowWidth,
          maxWidth: rowWidth,
          child: Row(
            children: [
              const SizedBox(width: (_itemSize - _iconSize) / 2),
              compactIcon,
              const SizedBox(width: _labelGap),
              Expanded(
                child: Opacity(
                  opacity: labelOpacity,
                  alwaysIncludeSemantics: true,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.subheadline.of(context),
                        ),
                      ),
                      ?trailing,
                    ],
                  ),
                ),
              ),
              const SizedBox(width: _labelGap),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarAction extends StatelessWidget {
  const _SidebarAction({
    super.key,
    required this.height,
    required this.selected,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.reduceMotion = false,
  });

  final double height;
  final bool selected;
  final String tooltip;
  final VoidCallback? onTap;
  final Widget child;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 4,
        vertical: _itemGap / 2,
      ),
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        child: FocusRing(
          shape: _itemShape,
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: NavigationSelectionFill(
                    selected: selected,
                    color: scheme.onSurface.withValues(alpha: .08),
                    shape: _itemShape,
                    reduceMotion: reduceMotion,
                  ),
                ),
              ),
              PressRegion(
                onTap: onTap,
                shape: _itemShape,
                overlay: WidgetStateProperty.fromMap({
                  WidgetState.pressed: scheme.onSurface.withValues(alpha: .06),
                  WidgetState.focused: scheme.onSurface.opacity10,
                  WidgetState.hovered: scheme.onSurface.withValues(alpha: .04),
                  WidgetState.any: Colors.transparent,
                }),
                mouseCursor: SystemMouseCursors.basic,
                child: Tooltip(
                  message: tooltip,
                  triggerMode: onTap == null
                      ? TooltipTriggerMode.tap
                      : TooltipTriggerMode.longPress,
                  excludeFromSemantics: true,
                  child: IconTheme.merge(
                    data: IconThemeData(
                      size: _iconSize,
                      color: onTap == null
                          ? scheme.onSurfaceVariant.opacity38
                          : scheme.onSurfaceVariant,
                    ),
                    child: SizedBox(height: height, child: child),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
