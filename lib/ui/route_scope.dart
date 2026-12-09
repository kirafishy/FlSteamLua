// From Prism UI cae9a43572bddb9b20b9350ef7fde3f434a758c7.
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'sheet_navigator.dart';

/// Marks [page] as built by [route], for [routeOf].
Widget scopePageRoute(ModalRoute<Object?> route, Widget page) =>
    _PageRouteScope(route: route, child: page);

/// Reads page identity without rebuilding it when the route is covered.
ModalRoute<Object?>? routeOf(BuildContext context) {
  final scoped = context
      .dependOnInheritedWidgetOfExactType<_PageRouteScope>()
      ?.route;
  if (scoped != null &&
      identical(scoped.navigator, Navigator.maybeOf(context))) {
    return scoped;
  }
  return ModalRoute.of(context);
}

/// The page's route and the routes of sheets carrying its navigator.
Iterable<ModalRoute<Object?>> routesCarrying(BuildContext context) sync* {
  var route = routeOf(context);
  while (route != null) {
    yield route;
    final navigator = route.navigator;
    if (navigator == null ||
        !navigator.mounted ||
        navigator.widget is! SheetPagesNavigator) {
      return;
    }
    route = routeOf(navigator.context);
  }
}

Future<void> whenRouteSettled(BuildContext context) async {
  final routes = routesCarrying(context).toList();
  for (final route in routes) {
    await _whenSettled(route);
  }
}

bool isRouteArriving(BuildContext context) => routesCarrying(context)
    .any((route) => route.offstage || (route.animation?.isAnimating ?? false));

Future<void> _whenSettled(ModalRoute<Object?> route) async {
  // HeroController first builds a pushed route offstage at animation value 1.
  while (route.offstage && route.isActive) {
    await SchedulerBinding.instance.endOfFrame;
  }
  final animation = route.animation;
  if (animation != null) {
    await _whenStill(animation);
  }
}

Future<void> _whenStill(Animation<double> animation) {
  if (!animation.isAnimating) {
    return Future.value();
  }
  final completer = Completer<void>();
  void handleStatus(AnimationStatus status) {
    if (status.isAnimating) {
      return;
    }
    animation.removeStatusListener(handleStatus);
    completer.complete();
  }

  animation.addStatusListener(handleStatus);
  return completer.future;
}

class _PageRouteScope extends InheritedWidget {
  const _PageRouteScope({required this.route, required super.child});

  final ModalRoute<Object?> route;

  @override
  bool updateShouldNotify(_PageRouteScope oldWidget) =>
      !identical(route, oldWidget.route);
}
