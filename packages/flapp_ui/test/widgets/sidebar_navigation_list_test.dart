import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;

import 'dart:ui' as graphics;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('sidebar list shares selection and moving indicator behavior', (
    tester,
  ) async {
    var selected = 0;
    var reduceMotion = false;
    late StateSetter update;
    final changes = <int>[];
    const indicator = ValueKey('sidebar-navigation-indicator');
    const items = [
      flapp.SidebarNavigationItem(
        key: ValueKey('navigation-main'),
        value: 0,
        label: 'Main',
        glyph: flapp.AppGlyphs.sliders,
      ),
      flapp.SidebarNavigationItem(
        key: ValueKey('navigation-user'),
        value: 1,
        label: 'User',
        glyph: flapp.AppGlyphs.account,
      ),
      flapp.SidebarNavigationItem(
        key: ValueKey('navigation-files'),
        value: 2,
        label: 'Files and metadata',
        glyph: flapp.AppGlyphs.resources,
      ),
    ];
    await tester.pumpWidget(
      TestApp(
        theme: ui.ThemeData(),

        home: TestPage(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 240,
              child: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return flapp.SidebarNavigationList<int>(
                    items: items,
                    value: selected,
                    reduceMotion: reduceMotion,
                    onChanged: (value) {
                      changes.add(value);
                      setState(() => selected = value);
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );

    ui.NavigationSelectionFill surface(String key) =>
        tester.widget<ui.NavigationSelectionFill>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(ui.NavigationSelectionFill),
          ),
        );

    final scheme = Theme.of(
      tester.element(find.byKey(const ValueKey('navigation-main'))),
    ).colorScheme;
    final selectedFill = scheme.onSurface.withValues(alpha: .08);
    expect(surface('navigation-main').color, selectedFill);
    expect(surface('navigation-main').selected, isTrue);
    expect(surface('navigation-files').selected, isFalse);
    final initial = tester.getRect(find.byKey(indicator));

    await tester.tap(find.byKey(const ValueKey('navigation-files')));
    await tester.pump();
    expect(changes, [2]);
    expect(surface('navigation-main').selected, isFalse);
    expect(surface('navigation-files').selected, isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    final during = tester.getRect(find.byKey(indicator));
    final destination = tester.getCenter(
      find.byKey(const ValueKey('navigation-files')),
    );
    expect(during.center.dy, greaterThan(initial.center.dy));
    expect(during.center.dy, lessThan(destination.dy));
    expect(during.height, greaterThan(initial.height));
    await tester.pumpAndSettle();
    final settled = tester.getRect(find.byKey(indicator));
    expect(settled.center.dy, closeTo(destination.dy, .01));
    expect(settled.height, closeTo(initial.height, .01));

    update(() => reduceMotion = true);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('navigation-user')));
    await tester.pump();
    final reduced = tester.getRect(find.byKey(indicator));
    expect(changes, [2, 1]);
    expect(
      reduced.center.dy,
      closeTo(
        tester.getCenter(find.byKey(const ValueKey('navigation-user'))).dy,
        .01,
      ),
    );
    expect(reduced.height, closeTo(initial.height, .01));
    expect(surface('navigation-user').selected, isTrue);
    expect(surface('navigation-user').reduceMotion, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'sidebar handles hover and keyboard input while skipping disabled items',
    (tester) async {
      var selected = 0;
      final changes = <int>[];
      final boundaryKey = GlobalKey();
      const main = ValueKey('navigation-main');
      const disabled = ValueKey('navigation-disabled');
      const user = ValueKey('navigation-user');
      await tester.pumpWidget(
        TestApp(
          theme: ui.ThemeData(),

          home: TestPage(
            child: RepaintBoundary(
              key: boundaryKey,
              child: Builder(
                builder: (context) => ColoredBox(
                  color: Theme.of(context).colorScheme.surface,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 240,
                      child: StatefulBuilder(
                        builder: (context, setState) =>
                            flapp.SidebarNavigationList<int>(
                              items: const [
                                flapp.SidebarNavigationItem(
                                  key: main,
                                  value: 0,
                                  label: 'Main',
                                  glyph: flapp.AppGlyphs.sliders,
                                ),
                                flapp.SidebarNavigationItem(
                                  key: disabled,
                                  value: 2,
                                  label: 'Unavailable',
                                  glyph: flapp.AppGlyphs.layers,
                                  enabled: false,
                                  disabledTooltip:
                                      'Unavailable in single-player mode',
                                ),
                                flapp.SidebarNavigationItem(
                                  key: user,
                                  value: 1,
                                  label: 'User',
                                  glyph: flapp.AppGlyphs.account,
                                ),
                              ],
                              value: selected,
                              onChanged: (value) {
                                changes.add(value);
                                setState(() => selected = value);
                              },
                            ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<Color> pixelAt(Offset global) async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final local = boundary.globalToLocal(global);
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            return await image.toByteData(
              format: graphics.ImageByteFormat.rawRgba,
            );
          } finally {
            image.dispose();
          }
        });
        final offset =
            (local.dy.toInt() * boundary.size.width.toInt() +
                local.dx.toInt()) *
            4;
        return Color.fromARGB(
          bytes!.getUint8(offset + 3),
          bytes.getUint8(offset),
          bytes.getUint8(offset + 1),
          bytes.getUint8(offset + 2),
        );
      }

      BorderSide focusSide(Key key) {
        final ring = find.descendant(
          of: find.byKey(key),
          matching: find.byType(ui.FocusRing),
        );
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: ring,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as ShapeDecoration;
        return (decoration.shape as OutlinedBorder).side;
      }

      final scheme = Theme.of(tester.element(find.byKey(user))).colorScheme;
      final userRect = tester.getRect(find.byKey(user));
      final hoverPoint = Offset(userRect.right - 16, userRect.center.dy);
      final beforeHover = await pixelAt(hoverPoint);
      expect(focusSide(main), BorderSide.none);
      expect(focusSide(disabled), BorderSide.none);
      expect(focusSide(user), BorderSide.none);

      final disabledInk = tester.widget<ui.PressRegion>(
        find.descendant(
          of: find.byKey(disabled),
          matching: find.byType(ui.PressRegion),
        ),
      );
      expect(disabledInk.onTap, isNull);
      expect(
        tester.widget<Text>(find.text('Unavailable')).style?.color,
        scheme.onSurface.withValues(alpha: .38),
      );
      await tester.tap(find.byKey(disabled));
      await tester.pumpAndSettle();
      expect(find.text('Unavailable in single-player mode'), findsOneWidget);
      expect(changes, isEmpty);
      expect(focusSide(disabled), BorderSide.none);
      RawTooltip.dismissAllToolTips();
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(300, 200));
      await mouse.moveTo(tester.getCenter(find.byKey(user)));
      await tester.pumpAndSettle();
      final hovered = await pixelAt(hoverPoint);
      expect(hovered, isNot(beforeHover));
      expect(hovered, isNot(scheme.surface));
      expect(changes, isEmpty);
      expect(focusSide(user), BorderSide.none);

      await mouse.moveTo(const Offset(300, 200));
      await tester.pumpAndSettle();
      expect(await pixelAt(hoverPoint), beforeHover);
      await mouse.removePointer();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusSide(main).style, BorderStyle.solid);
      expect(focusSide(main).width, greaterThan(0));
      expect(focusSide(main).color, scheme.primary);
      expect(focusSide(user), BorderSide.none);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusSide(main), BorderSide.none);
      expect(focusSide(disabled), BorderSide.none);
      expect(focusSide(user).style, BorderStyle.solid);
      expect(focusSide(user).color, scheme.primary);
      expect(changes, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(changes, [1]);
      final selectedSurface = tester.widget<ui.NavigationSelectionFill>(
        find.descendant(
          of: find.byKey(user),
          matching: find.byType(ui.NavigationSelectionFill),
        ),
      );
      expect(selectedSurface.selected, isTrue);
      expect(selectedSurface.color, scheme.onSurface.withValues(alpha: .08));
      expect(
        tester
            .getRect(find.byKey(const ValueKey('sidebar-navigation-indicator')))
            .center
            .dy,
        closeTo(tester.getCenter(find.byKey(user)).dy, .01),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
