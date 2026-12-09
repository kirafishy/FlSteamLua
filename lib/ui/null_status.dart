// From prism_ui cae9a43572bddb9b20b9350ef7fde3f434a758c7 (FlClash deba70d).
// FlSteamLua's illustrations, search status and refresh behavior retained.
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import 'context.dart';
import 'dashboard_card.dart' show ShapeBadge;
import 'icons/icons.dart';
import 'loading.dart';
import 'localization.dart';
import 'motion.dart' show commonDuration;
import 'route_motion_hold.dart';
import 'route_scope.dart';
import 'surface.dart';
import 'typography.dart';

enum NullStatusIllustration { data, search, lua, steam, achievement, error }

const minimumLoadingDuration = Duration(milliseconds: 400);

class NullStatusSwitcher extends StatefulWidget {
  const NullStatusSwitcher({
    super.key,
    this.isLoading = false,
    this.isEmpty = false,
    this.isSearching = false,
    this.loadingStatus,
    this.nullStatus,
    this.searchStatus,
    required this.child,
  });

  final bool isLoading;
  final bool isEmpty;
  final bool isSearching;
  final Widget? loadingStatus;
  final NullStatus? nullStatus;
  final NullStatus? searchStatus;
  final Widget child;

  @override
  State<NullStatusSwitcher> createState() => _NullStatusSwitcherState();
}

class _NullStatusSwitcherState extends State<NullStatusSwitcher> {
  static const _exitDuration = Duration(milliseconds: 150);

  late var _revealed = !widget.isLoading;
  late var _loadingStatus = widget.loadingStatus;
  Completer<void>? _shownLongEnough;
  Timer? _floor;
  var _revealing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_revealed && _shownLongEnough == null && _arrivesOnRoute()) {
      final shown = _shownLongEnough = Completer<void>();
      _floor = Timer(minimumLoadingDuration, shown.complete);
    }
  }

  bool _arrivesOnRoute() =>
      isRouteArriving(context) ||
      routesCarrying(context).any((route) => !route.isFirst);

  @override
  void didUpdateWidget(NullStatusSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The status must leave with the same transition even if its caller drops it.
    _loadingStatus = widget.loadingStatus ?? _loadingStatus;
    if (widget.isLoading || _revealed) {
      return;
    }
    if (_shownLongEnough == null) {
      _revealed = true;
    } else {
      unawaited(_reveal());
    }
  }

  Future<void> _reveal() async {
    if (_revealing) {
      return;
    }
    _revealing = true;
    await _shownLongEnough!.future;
    if (!mounted) {
      return;
    }
    if (isRouteArriving(context)) {
      await whenRouteSettled(context);
      // The bar items start fading in on the frame after the route settles.
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted) {
        return;
      }
    }
    await whenNothingAnimates(besides: _loadingStatus == null ? 1 : 0);
    if (mounted && !_isLeaving(routesCarrying(context))) {
      setState(() => _revealed = true);
    }
  }

  @override
  void dispose() {
    _floor?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slot = switch ((widget.isEmpty, widget.isSearching)) {
      _ when widget.isLoading || !_revealed => _NullStatusSlot.loading,
      (true, true) => _NullStatusSlot.search,
      (true, false) => _NullStatusSlot.empty,
      (false, _) => _NullStatusSlot.content,
    };
    return AnimatedSwitcher(
      duration: context.motionDuration(commonDuration),
      reverseDuration: context.motionDuration(_exitDuration),
      switchInCurve: Easing.emphasizedDecelerate,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Align(
        alignment: Alignment.center,
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: current?.key == const ValueKey(_NullStatusSlot.content)
              ? <Widget>[current!, ...previous]
              : <Widget>[...previous, ?current],
        ),
      ),
      transitionBuilder: (child, animation) => switch (child.key) {
        const ValueKey(_NullStatusSlot.content) => _SurfaceVeil(
          animation: animation,
          child: child,
        ),
        const ValueKey(_NullStatusSlot.loading) when _loadingStatus == null =>
          ActivityPresence(animation: animation, child: child),
        _ => ActivityPresence(
          animation: animation,
          child: FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: animation.drive(Tween(begin: 0.92, end: 1.0)),
              child: child,
            ),
          ),
        ),
      },
      child: KeyedSubtree(
        key: ValueKey(slot),
        child: switch (slot) {
          _NullStatusSlot.loading =>
            _loadingStatus ?? const Center(child: CommonCircleLoading.page()),
          _NullStatusSlot.search =>
            widget.searchStatus ??
                NullStatus(
                  label: context.l10n.noSearchResults,
                  illustration: NullStatusIllustration.search,
                ),
          _NullStatusSlot.empty => widget.nullStatus ?? const SizedBox.expand(),
          _NullStatusSlot.content => widget.child,
        },
      ),
    );
  }
}

