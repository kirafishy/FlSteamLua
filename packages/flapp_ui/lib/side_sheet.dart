// Application side-sheet slots built on the pinned Prism UI scaffold.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'edge_fade.dart';
import 'icons.dart';
import 'search_state.dart';
import 'toolbar_search.dart';

class SideSheetScaffold extends StatelessWidget {
  const SideSheetScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.leading,
    this.titleWidget,
    this.searchState,
    this.searchHint,
    this.isLoading = false,
    this.fadeBottom = true,
  });

  static const headerHeight = prism.pageToolbarHeight;

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? titleWidget;
  final AppBarSearchState? searchState;
  final String? searchHint;
  final bool isLoading;
  final bool fadeBottom;

  @override
  Widget build(BuildContext context) {
    final loading = AlwaysStoppedAnimation<bool>(isLoading);
    return prism.PrismScaffold(
      bar: prism.ScaffoldBar(
        isCompact: false,
        listenable: loading,
        loading: loading,
        builder: (context) => SafeArea(
          bottom: false,
          child: SizedBox(
            height: headerHeight,
            child: prism.TonalButtonTheme(
              glass: prism.LiquidGlassScope.of(context),
              child: ToolbarSearchBar(
                title:
                    titleWidget ??
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: prism.AppTextStyle.pageTitle.of(context),
                    ),
                leading:
                    leading ??
                    SideSheetHeaderButton(
                      key: const ValueKey('side-sheet-close'),
                      tooltip: prism.UiLocalizations.of(context).close,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const GlyphIcon(AppGlyphs.close),
                    ),
                actions: actions,
                actionsBuilder: (visible, presentAction) =>
                    presentAction(prism.TonalButtonGroup(children: visible)),
                searchState: searchState,
                searchHint: searchHint,
                fillsBar: true,
              ),
            ),
          ),
        ),
      ),
      body: fadeBottom
          ? FadeEdge(
              key: const ValueKey('side-sheet-bottom-fade'),
              side: FadeEdgeSide.bottom,
              child: body,
            )
          : body,
    );
  }
}

class SideSheetHeaderButton extends StatelessWidget {
  const SideSheetHeaderButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.selected = false,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = prism.Theme.of(context).colorScheme;
    return prism.IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      isSelected: selected,
      style: prism.ButtonStyle.from(
        minimumSize: Size.square(prism.TonalButtonSize.bar.button),
        fixedSize: Size.square(prism.TonalButtonSize.bar.button),
        padding: EdgeInsets.zero,
        backgroundColor: selected
            ? colors.primary
            : prism.GooSurface.of(context)
            ? prism.Colors.transparent
            : prism.SurfaceLevel.card.colorOf(colors),
        foregroundColor: selected ? colors.onPrimary : colors.onSurfaceVariant,
        shape: prism.AppShape.full,
      ),
      icon: icon,
    );
  }
}
