import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('search limits external input and reports a cleared value', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changes = <String>[];
    await tester.pumpWidget(
      TestApp(
        child: Center(
          child: SizedBox(
            width: 400,
            child: SearchField(controller: controller, onChanged: changes.add),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'a' * 300);
    expect(controller.text.length, 256);
    expect(changes.last.length, 256);
    await tester.pump();
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(controller.text, isEmpty);
    expect(changes.last, isEmpty);
  });
}
