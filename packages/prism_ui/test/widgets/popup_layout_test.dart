import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flutter/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/host_scaffold.dart';
import '../helpers/test_app.dart';

void main() {
  for (final lazy in [false, true]) {
    testWidgets(
      'scrolling menu keeps checks and arrows outside thumb lane lazy=$lazy',
      (tester) async {
        await tester.pumpWidget(
          HostApp(
            theme: ui.ThemeData(platform: TargetPlatform.windows),
            home: HostScaffold(
              body: Center(
                child: ui.PopupMenu(
                  maxVisibleItems: lazy ? 5 : null,
                  items: [
                    ui.PopupMenuItem(
                      label: 'Selected region',
                      checked: true,
                      onPressed: () {},
                    ),
                    if (!lazy)
                      const ui.PopupMenuItem(
                        label: 'Submenu',
                        subItems: [ui.PopupMenuItem(label: 'Child')],
                      ),
                    for (var index = 0; index < 18; index++)
                      ui.PopupMenuItem(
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
        expect(barRect.left, greaterThanOrEqualTo(cardRect.left));
        expect(barRect.right, lessThanOrEqualTo(cardRect.right));
        final painter = tester
            .widgetList<CustomPaint>(
              find.descendant(of: bar, matching: find.byType(CustomPaint)),
            )
            .map((paint) => paint.foregroundPainter)
            .whereType<ScrollbarPainter>()
            .single;
        final trailingGlyphs = find.byWidgetPredicate(
          (widget) =>
              widget is ui.GlyphIcon &&
              (widget.glyph == ui.Glyphs.check ||
                  widget.glyph == ui.Glyphs.chevronForward),
        );
        expect(trailingGlyphs, findsNWidgets(lazy ? 1 : 2));
        void expectClearThumbLane() {
          final thumbRight = barRect.right - painter.crossAxisMargin;
          final thumbLeft = thumbRight - painter.thickness;
          expect(thumbRight, lessThanOrEqualTo(cardRect.right));
          for (final glyph in trailingGlyphs.evaluate()) {
            final rect = tester.getRect(
              find.byElementPredicate((element) => element == glyph),
            );
            expect(rect.right, lessThanOrEqualTo(thumbLeft + .01));
          }
        }

        expectClearThumbLane();
        final restThickness = painter.thickness;
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: const Offset(-1, -1));
        addTearDown(pointer.removePointer);
        await pointer.moveTo(
          Offset(
            barRect.right - painter.crossAxisMargin - restThickness / 2,
            barRect.top + 20,
          ),
        );
        await tester.pumpAndSettle();
        expect(painter.thickness, greaterThan(restThickness));
        expectClearThumbLane();
        await pointer.moveTo(const Offset(-1, -1));
        await tester.pumpAndSettle();
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
        expect(scroll.position.maxScrollExtent, greaterThan(0));
        await tester.drag(find.byType(ui.PopupMenu), const Offset(0, -100));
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
      HostApp(
        theme: ui.ThemeData(platform: TargetPlatform.windows),
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const HostScaffold(body: SizedBox.expand());
          },
        ),
      ),
    );
    Navigator.of(pageContext).push(
      ui.AnchoredPopupRoute<void>(
        anchorOf: () => anchor & const Size(32, 32),
        barrierLabel: 'Dismiss',
        builder: (_) => ui.PopupMenu(
          items: [
            const ui.PopupMenuItem(label: 'Details'),
            const ui.PopupMenuItem(label: 'Favorite'),
            const ui.PopupMenuItem(label: 'Lua'),
            ui.PopupMenuItem(
              label: 'Tools',
              subItems: [
                for (var index = 0; index < 9; index++)
                  ui.PopupMenuItem(label: 'Tool $index', onPressed: () {}),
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
      final menu = find.byType(ui.PopupMenu);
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
    final menu = find.byType(ui.PopupMenu);
    final originalCorner = tester.getTopRight(menu);
    await tester.tap(find.text('Tools'));
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopRight(menu), offsetMoreOrLessEquals(originalCorner));
    }
    expect(tester.takeException(), isNull);
  });
}
