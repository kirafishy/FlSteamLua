import 'dart:async';
import 'dart:ui' as ui;

import 'package:flapp_ui/theme_transition.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _ThemeFixture {
  final brightness = ValueNotifier(Brightness.light);
  final boundaryKey = GlobalKey();
  late BuildContext contentContext;

  Future<void> mount(
    WidgetTester tester, {
    bool reduceMotion = false,
    bool wrapTransition = true,
    ValueListenable<bool>? suspended,
  }) async {
    addTearDown(brightness.dispose);
    await tester.pumpWidget(
      TestApp(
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
                        ? ThemeTransition(
                            reduceMotion: reduceMotion,
                            suspended: suspended,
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
      ThemeTransition.revealFrom(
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
      ThemeTransition.revealFrom(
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

  testWidgets(
    'background callbacks dispose a theme snapshot before any frame',
    (tester) async {
      final fixture = _ThemeFixture();
      await fixture.mount(tester);
      await tester.pumpAndSettle();
      final created = <ui.Image>[];
      final previousOnCreate = ui.Image.onCreate;
      ui.Image.onCreate = (image) {
        previousOnCreate?.call(image);
        created.add(image);
      };
      addTearDown(() {
        ui.Image.onCreate = previousOnCreate;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });

      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        created.clear();
        fixture.brightness.value = fixture.brightness.value == Brightness.light
            ? Brightness.dark
            : Brightness.light;
        await tester.pump();
        expect(created, isNotEmpty);
        final snapshot = created.last;
        expect(snapshot.debugDisposed, isFalse);
        final fade = tester.renderObject<RenderProxyBox>(
          find.byType(ThemeTransition),
        );
        final overlay = fade.debugLayer!.lastChild! as PictureLayer;
        final picture = overlay.picture!;
        expect(picture.debugDisposed, isFalse);

        tester.binding.handleAppLifecycleStateChanged(state);
        expect(tester.binding.framesEnabled, isFalse);
        expect(snapshot.debugDisposed, isTrue);
        expect(picture.debugDisposed, isTrue);
        expect(tester.binding.transientCallbackCount, 0);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        final currentColor = fixture.brightness.value == Brightness.dark
            ? Colors.black
            : Colors.white;
        expect(
          await fixture.pixels(tester, const [
            Offset(24, 16),
            Offset(199, 119),
          ]),
          everyElement(currentColor),
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shared idle signal keeps short theme snapshots until idle', (
    tester,
  ) async {
    final suspended = ValueNotifier(false);
    final fixture = _ThemeFixture();
    await fixture.mount(tester, suspended: suspended);
    await tester.pumpAndSettle();
    final created = <ui.Image>[];
    final previousOnCreate = ui.Image.onCreate;
    ui.Image.onCreate = (image) {
      previousOnCreate?.call(image);
      created.add(image);
    };
    addTearDown(() {
      ui.Image.onCreate = previousOnCreate;
      suspended.dispose();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    fixture.brightness.value = Brightness.dark;
    await tester.pump();
    final shortSnapshot = created.last;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final shortIdle = Timer(
      const Duration(seconds: 15),
      () => suspended.value = true,
    );
    await tester.binding.delayed(const Duration(seconds: 14));
    expect(shortSnapshot.debugDisposed, isFalse);
    shortIdle.cancel();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(shortSnapshot.debugDisposed, isFalse);
    await tester.pumpAndSettle();

    created.clear();
    fixture.brightness.value = Brightness.light;
    await tester.pump();
    final snapshot = created.last;
    final fade = tester.renderObject<RenderProxyBox>(
      find.byType(ThemeTransition),
    );
    final picture = (fade.debugLayer!.lastChild! as PictureLayer).picture!;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final longIdle = Timer(
      const Duration(seconds: 15),
      () => suspended.value = true,
    );
    addTearDown(longIdle.cancel);
    await tester.binding.delayed(const Duration(seconds: 14));
    expect(snapshot.debugDisposed, isFalse);
    expect(picture.debugDisposed, isFalse);
    await tester.binding.delayed(const Duration(seconds: 1));
    expect(suspended.value, isTrue);
    expect(tester.binding.framesEnabled, isFalse);
    expect(snapshot.debugDisposed, isTrue);
    expect(picture.debugDisposed, isTrue);
    expect(tester.binding.transientCallbackCount, 0);

    suspended.value = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      await fixture.pixels(tester, const [Offset(24, 16), Offset(199, 119)]),
      everyElement(Colors.white),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    suspended.value = true;
    expect(tester.takeException(), isNull);
  });
}
