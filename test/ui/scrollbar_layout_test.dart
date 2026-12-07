import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final hidden in [false, true]) {
    testWidgets(
      'no reserved lane for hidden or touch scrollbar hidden=$hidden',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ui.buildAppTheme().copyWith(
              platform: hidden
                  ? TargetPlatform.windows
                  : TargetPlatform.android,
            ),
            scrollBehavior: hidden
                ? const ui.HiddenBarScrollBehavior()
                : const ui.BaseScrollBehavior(),
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                height: 220,
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: const [SizedBox(key: ValueKey('row'), height: 800)],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate((widget) => widget is RawScrollbar),
          findsNothing,
        );
        expect(tester.getSize(find.byKey(const ValueKey('row'))).width, 300);
      },
    );
  }

  testWidgets('implicit explicit-wrapper controller owns only one scrollbar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
        scrollBehavior: const ui.BaseScrollBehavior(),
        home: Scaffold(
          body: ui.CommonScrollBar(
            controller: null,
            child: ListView(
              children: const [
                SizedBox(height: 2000, child: Text('Long content')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((widget) => widget is RawScrollbar),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final explicit in [false, true]) {
    for (final direction in TextDirection.values) {
      testWidgets(
        'scrollbar reserves content space explicit=$explicit $direction',
        (tester) async {
          final controller = ScrollController();
          try {
            Widget body = SingleChildScrollView(
              controller: controller,
              child: const SizedBox(
                key: ValueKey('scroll-content'),
                height: 800,
                width: double.infinity,
                child: ColoredBox(color: Colors.blue),
              ),
            );
            if (explicit) {
              body = ui.CommonScrollBar(controller: controller, child: body);
            }
            await tester.pumpWidget(
              MaterialApp(
                theme: ui.buildAppTheme().copyWith(
                  platform: TargetPlatform.windows,
                ),
                scrollBehavior: const ui.BaseScrollBehavior(),
                home: Directionality(
                  textDirection: direction,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(width: 300, height: 220, child: body),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final bar = find.byWidgetPredicate(
              (widget) => widget is RawScrollbar,
            );
            expect(
              bar,
              findsOneWidget,
              reason: 'Explicit wrappers suppress the ambient scrollbar.',
            );
            final barRect = tester.getRect(bar);
            final contentRect = tester.getRect(
              find.byKey(const ValueKey('scroll-content')),
            );
            final rtl = direction == TextDirection.rtl;
            expect(
              rtl
                  ? contentRect.left - barRect.left
                  : barRect.right - contentRect.right,
              24,
            );
            controller.jumpTo(20);
            await tester.pumpAndSettle();
            final thumbPoint = Offset(
              rtl ? barRect.left + 13 : barRect.right - 13,
              barRect.top + 24,
            );
            final hover = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await hover.addPointer(location: const Offset(450, 300));
            await hover.moveTo(thumbPoint);
            await tester.pumpAndSettle();
            final painter = tester
                .widgetList<CustomPaint>(
                  find.descendant(of: bar, matching: find.byType(CustomPaint)),
                )
                .map((paint) => paint.foregroundPainter)
                .whereType<ScrollbarPainter>()
                .single;
            expect(painter.thickness, 10);
            expect(contentRect.contains(thumbPoint), isFalse);
            await hover.down(thumbPoint);
            await hover.moveBy(const Offset(0, 60));
            await tester.pump();
            expect(controller.offset, greaterThan(20));
            await hover.up();
            await hover.removePointer();
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            controller.dispose();
          }
        },
      );
    }
  }

  for (final direction in TextDirection.values) {
    testWidgets(
      'page content padding balances scrollbar edge spacing $direction',
      (tester) async {
        final controller = ScrollController();
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: ui.buildAppTheme().copyWith(
                platform: TargetPlatform.windows,
              ),
              scrollBehavior: const ui.BaseScrollBehavior(),
              home: Directionality(
                textDirection: direction,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 300,
                    height: 220,
                    child: Builder(
                      builder: (context) => ui.CommonScrollBar(
                        controller: controller,
                        child: ListView(
                          controller: controller,
                          padding: ui.CommonScrollBar.pageContentPadding(
                            context,
                          ),
                          children: const [
                            SizedBox(
                              key: ValueKey('page-content'),
                              height: 800,
                              child: ColoredBox(color: Colors.blue),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final barRect = tester.getRect(
            find.byWidgetPredicate((widget) => widget is RawScrollbar),
          );
          final contentRect = tester.getRect(
            find.byKey(const ValueKey('page-content')),
          );
          expect(contentRect.left - barRect.left, 24);
          expect(barRect.right - contentRect.right, 24);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      },
    );
  }
}
