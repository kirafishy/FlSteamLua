import 'dart:ui' as ui;

import 'package:fl_steam_lua/ui/edge_fade.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final side in FadeEdgeSide.values) {
    testWidgets('${side.name} fades only the requested viewport edges', (
      tester,
    ) async {
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 80,
              height: 120,
              child: FadeEdge(
                side: side,
                extent: 24,
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ),
        ),
      );

      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        } finally {
          image.dispose();
        }
      });
      int alphaAt(int y, {int x = 40}) =>
          pixels!.getUint8((y * 80 + x) * 4 + 3);

      expect(alphaAt(60), 255, reason: 'The viewport center remains opaque.');
      if (side == FadeEdgeSide.right) {
        expect(alphaAt(60, x: 0), 255);
        expect(alphaAt(60, x: 67), inInclusiveRange(100, 155));
        expect(alphaAt(60, x: 79), lessThan(20));
      }
      if (side == FadeEdgeSide.top || side == FadeEdgeSide.both) {
        expect(alphaAt(0), lessThan(20));
        expect(alphaAt(12), inInclusiveRange(100, 155));
      } else {
        expect(alphaAt(0), 255);
      }
      if (side == FadeEdgeSide.bottom || side == FadeEdgeSide.both) {
        expect(alphaAt(119), lessThan(20));
        expect(alphaAt(107), inInclusiveRange(100, 155));
      } else {
        expect(alphaAt(119), 255);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
