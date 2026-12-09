// FlClash's page frame reduced to the presentation API used by FlSteamLua.
// Source: FlClash deba70d80d2af509171f9c6465de9d14719f0399 / prism_ui cae9a435.
// SPDX-License-Identifier: GPL-3.0-only
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'button.dart';
import 'context.dart';
import 'icons/icons.dart';
import 'liquid_glass.dart';
import 'loading.dart';
import 'metrics.dart';
import 'popup.dart';
import 'shape.dart';
import 'sheet_header.dart';
import 'surface.dart';
import 'search_state.dart';
import 'toolbar_search.dart';
import 'typography.dart';

class CommonScaffold extends StatelessWidget {
  const CommonScaffold({
    super.key,
    required this.body,
    this.title,
    this.titleWidget,
    this.titleMenuItems = const [],
    this.actions = const [],
    this.actionGroups,
    this.actionsKey,
    this.trailingAction,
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
  final List<CommonPopupMenuItem> titleMenuItems;
  final List<Widget> actions;
  final List<List<Widget>>? actionGroups;
  final Object? actionsKey;
  final Widget? trailingAction;
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;
  final VoidCallback? backAction;
  final bool isLoading;
  final AppBarSearchState? searchState;
  final String? searchHint;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final canGoBack =
        backAction != null || (route?.impliesAppBarDismissal ?? false);
    final pageColor =
        backgroundColor ?? SurfaceLevel.page.colorOf(context.colorScheme);
    final titleContent =
        titleWidget ??
        (titleMenuItems.isEmpty
            ? AnimatedSwitcher(
                duration: context.motionDuration(midDuration),
                child: Text(
                  title!,
                  key: ValueKey(title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.pageTitle.of(context),
                ),
              )
            : CommonPopupBox(
                placement: PopupPlacement.overAnchorStart,
                targetBuilder: (open) =>
                    _TitleMenuButton(title: title!, onPressed: open),
                popupBuilder: (_) => CommonPopupMenu(items: titleMenuItems),
              ));
    return Scaffold(
      backgroundColor: pageColor,
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                ?bottom,
                Expanded(child: body),
              ],
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: pageContentTopInset,
            child: IgnorePointer(
              child: FloatingHeader(
                key: const ValueKey('common-scaffold-header-scrim'),
                backgroundColor: pageColor,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: pageToolbarHeight,
            child: TonalButtonTheme(
              glass: LiquidGlassScope.of(context),
              child: ToolbarSearchBar(
                title: titleContent,
                leading: canGoBack
                    ? BackButton(
                        onPressed:
                            backAction ?? () => Navigator.of(context).maybePop(),
                      )
                    : null,
                actions:
                    actionGroups?.expand((group) => group).toList() ?? actions,
                trailingAction: trailingAction,
                actionsBuilder: (actions) {
                  final groups = actionGroups;
                  final Widget group = groups == null
                      ? CommonToolbarGroup(
                          key: actionsKey == null
                              ? null
                              : ValueKey(actionsKey),
                          children: actions,
                        )
                      : Row(
                          key: actionsKey == null
                              ? null
                              : ValueKey(actionsKey),
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            for (var index = 0; index < groups.length; index++)
                              CommonToolbarGroup(
                                key: ValueKey(
                                  'common-scaffold-action-group-$index',
                                ),
                                children: [
                                  ...groups[index],
                                  if (index == groups.length - 1)
                                    ...actions.skip(
                                      groups.fold<int>(
                                        0,
                                        (sum, group) => sum + group.length,
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        );
                  if (actionsKey == null) return group;
                  final duration = context.motionDuration(
                    const Duration(milliseconds: 260),
                  );
                  return AnimatedSwitcher(
                    key: const ValueKey('scaffold-actions-switcher'),
                    duration: duration,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.centerRight,
                      children: [...previous, ?current],
                    ),
                    transitionBuilder: (child, animation) => SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(.06, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: FadeTransition(
                        opacity: animation,
                        child: ScaleTransition(
                          alignment: Alignment.centerRight,
                          scale: Tween<double>(begin: .9, end: 1).animate(
                            CurvedAnimation(
                              parent: animation,
                              curve: Curves.easeOutCubic,
                            ),
                          ),
                          child: child,
                        ),
                      ),
                    ),
                    child: group,
                  );
                },
                searchState: searchState,
                searchHint: searchHint,
              ),
            ),
          ),
          Positioned(
            top: pageToolbarHeight,
            left: 0,
            right: 0,
            child: LoadingBar(active: isLoading),
          ),
        ],
      ),
    );
  }
}

class _TitleMenuButton extends StatelessWidget {
  const _TitleMenuButton({required this.title, required this.onPressed});

  final String title;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => InkWell(
    key: const ValueKey('scaffold-title-menu'),
    onTap: onPressed,
    customBorder: AppShape.sm,
    hoverColor: Colors.transparent,
    highlightColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.pageTitle.of(context),
          ),
        ),
        GlyphIcon(
          AppGlyphs.chevronDown,
          size: 20,
          color: context.colorScheme.onSurfaceVariant,
        ),
      ],
    ),
  );
}

class CommonToolbarGroup extends StatelessWidget {
  const CommonToolbarGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => TonalButtonGroup(children: children);
}
