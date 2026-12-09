// Adapted from prism_ui cae9a43572bddb9b20b9350ef7fde3f434a758c7.
// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  test('the fast inner region stays beyond the complete optical rim', () {
    final colors = ColorScheme.fromSeed(seedColor: const Color(0xff0000ff));
    final menu = LiquidGlassStyle.menu(colors);
    const card = Rect.fromLTWH(0, 0, 270, 170);
    final inner = liquidGlassInner(card, 34, card.size, menu, shine: true);
    expect(inner.left, closeTo(24.11, 0.01));
    expect(inner.top, closeTo(24.11, 0.01));
    expect(inner.right, closeTo(245.89, 0.01));
    expect(inner.bottom, closeTo(145.89, 0.01));
    const small = Rect.fromLTWH(0, 0, 20, 20);
    expect(
      liquidGlassInner(small, 10, small.size, menu, shine: false),
      Rect.zero,
    );
    expect(
      liquidGlassInner(
        card,
        34,
        card.size,
        LiquidGlassStyle.lens(colors),
        shine: false,
      ),
      Rect.zero,
    );
  });

  testWidgets('nested hosts capture panes only once per frame', (tester) async {
    await tester.pumpWidget(
      const TestApp(
        home: LiquidGlassScope(
          enabled: true,
          quality: LiquidGlassQuality.standard,
          child: LiquidGlassHost(
            enabled: true,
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
      ),
    );
    final before = LiquidGlassHost.debugCaptures;
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(LiquidGlassHost.debugCaptures - before, 1);
    expect(LiquidGlassHost.debugLastCapture!.panes, hasLength(1));
  });

  testWidgets('steady haze keeps its capture while the held pane shrinks', (
    tester,
  ) async {
    Widget scene(double scale) => TestApp(
      home: LiquidGlassScope(
        enabled: true,
        quality: LiquidGlassQuality.ultra,
        child: LiquidGlassHost(
          enabled: true,
          child: Stack(
            children: [
              const Positioned.fill(
                child: RepaintBoundary(
                  child: ColoredBox(color: Color(0xffff0000)),
                ),
              ),
              Positioned(
                left: 100,
                top: 100,
                width: 200,
                height: 100,
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: const LiquidGlass(
                    style: LiquidGlassStyle(
                      tint: Colors.transparent,
                      blur: 0,
                      haze: 0.72,
                      hazeBlur: 15.6,
                    ),
                    hold: Rect.fromLTWH(0, 0, 200, 100),
                    steadyFrost: true,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(scene(1));
    final first = LiquidGlassHost.debugLastCapture!;
    expect(first.snapshots, 1);
    await tester.pumpWidget(scene(0.8));
    final next = LiquidGlassHost.debugLastCapture!;
    expect(next.snapshots, 0);
    expect(next.panes.single.atlas, same(first.panes.single.atlas));
  });

  testWidgets(
    'separate scopes sharing a group keep overlapping panes together',
    (tester) async {
      final shared = Object();
      await tester.pumpWidget(
        TestApp(
          home: LiquidGlassScope(
            enabled: true,
            quality: LiquidGlassQuality.standard,
            child: LiquidGlassHost(
              enabled: true,
              child: Stack(
                children: [
                  for (final left in [100.0, 150.0])
                    Positioned(
                      left: left,
                      top: 100,
                      width: 200,
                      height: 100,
                      child: LiquidGlassGroup(
                        shared: shared,
                        child: const LiquidGlass(
                          style: LiquidGlassStyle(tint: Colors.white),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(
        LiquidGlassHost.debugLastCapture!.panes.map((pane) => pane.level),
        [0, 0],
      );
    },
  );
}
