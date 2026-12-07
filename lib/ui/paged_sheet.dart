// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Form-sheet hosting adapted for FlSteamLua. SPDX-License-Identifier: GPL-3.0-only
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'deferred_push.dart';
import 'drag_back.dart';
import 'navigator_resizable.dart';
import 'page_transition.dart';
import 'sheet_navigator.dart';
import 'surface.dart';

/// A page pushed inside the same sheet, sharing its horizontal motion.
class PagedSheetRoute<T> extends PageRoute<T>
    with
        DragBackRouteMixin<T>,
        ResizableNavigatorRouteMixin<T>,
        DeferredPushRouteMixin<T>,
        SharedXPageRouteMixin<T> {
  PagedSheetRoute({required this.builder, super.settings});

  final WidgetBuilder builder;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  bool sharesMotionWith(Route<dynamic>? route) => route is PagedSheetRoute;

  @override
  Color backdropOf(Color surface, {required bool dragging}) =>
      dragging ? surface : Colors.transparent;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) =>
      previousRoute is PagedSheetRoute;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is PagedSheetRoute;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: resizableContent(
      PrimaryScrollController(
        controller: _scroll,
        automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
        child: Builder(builder: builder),
      ),
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => MediaQuery.disableAnimationsOf(context)
      ? child
      : super.buildTransitions(context, animation, secondaryAnimation, child);
}

/// Keeps the sheet sized to the current page, including while it transitions.
class PagedSheet extends StatelessWidget {
  const PagedSheet({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    animationDuration: Duration.zero,
    color: SurfaceLevel.page.colorOf(ColorScheme.of(context)),
    clipBehavior: Clip.antiAlias,
    child: NavigatorResizable(child: child),
  );
}

/// An isolated page stack inside a form sheet. Popping its root closes the
/// containing sheet and returns that result; popping a child reveals the form.
class NestedPagedSheet extends StatefulWidget {
  const NestedPagedSheet({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  State<NestedPagedSheet> createState() => _NestedPagedSheetState();
}

class _NestedPagedSheetState extends State<NestedPagedSheet> {
  final _navigatorKey = GlobalKey<NavigatorState>();

  void close<T>(T? result) => Navigator.of(context).pop<T>(result);

  @override
  Widget build(BuildContext context) => NavigatorPopHandler<Object?>(
    onPopWithResult: (result) => _navigatorKey.currentState!.pop(result),
    child: PagedSheet(
      child: SheetPagesNavigator(
        key: _navigatorKey,
        onGenerateInitialRoutes: (_, _) => [
          _PagedSheetRootRoute(
            builder: widget.builder,
            onClose: (result) => close<Object?>(result),
          ),
        ],
      ),
    ),
  );
}

class _PagedSheetRootRoute extends PagedSheetRoute<Object?> {
  _PagedSheetRootRoute({required super.builder, required this.onClose});

  final ValueChanged<Object?> onClose;

  @override
  bool didPop(Object? result) {
    super.didPop(result);
    onClose(result);
    return false;
  }
}

/// Closes the containing paged form sheet with [result] from any page in its
/// nested navigator.
void closePagedSheet<T>(BuildContext context, [T? result]) {
  final sheet = context.findAncestorStateOfType<_NestedPagedSheetState>();
  if (sheet == null) {
    throw StateError('No paged form sheet contains this context');
  }
  sheet.close<T>(result);
}
