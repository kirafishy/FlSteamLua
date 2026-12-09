import 'package:fl_steam_lua/ui/liquid_glass.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('first glass frame captures its pane without render errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LiquidGlassScope(
          enabled: true,
          quality: LiquidGlassQuality.ultra,
          child: LiquidGlassHost(
            enabled: true,
            child: Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: LiquidGlass(
                  style: LiquidGlassStyle(tint: Colors.white, blur: 12),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(LiquidGlassHost.debugLastCapture!.panes, isNotEmpty);
    expect(tester.takeException(), isNull);
  });
}
