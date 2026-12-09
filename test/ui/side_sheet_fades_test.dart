import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:ui' as graphics;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('side sheets share FloatingHeader and fade the body bottom', (
    tester,
  ) async {
    final captureKey = GlobalKey();
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Center(
          child: RepaintBoundary(
            key: captureKey,
            child: SizedBox(
              width: 400,
              height: 420,
              child: ColoredBox(
                color: Colors.white,
                child: flapp.SideSheetScaffold(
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
      of: find.byType(flapp.SideSheetScaffold),
      matching: find.byType(ui.FloatingHeader),
    );
    expect(header, findsOneWidget);
    final bottom = find.byKey(const ValueKey('side-sheet-bottom-fade'));
    expect(bottom, findsOneWidget);
    final fade = tester.widget<flapp.FadeEdge>(bottom);
    expect(fade.side, flapp.FadeEdgeSide.bottom);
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
      const TestApp(
        home: flapp.AppScaffold(title: 'Page fixture', body: SizedBox.expand()),
      ),
    );
    expect(find.byType(ui.FloatingHeader), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
