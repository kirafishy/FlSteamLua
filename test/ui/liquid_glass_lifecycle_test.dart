import 'dart:async';

import 'package:fl_steam_lua/ui/liquid_glass.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _background = Color(0xFFFF0000);

Widget _scene({ValueListenable<bool>? suspended}) => MaterialApp(
  home: LiquidGlassScope(
    enabled: true,
    child: LiquidGlassHost(
      enabled: true,
      suspended: suspended,
      child: Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: _background)),
          const Positioned(
            left: 100,
            top: 100,
            width: 200,
            height: 100,
            child: LiquidGlass(
              style: LiquidGlassStyle(tint: Colors.transparent, blur: 0),
            ),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  setUp(() => LiquidGlassHost.debugLastCapture = null);

  testWidgets('background callbacks release captures without a frame', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    final held = LiquidGlassHost.debugHeldCaptures;
    await tester.pumpWidget(_scene());
    await tester.pumpAndSettle();

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      final atlas = LiquidGlassHost.debugLastCapture!.panes.single.atlas;
      expect(atlas.debugDisposed, isFalse);
      expect(LiquidGlassHost.debugHeldCaptures, held + 1);

      tester.binding.handleAppLifecycleStateChanged(state);
      expect(tester.binding.framesEnabled, isFalse);
      expect(atlas.debugDisposed, isTrue);
      expect(LiquidGlassHost.debugHeldCaptures, held);

      // An already queued composite must not recreate captures while hidden.
      await tester.pump();
      expect(LiquidGlassHost.debugHeldCaptures, held);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final restored = LiquidGlassHost.debugLastCapture!.panes.single;
      expect(restored.atlas, isNot(same(atlas)));
      expect(restored.atlas.debugDisposed, isFalse);
      expect(LiquidGlassHost.debugHeldCaptures, held + 1);
      final bytes = (await tester.runAsync(restored.atlas.toByteData))!;
      final point =
          restored.place.topLeft +
          (restored.pane.center - restored.slot.topLeft) * restored.scale;
      final offset =
          (point.dy.floor() * restored.atlas.width + point.dx.floor()) * 4;
      expect(bytes.getUint8(offset), 255);
      expect(bytes.getUint8(offset + 1), 0);
      expect(bytes.getUint8(offset + 2), 0);
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    expect(LiquidGlassHost.debugHeldCaptures, held);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a host first mounted hidden captures only after resume', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    final held = LiquidGlassHost.debugHeldCaptures;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pumpWidget(_scene());
    expect(LiquidGlassHost.debugHeldCaptures, held);
    expect(LiquidGlassHost.debugLastCapture, isNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(LiquidGlassHost.debugHeldCaptures, held + 1);
    expect(
      LiquidGlassHost.debugLastCapture!.panes.single.atlas.debugDisposed,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(LiquidGlassHost.debugHeldCaptures, held);
  });

  testWidgets(
    'shared idle signal retains short hides and releases without paint',
    (tester) async {
      final suspended = ValueNotifier(false);
      addTearDown(suspended.dispose);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final held = LiquidGlassHost.debugHeldCaptures;
      await tester.pumpWidget(_scene(suspended: suspended));
      await tester.pumpAndSettle();
      final first = LiquidGlassHost.debugLastCapture!.panes.single.atlas;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      final shortIdle = Timer(
        const Duration(seconds: 15),
        () => suspended.value = true,
      );
      await tester.binding.delayed(const Duration(seconds: 14));
      expect(first.debugDisposed, isFalse);
      expect(LiquidGlassHost.debugHeldCaptures, held + 1);
      shortIdle.cancel();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(LiquidGlassHost.debugLastCapture!.panes.single.atlas, same(first));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      final longIdle = Timer(
        const Duration(seconds: 15),
        () => suspended.value = true,
      );
      addTearDown(longIdle.cancel);
      await tester.binding.delayed(const Duration(seconds: 14));
      expect(first.debugDisposed, isFalse);
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(suspended.value, isTrue);
      expect(tester.binding.framesEnabled, isFalse);
      expect(first.debugDisposed, isTrue);
      expect(LiquidGlassHost.debugHeldCaptures, held);

      await tester.pump();
      expect(LiquidGlassHost.debugHeldCaptures, held);
      suspended.value = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final restored = LiquidGlassHost.debugLastCapture!.panes.single.atlas;
      expect(restored, isNot(same(first)));
      expect(restored.debugDisposed, isFalse);
      expect(LiquidGlassHost.debugHeldCaptures, held + 1);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      suspended.value = true;
      expect(LiquidGlassHost.debugHeldCaptures, held);
      expect(tester.takeException(), isNull);
    },
  );
}
