import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

void main() {
  Future<void> pumpRegion(
    WidgetTester tester,
    List<PopupMenuItem> Function(BuildContext context) menuBuilder,
  ) async {
    await tester.pumpWidget(
      TestApp(
        child: Center(
          child: ContextMenuRegion(
            menuBuilder: menuBuilder,
            child: const SizedBox(width: 200, height: 40, child: Text('row')),
          ),
        ),
      ),
    );
  }

  Future<void> rightClick(WidgetTester tester) async {
    await tester.tap(
      find.text('row'),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a menu builder runs only on opening and sees current data', (
    tester,
  ) async {
    var built = 0;
    var current = 'First';
    late StateSetter refresh;
    await tester.pumpWidget(
      TestApp(
        child: Center(
          child: StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return ContextMenuRegion(
                menuBuilder: (_) {
                  built++;
                  return [PopupMenuItem(label: current, onPressed: () {})];
                },
                child: const SizedBox(
                  width: 200,
                  height: 40,
                  child: Text('row'),
                ),
              );
            },
          ),
        ),
      ),
    );
    refresh(() => current = 'Second');
    await tester.pump();
    expect(built, 0);

    await rightClick(tester);
    expect(built, 1);
    expect(find.byType(PopupMenu), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('First'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a menu builder with nothing to offer opens no menu', (
    tester,
  ) async {
    await pumpRegion(tester, (_) => const []);

    await rightClick(tester);
    expect(find.byType(PopupMenu), findsNothing);
  });
}
