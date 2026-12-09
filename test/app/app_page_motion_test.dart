import 'package:fl_steam_lua/app/presentation/routes.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/prism_test_app.dart';

Future<void> _startPushTransition(WidgetTester tester) async {
  // CardPageRoute starts after its first painted frame.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  for (final motion in AppPageMotion.values) {
    for (final reduced in [false, true]) {
      testWidgets('$motion route push and pop with reduced motion $reduced', (
        tester,
      ) async {
        final navigator = GlobalKey<NavigatorState>();
        final page = UniqueKey();
        late PageRoute<void> route;
        await tester.pumpWidget(
          TestApp(
            navigatorKey: navigator,
            builder: (context, child) => AppPageMotionScope(
              motion: motion,
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduced),
                child: child!,
              ),
            ),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  route = buildAppPageRoute<void>(
                    context: context,
                    builder: (_) => SizedBox.expand(key: page),
                  ) as PageRoute<void>;
                  navigator.currentState!.push(route);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await _startPushTransition(tester);
        final slides = motion == AppPageMotion.slide && !reduced;
        expect(
          tester.getTopLeft(find.byKey(page)).dx,
          slides ? greaterThan(400) : 0,
        );
        if (reduced || motion == AppPageMotion.none) {
          expect(route.animation!.value, 1);
        } else {
          expect(route.animation!.value, greaterThan(0));
          expect(route.animation!.value, lessThan(1));
        }
        await tester.pump(const Duration(seconds: 1));
        expect(tester.getTopLeft(find.byKey(page)).dx, 0);
        navigator.currentState!.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        if (slides) {
          expect(tester.getTopLeft(find.byKey(page)).dx, greaterThan(0));
        }
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(page), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
