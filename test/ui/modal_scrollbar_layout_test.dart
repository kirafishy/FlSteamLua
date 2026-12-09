import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/app/task_panel.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/game_picker_sheet.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

Future<void> _open(
  WidgetTester tester,
  void Function(BuildContext) open,
) async {
  await tester.pumpWidget(
    TestApp(
      theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
      scrollBehavior: const ui.BaseScrollBehavior(),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TestPage(
          child: TextButton(
            onPressed: () => open(context),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void _expectInsets(Rect panel, Rect content, double inset) {
  expect(content.left - panel.left, closeTo(inset, 0.01));
  expect(panel.right - content.right, closeTo(inset, 0.01));
}

void main() {
  testWidgets('centered form rows align with the footer actions', (
    tester,
  ) async {
    await _open(
      tester,
      (context) => ui.showFormSheet<void>(
        context: context,
        builder: (_) => flapp.FormPage(
          title: 'Form',
          actions: [
            flapp.FormPageAction(
              glyph: flapp.AppGlyphs.refresh,
              tooltip: 'Refresh',
              onPressed: () {},
            ),
          ],
          onSave: () {},
          children: const [flapp.FormRow(title: 'Account')],
        ),
      ),
    );
    final panel = tester.getRect(find.byType(flapp.FormPage));
    expect(tester.getCenter(find.text('Form')).dx, panel.center.dx);
    expect(panel.right - tester.getRect(find.byType(IconButton)).right, 16);
    _expectInsets(panel, tester.getRect(find.byType(ui.AlertActions)), 16);
    _expectInsets(panel, tester.getRect(find.byType(flapp.FormRow)), 16);
  });

  testWidgets('alert fields align with their actions', (tester) async {
    const field = ValueKey('field');
    await _open(
      tester,
      (context) => appui.AppDialogs.show<void>(
        context,
        ui.AlertDialog(
          title: 'Edit',
          hasFields: true,
          actions: [TextButton(onPressed: () {}, child: const Text('Save'))],
          child: const SizedBox(key: field, width: double.infinity, height: 48),
        ),
      ),
    );
    final surface = find.byWidgetPredicate(
      (widget) =>
          widget is ui.Surface &&
          widget.shape == ui.AppShape.all(ui.AppCorner.alert),
    );
    final panel = tester.getRect(surface);
    _expectInsets(panel, tester.getRect(find.byType(ui.AlertActions)), 16);
    _expectInsets(panel, tester.getRect(find.byKey(field)), 16);
  });

  testWidgets('short task list aligns with the side sheet actions', (
    tester,
  ) async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    tasks.complete(tasks.begin('Refresh'));
    await _open(
      tester,
      (context) => ui.showModalSideSheet<void>(
        context: context,
        builder: (_) => TaskPanel(tasks: tasks),
      ),
    );
    _expectInsets(
      tester.getRect(find.byType(flapp.SideSheetScaffold)),
      tester.getRect(find.byType(ui.Card)),
      16,
    );
  });

  testWidgets('long game picker leaves room to drag beside its rows', (
    tester,
  ) async {
    final games = List.generate(
      80,
      (i) => GameEntry(appId: i, name: 'Game $i'),
    );
    await _open(tester, (context) => showGamePickerSheet(context, games));
    final panel = tester.getRect(find.byType(flapp.SideSheetScaffold));
    final row = tester.getRect(find.byKey(const ValueKey('game-picker-0')));
    _expectInsets(panel, row, 16);

    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    scroll.position.jumpTo(30);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final bar = find.byWidgetPredicate((widget) => widget is RawScrollbar);
    final barRect = tester.getRect(bar);
    final painter = tester
        .widgetList<CustomPaint>(
          find.descendant(of: bar, matching: find.byType(CustomPaint)),
        )
        .map((paint) => paint.foregroundPainter)
        .whereType<ScrollbarPainter>()
        .single;
    final point = Offset(
      barRect.right - painter.crossAxisMargin - painter.thickness / 2,
      barRect.top + painter.padding.resolve(TextDirection.ltr).top + 24,
    );
    expect(point.dx - painter.thickness / 2, greaterThanOrEqualTo(row.right));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: point);
    await mouse.moveTo(point);
    await tester.pump(const Duration(milliseconds: 150));
    await mouse.down(point);
    await mouse.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(scroll.position.pixels, greaterThan(30));
    await mouse.up();
    await mouse.removePointer();
  });
}