bool _isLeaving(Iterable<ModalRoute<Object?>> routes) => routes.any(
  (route) =>
      !route.isActive ||
      (!route.isCurrent &&
          switch (route.animation?.status) {
            AnimationStatus.reverse || AnimationStatus.dismissed => true,
            _ => false,
          }),
);

class _SurfaceVeil extends StatelessWidget {
  const _SurfaceVeil({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = SurfaceScope.of(context).colorOf(context.colorScheme);
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        IgnorePointer(
          child: AnimatedBuilder(
            animation: animation,
            builder: (_, _) => animation.value >= 1
                ? const SizedBox.shrink()
                : ColoredBox(
                    color: color.withValues(alpha: 1 - animation.value),
                  ),
          ),
        ),
      ],
    );
  }
}

enum _NullStatusSlot { loading, empty, search, content }

class NullStatus extends StatefulWidget {
  const NullStatus({
    super.key,
    this.label,
    this.description,
    this.action,
    this.illustration = NullStatusIllustration.data,
    this.scrollable = true,
  });

  final String? label;
  final String? description;
  final Widget? action;
  final NullStatusIllustration illustration;
  final bool scrollable;

  static double illustrationDimensionOf(BuildContext context) =>
      MediaQuery.sizeOf(context).height < 560 ? 120 : 160;

  @override
  State<NullStatus> createState() => _NullStatusState();
}

class _NullStatusState extends State<NullStatus>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isDismissed && !MediaQuery.disableAnimationsOf(context)) {
      _controller.forward();
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: CurvedAnimation(
              parent: _controller,
              curve: const Interval(0, .75, curve: Curves.easeOut),
            ),
            child: ScaleTransition(
              scale: CurvedAnimation(
                parent: _controller,
                curve: const Interval(0, .8, curve: Curves.easeOutBack),
              ),
              child: _illustration(context),
            ),
          ),
          if (widget.label case final label?) ...[
            const SizedBox(height: 18),
            FadeTransition(
              opacity: CurvedAnimation(
                parent: _controller,
                curve: const Interval(.2, .85, curve: Curves.easeOut),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: AppTextStyle.headline.of(context),
              ),
            ),
          ],
          if (widget.description case final description?) ...[
            const SizedBox(height: 8),
            FadeTransition(
              opacity: CurvedAnimation(
                parent: _controller,
                curve: const Interval(.32, 1, curve: Curves.easeOut),
              ),
              child: Text(
                description,
                textAlign: TextAlign.center,
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ),
          ],
          if (widget.action case final action?) ...[
            const SizedBox(height: 24),
            FadeTransition(
              opacity: CurvedAnimation(
                parent: _controller,
                curve: const Interval(.45, 1, curve: Curves.easeOut),
              ),
              child: action,
            ),
          ],
        ],
      ),
    );
    const padding = EdgeInsets.symmetric(horizontal: 32, vertical: 24);
    return Align(
      alignment: const Alignment(0, -.18),
      child: widget.scrollable
          ? SingleChildScrollView(padding: padding, child: content)
          : Padding(padding: padding, child: content),
    );
  }

  Widget _illustration(BuildContext context) {
    final (shape, glyph) = switch (widget.illustration) {
      NullStatusIllustration.data => (
        MaterialShapes.cookie12Sided,
        AppGlyphs.resources,
      ),
      NullStatusIllustration.search => (
        MaterialShapes.flower,
        AppGlyphs.search,
      ),
      NullStatusIllustration.lua => (
        MaterialShapes.cookie6Sided,
        AppGlyphs.code,
      ),
      NullStatusIllustration.steam => (
        MaterialShapes.sunny,
        AppGlyphs.profiles,
      ),
      NullStatusIllustration.achievement => (
        MaterialShapes.cookie9Sided,
        AppGlyphs.star,
      ),
      NullStatusIllustration.error => (
        MaterialShapes.softBurst,
        AppGlyphs.error,
      ),
    };
    return ShapeBadge(
      shape: shape,
      color: context.colorScheme.primaryContainer,
      size: NullStatus.illustrationDimensionOf(context),
      rotation: .08,
      child: GlyphIcon(
        glyph,
        size: 54,
        fill: .12,
        color: context.colorScheme.onPrimaryContainer,
      ),
    );
  }
}
