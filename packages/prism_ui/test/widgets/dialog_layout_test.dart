import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/prism_ui.dart' as ui;

import '../helpers/host_scaffold.dart';
import '../helpers/test_app.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester, Widget child) =>
      tester.pumpWidget(HostApp(home: child));

  testWidgets('dialog actions keep long labels responsive and legible', (
    tester,
  ) async {
    await pumpApp(
      tester,
      HostScaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ui.showFloatingDialog<void>(
              context: context,
              child: Builder(
                builder: (context) => ui.AlertDialog(
                  title: '确认',
                  destructive: true,
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel the entire operation'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text(
                        'Apply this change to every selected item',
                      ),
                    ),
                  ],
                  child: const Text('继续操作？'),
                ),
              ),
            ),
            child: const Text('open-long-actions'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-long-actions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final plain = tester.getRect(find.byType(TextButton).last);
    final filled = tester.getRect(find.byType(FilledButton));
    expect(plain.width, closeTo(filled.width, 0.1));
    expect(plain.height, closeTo(filled.height, 0.1));
    expect(plain.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Cancel the entire operation'));
    await tester.pump(const Duration(milliseconds: 450));
  });
}
