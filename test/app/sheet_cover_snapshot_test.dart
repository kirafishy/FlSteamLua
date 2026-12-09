import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/routes.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  for (final root in [false, true]) {
    for (final glass in [false, true]) {
      testWidgets(
        '${root ? 'root' : 'shared transition'} page '
        '${glass ? 'stays live under glass' : 'snapshots only while the sheet moves'}',
        (tester) async {
          late BuildContext page;
          late BuildContext host;
          Widget body(BuildContext context) {
            page = context;
            const child = Text('page');
            return child;
          }

          await tester.pumpWidget(
            TestApp(
              theme: appui.buildAppTheme(),
              builder: (context, child) {
                host = context;
                return ui.LiquidGlassScope(enabled: glass, child: child!);
              },
              onGenerateRoute: root
                  ? null
                  : (_) => appui.buildAppPageRoute<void>(
                      context: host,
                      builder: body,
                    ),
              home: root
                  ? Navigator(
                      pages: [ui.RootPage<void>(child: Builder(builder: body))],
                      onDidRemovePage: (_) {},
                    )
                  : null,
            ),
          );
          await tester.pumpAndSettle();
          bool snapshots() => tester
              .widget<SnapshotWidget>(
                find
                    .ancestor(
                      of: find.text('page', skipOffstage: false),
                      matching: find.byType(
                        SnapshotWidget,
                        skipOffstage: false,
                      ),
                    )
                    .first,
              )
              .controller
              .allowSnapshotting;
          unawaited(
            ui.showFormSheet<void>(
              context: page,
              builder: (_) => const SizedBox(height: 200, child: Text('sheet')),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(snapshots(), !glass);
          await tester.pumpAndSettle();
          expect(snapshots(), isFalse);
          Navigator.of(page).pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(snapshots(), !glass);
          await tester.pumpAndSettle();
          expect(find.text('sheet'), findsNothing);
          expect(snapshots(), isFalse);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
