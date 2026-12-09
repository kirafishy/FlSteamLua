import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;

void main() {
  for (final root in [false, true]) {
    for (final glass in [false, true]) {
      testWidgets(
        '${root ? 'root' : 'shared transition'} page '
        '${glass ? 'stays live under glass' : 'snapshots only while the sheet moves'}',
        (tester) async {
          late BuildContext page;
          Widget body(BuildContext context) {
            page = context;
            const child = Text('page');
            return root
                ? ui.SheetCoverSnapshot(
                    cover: ui.sheetCoverOf(context),
                    child: child,
                  )
                : child;
          }

          await tester.pumpWidget(
            MaterialApp(
              theme: ui.buildAppTheme(),
              builder: (_, child) =>
                  ui.LiquidGlassScope(enabled: glass, child: child!),
              onGenerateRoute: root
                  ? null
                  : (_) => ui.buildAppPageRoute<void>(builder: body),
              home: root ? Builder(builder: body) : null,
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
