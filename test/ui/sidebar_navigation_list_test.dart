import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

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
        theme: appui.buildAppTheme(),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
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

    ui.PressRegion surface(String key) => tester.widget<ui.PressRegion>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(ui.PressRegion),
      ),
    );

    final scheme = Theme.of(
      tester.element(find.byKey(const ValueKey('navigation-main'))),
    ).colorScheme;
    final selectedFill = scheme.onSurface.withValues(alpha: .08);
    expect(surface('navigation-main').fill, selectedFill);
    expect(surface('navigation-files').fill, Colors.transparent);
    final initial = tester.getRect(find.byKey(indicator));

    await tester.tap(find.byKey(const ValueKey('navigation-files')));
    await tester.pump();
    expect(changes, [2]);
    expect(surface('navigation-main').fill, Colors.transparent);
    expect(surface('navigation-files').fill, selectedFill);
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
    expect(surface('navigation-user').fill, selectedFill);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'sidebar handles hover and keyboard input while skipping disabled items',
    (tester) async {
      var selected = 0;
      final changes = <int>[];
      const main = ValueKey('navigation-main');
      const disabled = ValueKey('navigation-disabled');
      const user = ValueKey('navigation-user');
      await tester.pumpWidget(
        TestApp(
          theme: appui.buildAppTheme(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TestPage(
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
      );
      await tester.pumpAndSettle();

      RenderBox inkSurface(Key key) => tester.renderObject<RenderBox>(
        find
            .descendant(of: find.byKey(key), matching: find.byType(CustomPaint))
            .first,
      );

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
      expect(ink, isNot(paints..rsuperellipse(color: hoverFill)));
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
      expect(ink, paints..rsuperellipse(color: hoverFill));
      expect(changes, isEmpty);
      expect(focusSide(user), BorderSide.none);

      await mouse.moveTo(const Offset(300, 200));
      await tester.pumpAndSettle();
      expect(ink, isNot(paints..rsuperellipse(color: hoverFill)));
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
      final selectedSurface = tester.widget<ui.PressRegion>(
        find.descendant(
          of: find.byKey(user),
          matching: find.byType(ui.PressRegion),
        ),
      );
      expect(selectedSurface.fill, scheme.onSurface.withValues(alpha: .08));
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
