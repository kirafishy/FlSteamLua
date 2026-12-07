import 'dart:ui' as graphics;

import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('side sheets share FloatingHeader and fade the body bottom', (
    tester,
  ) async {
    final captureKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Center(
          child: RepaintBoundary(
            key: captureKey,
            child: SizedBox(
              width: 400,
              height: 420,
              child: ColoredBox(
                color: Colors.white,
                child: ui.SideSheetScaffold(
                  title: 'Sheet fixture',
                  body: const ColoredBox(color: Colors.black),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final header = find.descendant(
      of: find.byType(ui.SideSheetScaffold),
      matching: find.byType(ui.FloatingHeader),
    );
    expect(header, findsOneWidget);
    final bottom = find.byKey(const ValueKey('side-sheet-bottom-fade'));
    expect(bottom, findsOneWidget);
    final fade = tester.widget<ui.FadeEdge>(bottom);
    expect(fade.side, ui.FadeEdgeSide.bottom);
    expect(fade.extent, 24);

    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final pixels = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        return await image.toByteData(format: graphics.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
    });
    int lightnessAt(int y) => pixels!.getUint8((y * 400 + 360) * 4);
    expect(lightnessAt(200), 0);
    expect(lightnessAt(58), greaterThan(lightnessAt(74)));
    expect(lightnessAt(74), greaterThan(lightnessAt(87)));
    expect(lightnessAt(87), lessThan(5));
    expect(lightnessAt(397), lessThan(30));
    expect(lightnessAt(407), inInclusiveRange(105, 155));
    expect(lightnessAt(419), greaterThan(240));
    expect(tester.takeException(), isNull);
  });

  testWidgets('page app bars use the same FloatingHeader', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ui.CommonScaffold(title: 'Page fixture', body: SizedBox.expand()),
      ),
    );
    expect(find.byType(ui.FloatingHeader), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
