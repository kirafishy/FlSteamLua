import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/host_scaffold.dart';
import '../helpers/test_app.dart';

void main() {
  for (final hidden in [false, true]) {
    testWidgets(
      'no reserved lane for hidden or touch scrollbar hidden=$hidden',
      (tester) async {
        await tester.pumpWidget(
          HostApp(
            theme: ui.ThemeData(
              platform: hidden
                  ? TargetPlatform.windows
                  : TargetPlatform.android,
            ),
            builder: (_, child) => ScrollConfiguration(
              behavior: hidden
                  ? const ui.HiddenBarScrollBehavior()
                  : const ui.BaseScrollBehavior(),
              child: child!,
            ),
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

  testWidgets('an explicit wrapper suppresses the ambient scrollbar', (
    tester,
  ) async {
    final controller = ScrollController();
    try {
      await tester.pumpWidget(
        HostApp(
          theme: ui.ThemeData(platform: TargetPlatform.windows),
          builder: (_, child) => ScrollConfiguration(
            behavior: const ui.BaseScrollBehavior(),
            child: child!,
          ),
          home: HostScaffold(
            body: ui.Scrollbar(
              controller: controller,
              child: ListView(
                controller: controller,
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
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
  });

  for (final explicit in [false, true]) {
    for (final direction in TextDirection.values) {
      testWidgets('scrollbar overlays content without reserving space '
          'explicit=$explicit $direction', (tester) async {
        final controller = ScrollController();
        try {
          Widget body = SingleChildScrollView(
            controller: controller,
            child: const SizedBox(
              key: ValueKey('scroll-content'),
              height: 800,
              width: double.infinity,
              child: ColoredBox(color: Color(0xff0000ff)),
            ),
          );
          if (explicit) {
            body = ui.Scrollbar(controller: controller, child: body);
          }
          await tester.pumpWidget(
            HostApp(
              theme: ui.ThemeData(platform: TargetPlatform.windows),
              builder: (_, child) => ScrollConfiguration(
                behavior: const ui.BaseScrollBehavior(),
                child: child!,
              ),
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
          expect(contentRect.left, 0);
          expect(contentRect.right, 300);
          controller.jumpTo(20);
          await tester.pumpAndSettle();
          final paintFinder = find.descendant(
            of: bar,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.foregroundPainter is ScrollbarPainter,
            ),
          );
          final paintBox = tester.renderObject<RenderBox>(paintFinder);
          final painter =
              tester.widget<CustomPaint>(paintFinder).foregroundPainter!
                  as ScrollbarPainter;
          final restX = rtl
              ? painter.crossAxisMargin + painter.thickness / 2
              : paintBox.size.width -
                    painter.crossAxisMargin -
                    painter.thickness / 2;
          double? thumbTop;
          double? thumbBottom;
          for (var y = 0.0; y <= paintBox.size.height; y += 1) {
            if (painter.hitTestOnlyThumbInteractive(
              Offset(restX, y),
              PointerDeviceKind.mouse,
            )) {
              thumbTop ??= y;
              thumbBottom = y;
            }
          }
          expect(thumbTop, isNotNull);
          final thumbPoint = paintBox.localToGlobal(
            Offset(restX, (thumbTop! + thumbBottom!) / 2),
          );
          final hover = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await hover.addPointer(location: const Offset(450, 300));
          await hover.moveTo(thumbPoint);
          await tester.pumpAndSettle();
          expect(painter.thickness, closeTo(10, .01));
          expect(barRect.contains(thumbPoint), isTrue);
          expect(contentRect.contains(thumbPoint), isTrue);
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
      });
    }
  }

  for (final direction in TextDirection.values) {
    testWidgets(
      'page content padding balances scrollbar edge spacing $direction',
      (tester) async {
        final controller = ScrollController();
        try {
          await tester.pumpWidget(
            HostApp(
              theme: ui.ThemeData(platform: TargetPlatform.windows),
              builder: (_, child) => ScrollConfiguration(
                behavior: const ui.BaseScrollBehavior(),
                child: child!,
              ),
              home: Directionality(
                textDirection: direction,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 300,
                    height: 220,
                    child: Builder(
                      builder: (context) => ui.Scrollbar(
                        controller: controller,
                        child: ListView(
                          controller: controller,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                          children: const [
                            SizedBox(
                              key: ValueKey('page-content'),
                              height: 800,
                              child: ColoredBox(color: Color(0xff0000ff)),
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
          expect(contentRect.left - barRect.left, 16);
          expect(barRect.right - contentRect.right, 16);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      },
    );
  }
}
