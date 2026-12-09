import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

Future<void> _open(
  WidgetTester tester,
  void Function(BuildContext) open,
) async {
  await tester.pumpWidget(
    TestApp(
      theme: ThemeData(platform: TargetPlatform.windows),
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
  testWidgets('centered form keeps shared content and footer spacing', (
    tester,
  ) async {
    await _open(
      tester,
      (context) => showFormSheet<void>(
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
    final action = tester.getRect(find.byType(IconButton));
    final footer = tester.getRect(find.byType(AlertActions));
    final rowFinder = find.byType(flapp.FormRow);
    final row = tester.getRect(rowFinder);
    final rowMargin = ListInsets.of(tester.element(rowFinder)).margin;
    expect(tester.getCenter(find.text('Form')).dx, panel.center.dx);
    expect(action.right, closeTo(panel.right, 0.01));
    _expectInsets(panel, footer, 16);
    _expectInsets(panel, row, rowMargin);
    expect(row.center.dx, closeTo(footer.center.dx, 0.01));
    expect(tester.takeException(), isNull);
  });
}
