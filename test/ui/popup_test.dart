import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:fl_steam_lua/ui/localization.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final lazy in [false, true]) {
    testWidgets(
      'scrolling menu keeps checks and arrows outside thumb lane lazy=$lazy',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ui.buildAppTheme().copyWith(
              platform: TargetPlatform.windows,
            ),
            scrollBehavior: const ui.BaseScrollBehavior(),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: Center(
                child: ui.CommonPopupMenu(
                  maxVisibleItems: lazy ? 5 : null,
                  items: [
                    ui.CommonPopupMenuItem(
                      label: 'Selected region',
                      checked: true,
                      onPressed: () {},
                    ),
                    if (!lazy)
                      const ui.CommonPopupMenuItem(
                        label: 'Submenu',
                        subItems: [ui.CommonPopupMenuItem(label: 'Child')],
                      ),
                    for (var index = 0; index < 18; index++)
                      ui.CommonPopupMenuItem(
                        label: 'Region $index',
                        onPressed: () {},
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = find.byWidgetPredicate((widget) => widget is RawScrollbar);
        expect(bar, findsOneWidget);
        final barRect = tester.getRect(bar);
        final cardRect = tester.getRect(find.byType(ui.PopupMenuCard));
        expect(cardRect.right - barRect.right, closeTo(0, .01));
        final painter = tester
            .widgetList<CustomPaint>(
              find.descendant(of: bar, matching: find.byType(CustomPaint)),
            )
            .map((paint) => paint.foregroundPainter)
            .whereType<ScrollbarPainter>()
            .single;
        expect(painter.crossAxisMargin, 0);
        final trailingGlyphs = find.byWidgetPredicate(
          (widget) =>
              widget is ui.GlyphIcon &&
              (widget.glyph == ui.AppGlyphs.check ||
                  widget.glyph == ui.AppGlyphs.chevronForward),
        );
        expect(trailingGlyphs, findsNWidgets(lazy ? 1 : 2));
        for (final glyph in trailingGlyphs.evaluate()) {
          final rect = tester.getRect(
            find.byElementPredicate((element) => element == glyph),
          );
          expect(barRect.right - rect.right, greaterThanOrEqualTo(18));
        }
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
        expect(scroll.position.maxScrollExtent, greaterThan(0));
        await tester.drag(
          find.byType(ui.CommonPopupMenu),
          const Offset(0, -100),
        );
        await tester.pumpAndSettle();
        expect(scroll.position.pixels, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );
  }

  Future<void> openMenu(WidgetTester tester, Offset anchor) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
        scrollBehavior: const ui.BaseScrollBehavior(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const Scaffold();
          },
        ),
      ),
    );
    Navigator.of(pageContext).push(
      ui.CommonPopupRoute<void>(
        anchorOf: () => anchor & const Size(32, 32),
        barrierLabel: 'Dismiss',
        builder: (_) => ui.CommonPopupMenu(
          items: [
            const ui.CommonPopupMenuItem(label: 'Details'),
            const ui.CommonPopupMenuItem(label: 'Favorite'),
            const ui.CommonPopupMenuItem(label: 'Lua'),
            ui.CommonPopupMenuItem(
              label: 'Tools',
              subItems: [
                for (var index = 0; index < 9; index++)
                  ui.CommonPopupMenuItem(
                    label: 'Tool $index',
                    onPressed: () {},
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'submenu at bottom moves its parent smoothly in both directions',
    (tester) async {
      await openMenu(tester, const Offset(820, 500));
      final menu = find.byType(ui.CommonPopupMenu);
      final cards = find.byType(ui.PopupMenuCard);
      final originalCorner = tester.getTopRight(menu);
      await tester.tap(find.text('Tools'));
      await tester.pump();
      expect(
        tester.getTopRight(menu),
        offsetMoreOrLessEquals(originalCorner),
        reason: 'Adding the folded child must not reserve its full height.',
      );
      final opening = <double>[originalCorner.dy];
      for (var frame = 0; frame < 60; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        opening.add(tester.getTopRight(menu).dy);
      }
      final expandedCorner = tester.getTopRight(menu);
      expect(expandedCorner.dy, lessThan(originalCorner.dy - 30));
      expect(tester.getBottomRight(menu).dy, lessThanOrEqualTo(684.01));
      expect(
        opening
            .where(
              (y) => y < originalCorner.dy - 1 && y > expandedCorner.dy + 1,
            )
            .length,
        greaterThan(3),
      );
      for (var index = 1; index < opening.length; index++) {
        expect((opening[index] - opening[index - 1]).abs(), lessThan(60));
      }

      await tester.tap(find.text('Tools').last);
      await tester.pump();
      expect(tester.getTopRight(menu), offsetMoreOrLessEquals(expandedCorner));
      final closing = <double>[expandedCorner.dy];
      var removedChild = false;
      for (var frame = 0; frame < 60; frame++) {
        final hadChild = cards.evaluate().length == 2;
        final before = tester.getTopRight(menu);
        await tester.pump(const Duration(milliseconds: 16));
        final after = tester.getTopRight(menu);
        closing.add(after.dy);
        if (hadChild && cards.evaluate().length == 1) {
          removedChild = true;
          expect((after - before).distance, lessThan(1));
        }
      }
      expect(removedChild, isTrue);
      expect(tester.getTopRight(menu), offsetMoreOrLessEquals(originalCorner));
      expect(
        closing
            .where(
              (y) => y > expandedCorner.dy + 1 && y < originalCorner.dy - 1,
            )
            .length,
        greaterThan(3),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('submenu with room keeps its parent corner pinned', (
    tester,
  ) async {
    await openMenu(tester, const Offset(820, 32));
    final menu = find.byType(ui.CommonPopupMenu);
    final originalCorner = tester.getTopRight(menu);
    await tester.tap(find.text('Tools'));
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopRight(menu), offsetMoreOrLessEquals(originalCorner));
    }
    expect(tester.takeException(), isNull);
  });
}
