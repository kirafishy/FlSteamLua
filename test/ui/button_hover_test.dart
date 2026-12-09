import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('hovering a tonal action adds a tint without moving it', (
    tester,
  ) async {
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        home: TestPage(
          child: Center(
            child: ui.TonalButton(
              key: const ValueKey('hover-action'),
              label: 'Import ticket',
              onPressed: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('hover-action'));
    var moves = 0;
    final stopListening = ElasticPress.followPresses(
      tester.renderObject(find.text('Import ticket')),
      () => moves++,
    );

    try {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(button));
      await tester.pumpAndSettle();

      expect(moves, 0);
      final buttonStyle = ButtonTheme.of(
        tester.element(find.byType(FilledButton)),
      ).filled!;
      expect(
        buttonStyle.overlayColor!.resolve({WidgetState.hovered}),
        Colors.transparent,
      );
      final hoverLayer = buttonStyle.backgroundBuilder!(
        tester.element(button),
        {WidgetState.hovered},
        const SizedBox.shrink(),
      );
      expect(hoverLayer, isA<DecoratedBox>());
      final decoration = (hoverLayer as DecoratedBox).decoration;
      expect(decoration, isA<ShapeDecoration>());
      expect(
        (decoration as ShapeDecoration).color,
        Theme.of(tester.element(button)).colorScheme.onSurface
            .withValues(alpha: .04),
      );
    } finally {
      stopListening();
    }
  });

  testWidgets('leaving a tonal action does not restart its geometry', (
    tester,
  ) async {
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        home: TestPage(
          child: Center(
            child: ui.TonalButton(
              key: const ValueKey('exit-action'),
              label: 'Import ticket',
              onPressed: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var moves = 0;
    final stopListening = ElasticPress.followPresses(
      tester.renderObject(find.text('Import ticket')),
      () => moves++,
    );
    try {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('exit-action'))),
      );
      await tester.pumpAndSettle();
      moves = 0;
      await mouse.moveTo(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(moves, 0);
    } finally {
      stopListening();
    }
  });

  testWidgets(
    'hovering a grouped action keeps the group mark without swelling',
    (tester) async {
      await tester.pumpWidget(
        TestApp(
          theme: appui.buildAppTheme(),
          home: TestPage(
            child: Center(
              child: ui.TonalButtonGroup(
                children: [
                  ui.TonalButton(label: 'First', onPressed: _noop),
                  ui.TonalButton(label: 'Second', onPressed: _noop),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var moves = 0;
      final stopListening = ElasticPress.followPresses(
        tester.renderObject(find.text('First')),
        () => moves++,
      );

      try {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.text('First')));
        await tester.pumpAndSettle();

        expect(moves, 0);
        final buttonStyle = ButtonTheme.of(tester.element(find.text('First')))
            .filled!;
        expect(
          buttonStyle.overlayColor!.resolve({WidgetState.hovered}),
          Colors.transparent,
        );
      } finally {
        stopListening();
      }
    },
  );

  testWidgets('leaving a grouped action settles its mark without an error', (
    tester,
  ) async {
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        home: TestPage(
          child: Center(
            child: ui.TonalButtonGroup(
              children: [
                ui.TonalButton(label: 'First', onPressed: _noop),
                ui.TonalButton(label: 'Second', onPressed: _noop),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('First')));
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

void _noop() {}
