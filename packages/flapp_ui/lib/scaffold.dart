// Application toolbar adapted from FlClash deba70d80d2af509171f9c6465de9d14719f0399.
// Page layout, header surfaces and loading presentation remain owned by Prism.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'icons.dart';
import 'search_state.dart';
import 'toolbar_search.dart';

class AppScaffold extends StatelessWidget {
  const AppScaffold({
    super.key,
    required this.body,
    this.title,
    this.titleWidget,
    this.titleMenuItems = const [],
    this.actions = const [],
    this.actionGroups,
    this.actionsKey,
    this.trailingAction,
    this.primaryAction,
    this.iconActions = const [],
    this.menuItems = const [],
    this.bottom,
    this.backgroundColor,
    this.backAction,
    this.isLoading = false,
    this.searchState,
    this.searchHint,
  }) : assert(title != null || titleWidget != null),
       assert(actionGroups == null || actions.length == 0),
       assert(actionGroups == null || actionGroups.length > 0);

  final Widget body;
  final String? title;
  final Widget? titleWidget;
  final List<prism.PopupMenuItem> titleMenuItems;
  final List<Widget> actions;
  final List<List<Widget>>? actionGroups;
  final Object? actionsKey;
  final Widget? trailingAction;
  final prism.IconButtonData? primaryAction;
  final List<prism.IconButtonData> iconActions;
  final List<prism.PopupMenuItem> menuItems;
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;
  final VoidCallback? backAction;
  final bool isLoading;
  final AppBarSearchState? searchState;
  final String? searchHint;

  Widget _title(BuildContext context) {
    final custom = titleWidget;
    if (custom != null) return custom;
    final text = Text(
      title!,
      key: ValueKey(title),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: prism.AppTextStyle.pageTitle.of(context),
    );
    if (titleMenuItems.isEmpty) {
      return AnimatedSwitcher(
        duration: prism.BuildContextExtension(context)
            .motionDuration(prism.midDuration),
        child: text,
      );
    }
    return prism.PopupAnchor(
      placement: prism.PopupPlacement.overAnchorStart,
      targetBuilder: (open) => prism.PressRegion(
        key: const ValueKey('scaffold-title-menu'),
        onTap: open,
        shape: prism.AppShape.sm,
        overlay: prism.PressRegion.focusOverlay,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Flexible(child: text),
            GlyphIcon(
              AppGlyphs.chevronDown,
              size: 20,
              color: prism.Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
      popupBuilder: (_) => prism.PopupMenu(items: titleMenuItems),
    );
  }

  Widget _actionGroups(
    BuildContext context,
    List<Widget> visible,
    Widget Function(Widget action) presentAction,
  ) {
    final groups = actionGroups;
    final Widget controls;
    if (groups == null) {
      controls = presentAction(prism.TonalButtonGroup(children: visible));
    } else {
      final fixedCount = groups.fold<int>(
        0,
        (count, group) => count + group.length,
      );
      controls = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: prism.barButtonGap,
        children: [
          for (var index = 0; index < groups.length; index++)
            KeyedSubtree(
              key: ValueKey('scaffold-action-group-$index'),
              child: presentAction(
                prism.TonalButtonGroup(
                  children: [
                    ...groups[index],
                    if (index == groups.length - 1) ...visible.skip(fixedCount),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    if (actionsKey == null) return controls;
    return AnimatedSwitcher(
      key: const ValueKey('scaffold-actions-switcher'),
      duration: prism.BuildContextExtension(context)
          .motionDuration(const Duration(milliseconds: 260)),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerEnd,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          alignment: AlignmentDirectional.centerEnd.resolve(
            Directionality.of(context),
          ),
          scale: Tween<double>(begin: .9, end: 1).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(actionsKey), child: controls),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final canGoBack =
        backAction != null || (route?.impliesAppBarDismissal ?? false);
    final fixed = actionGroups?.expand((group) => group).toList() ?? actions;
    final fold = _foldActions(
      primary: primaryAction,
      icons: iconActions,
      fixedCount:
          fixed.length +
          (canGoBack ? 1 : 0) +
          (searchState == null ? 0 : 1) +
          (trailingAction == null ? 0 : 1),
      menuItems: menuItems,
    );
    final loading = AlwaysStoppedAnimation<bool>(isLoading);
    return prism.PrismScaffold(
      bar: prism.ScaffoldBar(
        isCompact: false,
        listenable: loading,
        loading: loading,
        backgroundColor: backgroundColor,
        builder: (context) => SafeArea(
          bottom: false,
          child: SizedBox(
            height: prism.pageToolbarHeight,
            child: prism.TonalButtonTheme(
              glass: prism.LiquidGlassScope.of(context),
              child: ToolbarSearchBar(
                title: _title(context),
                leading: canGoBack
                    ? prism.IconButton(
                        tooltip: prism.UiLocalizations.of(context).back,
                        onPressed:
                            backAction ??
                            () => Navigator.of(context).maybePop(),
                        icon: prism.BarItemGlyph(
                          child: GlyphIcon(
                            AppGlyphs.backFor(defaultTargetPlatform),
                          ),
                        ),
                      )
                    : null,
                actions: [
                  ...fixed,
                  for (final data in fold.shown)
                    prism.AppBarActionButton(data: data),
                  if (fold.overflow.isNotEmpty)
                    _OverflowMenuButton(items: fold.overflow),
                ],
                actionsBuilder: (visible, presentAction) =>
                    _actionGroups(context, visible, presentAction),
                trailingAction: trailingAction,
                searchState: searchState,
                searchHint: searchHint,
              ),
            ),
          ),
        ),
      ),
      body: body,
      headerBuilder: bottom == null ? null : (_) => bottom,
      backgroundColor: backgroundColor,
    );
  }
}

({List<prism.IconButtonData> shown, List<prism.PopupMenuItem> overflow})
_foldActions({
  prism.IconButtonData? primary,
  required List<prism.IconButtonData> icons,
  required int fixedCount,
  required List<prism.PopupMenuItem> menuItems,
}) {
  final foldable = [?primary, ...icons];
  if (fixedCount + foldable.length + (menuItems.isEmpty ? 0 : 1) <= 3) {
    return (shown: foldable, overflow: menuItems);
  }
  final available = 3 - 1 - fixedCount;
  final count = available < 0 ? 0 : available;
  return (
    shown: foldable.take(count).toList(),
    overflow: [
      for (final data in foldable.skip(count))
        prism.PopupMenuItem(
          glyph: data.glyph,
          label: data.tooltip ?? '',
          checked: data.isSelected,
          onPressed: data.isLoading ? null : data.onPressed,
          subItems: data.isLoading
              ? const []
              : data.menuItems?.call() ?? const [],
        ),
      ...menuItems,
    ],
  );
}

class _OverflowMenuButton extends StatelessWidget {
  const _OverflowMenuButton({required this.items});

  final List<prism.PopupMenuItem> items;

  @override
  Widget build(BuildContext context) => prism.PopupAnchor(
    targetBuilder: (open) => prism.IconButton(
      tooltip: prism.UiLocalizations.of(context).more,
      onPressed: open,
      icon: const prism.BarItemGlyph(child: GlyphIcon(AppGlyphs.more)),
    ),
    popupBuilder: (_) => prism.PopupMenu(items: items),
  );
}
