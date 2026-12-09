import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  for (final enabled in [true, false]) {
    testWidgets('toolbar icon inherits its surface when enabled=$enabled', (
      tester,
    ) async {
      const fill = Color(0xffddeeff);
      await tester.pumpWidget(
        TestApp(
          theme: ui.ThemeData(),
          home: TestPage(
            child: Center(
              child: ButtonTheme(
                data: ButtonThemeData(
                  icon: ButtonStyle.from(
                    backgroundColor: fill,
                    disabledBackgroundColor: fill,
                  ),
                ),
                child: flapp.DashboardIconButton(
                  glyph: flapp.AppGlyphs.more,
                  tooltip: 'More',
                  onPressed: enabled ? () {} : null,
                ),
              ),
            ),
          ),
        ),
      );
      final surface = tester.widget<ui.PressSurface>(
        find.descendant(
          of: find.byType(IconButton),
          matching: find.byType(ui.PressSurface),
        ),
      );
      expect(surface.fill, fill);
    });
  }

  for (final enabled in [true, false]) {
    testWidgets('selected icon keeps its full fill when enabled=$enabled', (
      tester,
    ) async {
      final theme = ui.ThemeData();
      final colors = theme.colorScheme;
      await tester.pumpWidget(
        TestApp(
          theme: theme,
          home: TestPage(
            child: Center(
              child: ButtonTheme(
                data: ButtonThemeData(
                  icon: ButtonStyle.from(
                    backgroundColor: colors.surface,
                    disabledBackgroundColor: colors.surface,
                  ),
                ),
                child: SizedBox(
                  height: flapp.DashboardCardHeader.height,
                  child: flapp.DashboardIconButton(
                    glyph: flapp.AppGlyphs.check,
                    tooltip: 'Confirm',
                    selected: true,
                    onPressed: enabled ? () {} : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final surface = tester
          .widgetList<ui.PressSurface>(
            find.descendant(
              of: find.byType(IconButton),
              matching: find.byType(ui.PressSurface),
            ),
          )
          .first;
      expect(surface.fill, colors.primary);
      expect(
        tester.getSize(find.byType(IconButton)),
        const Size(40, flapp.DashboardCardHeader.height),
      );
      expect(tester.getSize(find.byType(ui.GlyphIcon)), const Size.square(18));
      expect(
        tester.getCenter(find.byType(IconButton)).dy,
        tester.getCenter(find.byType(flapp.DashboardIconButton)).dy,
      );
    });
  }
}
