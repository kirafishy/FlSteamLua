import 'dart:ui' as ui;

import 'package:fl_steam_lua/ui/theme_cross_fade.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _ThemeFixture {
  final brightness = ValueNotifier(Brightness.light);
  final boundaryKey = GlobalKey();
  late BuildContext contentContext;

  Future<void> mount(
    WidgetTester tester, {
    bool reduceMotion = false,
    bool wrapTransition = true,
  }) async {
    addTearDown(brightness.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 200,
              height: 120,
              child: ValueListenableBuilder(
                valueListenable: brightness,
                builder: (context, value, _) {
                  final child = Builder(
                    builder: (context) {
                      contentContext = context;
                      return ColoredBox(
                        color: Theme.of(context).brightness == Brightness.light
                            ? Colors.white
                            : Colors.black,
                      );
                    },
                  );
                  return Theme(
                    data: ThemeData(brightness: value),
                    child: wrapTransition
                        ? ThemeCrossFade(
                            reduceMotion: reduceMotion,
                            child: child,
                          )
                        : child,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> reveal(WidgetTester tester, Brightness value) =>
      ThemeCrossFade.revealFrom(
        contentContext,
        origin:
            tester.getTopLeft(find.byKey(boundaryKey)) + const Offset(24, 16),
        change: () async => brightness.value = value,
      );

  Future<List<Color>> pixels(WidgetTester tester, List<Offset> points) async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final colors = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return [
          for (final point in points)
            Color.fromARGB(
              data.getUint8(
                (point.dy.toInt() * 200 + point.dx.toInt()) * 4 + 3,
              ),
              data.getUint8((point.dy.toInt() * 200 + point.dx.toInt()) * 4),
              data.getUint8(
                (point.dy.toInt() * 200 + point.dx.toInt()) * 4 + 1,
              ),
              data.getUint8(
                (point.dy.toInt() * 200 + point.dx.toInt()) * 4 + 2,
              ),
            ),
        ];
      } finally {
        image.dispose();
      }
    });
    return colors!;
  }
}

void main() {
  testWidgets('both theme directions reveal a circle from the global click', (
    tester,
  ) async {
    final fixture = _ThemeFixture();
    await fixture.mount(tester);
    for (final target in [Brightness.dark, Brightness.light]) {
      final oldColor = target == Brightness.dark ? Colors.white : Colors.black;
      final newColor = target == Brightness.dark ? Colors.black : Colors.white;
      var completed = false;
      final transition = fixture.reveal(tester, target).then((_) {
        completed = true;
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(completed, isFalse);
      expect(
        await fixture.pixels(tester, const [
          Offset(24, 16),
          Offset(100, 16),
          Offset(24, 92),
          Offset(180, 105),
        ]),
        [newColor, newColor, newColor, oldColor],
        reason: 'The same circular distance is revealed on both axes.',
      );
      await tester.pumpAndSettle();
      await transition;
      expect(completed, isTrue);
      expect(
        await fixture.pixels(tester, const [
          Offset(0, 0),
          Offset(199, 0),
          Offset(0, 119),
          Offset(199, 119),
        ]),
        everyElement(newColor),
        reason: 'The reveal must reach every corner before it is removed.',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion applies the new theme in one frame', (
    tester,
  ) async {
    final fixture = _ThemeFixture();
    await fixture.mount(tester, reduceMotion: true);
    final transition = fixture.reveal(tester, Brightness.dark);
    await tester.pump();
    await transition;
    expect(
      await fixture.pixels(tester, const [Offset(24, 16), Offset(199, 119)]),
      everyElement(Colors.black),
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('ordinary theme changes retain the existing uniform fade', (
    tester,
  ) async {
    final fixture = _ThemeFixture();
    await fixture.mount(tester);
    fixture.brightness.value = Brightness.dark;
    await tester.pump();
    await tester.pump(kThemeAnimationDuration ~/ 2);
    final colors = await fixture.pixels(tester, const [
      Offset(24, 16),
      Offset(199, 119),
    ]);
    expect(colors.first, colors.last);
    expect(colors.first.toARGB32() & 255, inInclusiveRange(100, 155));
    await tester.pumpAndSettle();
  });

  testWidgets('unchanged and failed requests do not leak a reveal origin', (
    tester,
  ) async {
    final fixture = _ThemeFixture();
    await fixture.mount(tester);
    final unchanged = fixture.reveal(tester, Brightness.light);
    await tester.pump();
    await unchanged;
    await expectLater(
      ThemeCrossFade.revealFrom(
        fixture.contentContext,
        origin: const Offset(20, 20),
        change: () async => throw StateError('Settings write failed'),
      ),
      throwsStateError,
    );
    fixture.brightness.value = Brightness.dark;
    await tester.pump();
    await tester.pump(kThemeAnimationDuration ~/ 2);
    final colors = await fixture.pixels(tester, const [
      Offset(24, 16),
      Offset(199, 119),
    ]);
    expect(colors.first, colors.last);
    expect(colors.first.toARGB32() & 255, inInclusiveRange(100, 155));
    await tester.pumpAndSettle();
  });

  testWidgets('missing transition host still applies the requested change', (
    tester,
  ) async {
    final fixture = _ThemeFixture();
    await fixture.mount(tester, wrapTransition: false);
    await fixture.reveal(tester, Brightness.dark);
    await tester.pump();
    expect(fixture.brightness.value, Brightness.dark);
  });
}
