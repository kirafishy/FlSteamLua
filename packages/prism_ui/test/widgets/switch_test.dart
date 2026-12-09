import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('a switch toggles by tap and horizontal drag', (tester) async {
    final value = ValueNotifier(false);
    addTearDown(value.dispose);
    await tester.pumpWidget(
      TestApp(
        child: Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: value,
            builder: (_, selected, _) => Switch(
              value: selected,
              onChanged: (next) => value.value = next,
            ),
          ),
        ),
      ),
    );
    final control = find.byType(Switch);
    expect(
      find.descendant(of: control, matching: find.byType(PressSurface)),
      findsNothing,
    );
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(value.value, isTrue);
    final drag = await tester.startGesture(tester.getCenter(control));
    await drag.moveBy(const Offset(-20, 0));
    await drag.moveBy(const Offset(-20, 0));
    await drag.up();
    await tester.pumpAndSettle();
    expect(value.value, isFalse);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(value.value, isTrue);
    expect(tester.takeException(), isNull);
  });
}
