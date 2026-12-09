// From FlClash 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Presentation imports adapted for FlSteamLua. SPDX-License-Identifier: GPL-3.0-only
// Dismiss routing and inset handling from Prism UI cae9a43572bddb9b20b9350ef7fde3f434a758c7.
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'color.dart';
import 'context.dart';
import 'dialog.dart';
import 'inherited.dart';
import 'paged_sheet.dart';
import 'scroll.dart';
import 'sheet_navigator.dart';
import 'shape.dart';
import 'surface.dart';

const double _width = 440;
const double _maxHeight = 720;
const double _margin = 40;

/// A form in a card centered over the navigator, moving as a dialog does.
class FormSheetRoute<T> extends PopupRoute<T>
    with SheetCoverRouteMixin<T>, AlertMotionRouteMixin<T>, AlertHostRoute<T> {
  FormSheetRoute({
    required this.builder,
    required this.barrierColor,
    required this.barrierLabel,
    this.backgroundColor,
  });

  final WidgetBuilder builder;
  final Color? backgroundColor;

  @override
  final Color barrierColor;

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;

  final _dismissHandler = ValueNotifier<SheetDismissHandler?>(null);

  @override
  VoidCallback get onBarrierDismiss =>
      () => unawaited(_dismiss());

  Future<void> _dismiss() async {
    final handler = _dismissHandler.value;
    if (handler != null) {
      await handler();
    } else {
      await navigator?.maybePop();
    }
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return ElevatedSurfaceTheme(
      child: _FormSheet(
        backgroundColor: backgroundColor,
        dismissHandler: _dismissHandler,
        builder: builder,
      ),
    );
  }

  @override
  void dispose() {
    _dismissHandler.dispose();
    super.dispose();
  }
}

class _FormSheet extends StatelessWidget {
  const _FormSheet({
    required this.backgroundColor,
    required this.dismissHandler,
    required this.builder,
  });

  final Color? backgroundColor;
  final ValueNotifier<SheetDismissHandler?> dismissHandler;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(_margin)
              .copyWith(bottom: _margin + keyboard),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _width,
                maxHeight: _maxHeight,
              ),
              child: SizedBox(
                width: double.infinity,
                child: Material(
                  color:
                      backgroundColor ??
                      SurfaceLevel.page.colorOf(theme.colorScheme),
                  shape: AppShape.xxl,
                  clipBehavior: Clip.antiAlias,
                  child: Builder(
                    builder: (context) => MediaQuery.removeViewInsets(
                      context: context,
                      removeBottom: true,
                      child: SurfaceScope(
                        level: SurfaceLevel.page,
                        child: ScrollbarMetricsScope.sheet(
                          child: SheetDismissScope(
                            handler: dismissHandler,
                            child: Builder(builder: builder),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> showFormSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
}) {
  return sheetNavigatorOf(context).push<T>(
    FormSheetRoute<T>(
      builder: builder,
      backgroundColor: backgroundColor,
      barrierColor: context.colorScheme.modalScrim,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

/// A form sheet whose rows can push [PagedSheetRoute] pages in the same card.
Future<T?> showPagedFormSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  VoidCallback? onExit,
  FutureOr<void> Function(bool hasPushedPages)? onDismiss,
}) => showFormSheet<T>(
  context: context,
  backgroundColor: backgroundColor,
  builder: (_) =>
      NestedPagedSheet(builder: builder, onExit: onExit, onDismiss: onDismiss),
);
