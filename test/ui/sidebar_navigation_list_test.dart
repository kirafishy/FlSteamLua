import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'sidebar list shares selection and moving indicator behavior',
    (tester) async {
      var selected = 0;
      var reduceMotion = false;
      late StateSetter update;
      final changes = <int>[];
      const indicator = ValueKey('sidebar-navigation-indicator');
      const items = [
        ui.SidebarNavigationItem(
          key: ValueKey('navigation-main'),
          value: 0,
          label: 'Main',
          glyph: ui.AppGlyphs.sliders,
        ),
        ui.SidebarNavigationItem(
          key: ValueKey('navigation-user'),
          value: 1,
          label: 'User',
          glyph: ui.AppGlyphs.account,
        ),
        ui.SidebarNavigationItem(
          key: ValueKey('navigation-files'),
          value: 2,
          label: 'Files and metadata',
          glyph: ui.AppGlyphs.resources,
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: ui.buildAppTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 240,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return ui.SidebarNavigationList<int>(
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

      Material surface(String key) => tester.widget<Material>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Material),
        ),
      );

      final scheme = Theme.of(
        tester.element(find.byKey(const ValueKey('navigation-main'))),
      ).colorScheme;
      final selectedFill = scheme.onSurface.withValues(alpha: .08);
      expect(surface('navigation-main').color, selectedFill);
      expect(surface('navigation-files').color, Colors.transparent);
      final initial = tester.getRect(find.byKey(indicator));

      await tester.tap(find.byKey(const ValueKey('navigation-files')));
      await tester.pump();
      expect(changes, [2]);
      expect(surface('navigation-main').color, Colors.transparent);
      expect(surface('navigation-files').color, selectedFill);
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
      expect(surface('navigation-user').color, selectedFill);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'sidebar handles hover and keyboard input while skipping disabled items',
    (tester) async {
      var selected = 0;
      final changes = <int>[];
      const main = ValueKey('navigation-main');
      const disabled = ValueKey('navigation-disabled');
      const user = ValueKey('navigation-user');
      await tester.pumpWidget(
        MaterialApp(
          theme: ui.buildAppTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 240,
                child: StatefulBuilder(
                  builder: (context, setState) => ui.SidebarNavigationList<int>(
                    items: const [
                      ui.SidebarNavigationItem(
                        key: main,
                        value: 0,
                        label: 'Main',
                        glyph: ui.AppGlyphs.sliders,
                      ),
                      ui.SidebarNavigationItem(
                        key: disabled,
                        value: 2,
                        label: 'Unavailable',
                        glyph: ui.AppGlyphs.layers,
                        enabled: false,
                        disabledTooltip: 'Unavailable in single-player mode',
                      ),
                      ui.SidebarNavigationItem(
                        key: user,
                        value: 1,
                        label: 'User',
                        glyph: ui.AppGlyphs.account,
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
      );
      await tester.pumpAndSettle();

      RenderBox inkSurface(Key key) =>
          Material.of(
                tester.element(
                  find.descendant(
                    of: find.byKey(key),
                    matching: find.byType(InkWell),
                  ),
                ),
              )
              as RenderBox;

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
      final hoverFill = scheme.onSurface.withValues(alpha: .04);
      final ink = inkSurface(user);
      expect(ink, isNot(paints..rect(color: hoverFill)));
      expect(focusSide(main), BorderSide.none);
      expect(focusSide(disabled), BorderSide.none);
      expect(focusSide(user), BorderSide.none);

      final disabledInk = tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(disabled),
          matching: find.byType(InkWell),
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
      Tooltip.dismissAllToolTips();
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(300, 200));
      await mouse.moveTo(tester.getCenter(find.byKey(user)));
      await tester.pumpAndSettle();
      expect(ink, paints..rect(color: hoverFill));
      expect(changes, isEmpty);
      expect(focusSide(user), BorderSide.none);

      await mouse.moveTo(const Offset(300, 200));
      await tester.pumpAndSettle();
      expect(ink, isNot(paints..rect(color: hoverFill)));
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
      final selectedSurface = tester.widget<Material>(
        find.descendant(of: find.byKey(user), matching: find.byType(Material)),
      );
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
