import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final enabled in [true, false]) {
    testWidgets('selected icon keeps its full fill when enabled=$enabled', (
      tester,
    ) async {
      final theme = ui.buildAppTheme();
      final colors = theme.colorScheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    backgroundColor: colors.surface,
                    disabledBackgroundColor: colors.surface,
                  ),
                ),
                child: ui.DashboardIconButton(
                  glyph: ui.AppGlyphs.check,
                  tooltip: 'Confirm',
                  selected: true,
                  onPressed: enabled ? () {} : null,
                ),
              ),
            ),
          ),
        ),
      );
      final material = tester
          .widgetList<Material>(
            find.descendant(
              of: find.byType(IconButton),
              matching: find.byType(Material),
            ),
          )
          .first;
      expect(material.color, colors.primary);
    });
  }
}
