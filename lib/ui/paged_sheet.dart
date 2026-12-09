// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Form-sheet hosting adapted for FlSteamLua. SPDX-License-Identifier: GPL-3.0-only
// Dismiss callbacks and stable route scope from Prism UI cae9a43572bddb9b20b9350ef7fde3f434a758c7.
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'deferred_push.dart';
import 'drag_back.dart';
import 'inherited.dart';
import 'navigator_resizable.dart';
import 'page_transition.dart';
import 'pop_scope.dart';
import 'route_scope.dart';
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
        child: scopePageRoute(this, Builder(builder: builder)),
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
  const NestedPagedSheet({
    super.key,
    required this.builder,
    this.onExit,
    this.onDismiss,
  });

  final WidgetBuilder builder;
  final VoidCallback? onExit;
  final FutureOr<void> Function(bool hasPushedPages)? onDismiss;

  @override
  State<NestedPagedSheet> createState() => _NestedPagedSheetState();
}

class _NestedPagedSheetState extends State<NestedPagedSheet> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  ValueNotifier<SheetDismissHandler?>? _dismissHandler;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final handler = SheetDismissScope.of(context);
    if (identical(handler, _dismissHandler)) return;
    _releaseDismiss();
    _dismissHandler = handler?..value = _handleDismiss;
  }

  void _releaseDismiss() {
    final handler = _dismissHandler;
    if (handler != null && handler.value == _handleDismiss) {
      handler.value = null;
    }
    _dismissHandler = null;
  }

  Future<void> _handleDismiss() async {
    final onDismiss = widget.onDismiss;
    if (onDismiss == null) {
      close<Object?>(null);
    } else {
      await onDismiss(_navigatorKey.currentState?.canPop() ?? false);
    }
  }

  @override
  void dispose() {
    _releaseDismiss();
    super.dispose();
  }

  void close<T>(T? result) => Navigator.of(context).pop<T>(result);

  @override
  Widget build(BuildContext context) => CommonPopScope(
    onPop: (_) async {
      final navigator = _navigatorKey.currentState!;
      if (navigator.canPop()) {
        navigator.pop();
      } else {
        (widget.onExit ?? () => close<Object?>(null))();
      }
      return false;
    },
    child: PagedSheet(
      child: SheetPagesNavigator(
        key: _navigatorKey,
        onGenerateInitialRoutes: (_, _) => [
          _PagedSheetRootRoute(
            builder: widget.builder,
            onClose: (result) {
              final onExit = widget.onExit;
              if (result == null && onExit != null) {
                onExit();
              } else {
                close<Object?>(result);
              }
            },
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
  // The root stays alive while onClose decides whether to dismiss its sheet.
  // ignore: must_call_super
  bool didPop(Object? result) {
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
