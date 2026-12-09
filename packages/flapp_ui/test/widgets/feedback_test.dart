import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      TestApp(
        theme: ThemeData(),
        locale: const Locale('zh'),
        home: flapp.StatusManager(child: child),
      ),
    );
  }

  testWidgets('feedback stacks, acts and dismisses', (tester) async {
    var acted = 0;
    await pumpApp(
      tester,
      TestPage(
        child: Builder(
          builder: (context) => Column(
            children: [
              TextButton(
                onPressed: () => context.showFeedback(
                  '保存成功',
                  level: flapp.MessageLevel.success,
                ),
                child: const Text('success'),
              ),
              TextButton(
                onPressed: () => context.showFeedback(
                  '操作失败',
                  level: flapp.MessageLevel.error,
                  actionState: flapp.MessageActionState(
                    actionText: '重试',
                    action: () => acted++,
                  ),
                ),
                child: const Text('error'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('success'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('保存成功'), findsOneWidget);
    await tester.tap(find.text('error'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('操作失败'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(acted, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
