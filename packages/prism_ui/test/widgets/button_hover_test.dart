import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/host_scaffold.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets('hovering a tonal action tracks hover without moving it', (
    tester,
  ) async {
    await tester.pumpWidget(
      const HostApp(
        home: HostScaffold(
          body: Center(
            child: ui.TonalButton(
              key: ValueKey('hover-action'),
              label: 'Import ticket',
              onPressed: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('hover-action'));
    final resting = tester.getRect(button);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(button));
    await tester.pumpAndSettle();

    expect(tester.getRect(button), resting);
    Set<WidgetState> states() => tester
        .widget<PressSurface>(
          find.descendant(of: button, matching: find.byType(PressSurface)),
        )
        .statesController!
        .value;
    expect(states(), contains(WidgetState.hovered));
    await mouse.moveTo(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(states(), isNot(contains(WidgetState.hovered)));
    expect(tester.getRect(button), resting);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving a tonal action does not restart its geometry', (
    tester,
  ) async {
    await tester.pumpWidget(
      const HostApp(
        home: HostScaffold(
          body: Center(
            child: ui.TonalButton(
              key: ValueKey('exit-action'),
              label: 'Import ticket',
              onPressed: _noop,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final resting = tester.getRect(find.byKey(const ValueKey('exit-action')));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('exit-action'))),
    );
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('exit-action'))), resting);
  });

  testWidgets(
    'hovering a grouped action keeps the group mark without swelling',
    (tester) async {
      await tester.pumpWidget(
        const HostApp(
          home: HostScaffold(
            body: Center(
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

      final resting = tester.getRect(find.byType(FilledButton).first);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('First')));
      await tester.pumpAndSettle();

      expect(tester.getRect(find.byType(FilledButton).first), resting);
      final buttonStyle = ButtonTheme.of(
        tester.element(find.byType(FilledButton).first),
      ).filled!;
      expect(buttonStyle.backgroundBuilder, isNotNull);
    },
  );

  testWidgets('leaving a grouped action settles its mark without an error', (
    tester,
  ) async {
    await tester.pumpWidget(
      const HostApp(
        home: HostScaffold(
          body: Center(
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
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('First')));
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

void _noop() {}
