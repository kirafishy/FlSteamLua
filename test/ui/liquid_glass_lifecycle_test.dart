import 'package:fl_steam_lua/ui/liquid_glass.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _background = Color(0xFFFF0000);

Widget _scene() => MaterialApp(
  home: LiquidGlassScope(
    enabled: true,
    child: LiquidGlassHost(
      enabled: true,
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

  testWidgets(
    'disposing a host releases captures and remounting redraws them',
    (tester) async {
      final held = LiquidGlassHost.debugHeldCaptures;
      await tester.pumpWidget(_scene());
      await tester.pumpAndSettle();
      final first = LiquidGlassHost.debugLastCapture!.panes.single.atlas;
      expect(first.debugDisposed, isFalse);
      expect(LiquidGlassHost.debugHeldCaptures, held + 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(first.debugDisposed, isTrue);
      expect(LiquidGlassHost.debugHeldCaptures, held);

      await tester.pumpWidget(_scene());
      await tester.pumpAndSettle();
      final restored = LiquidGlassHost.debugLastCapture!.panes.single;
      expect(restored.atlas, isNot(same(first)));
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
      await tester.pumpWidget(const SizedBox.shrink());
      expect(restored.atlas.debugDisposed, isTrue);
      expect(LiquidGlassHost.debugHeldCaptures, held);
    },
  );
}
