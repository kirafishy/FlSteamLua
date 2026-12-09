import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as ui;

import '../helpers/test_app.dart';

Widget _host(Widget child, {GlobalKey<NavigatorState>? navigatorKey}) =>
    HostApp(
      navigatorKey: navigatorKey,
      locale: const Locale('en'),
      home: child,
    );

class _SearchIllustration implements ui.Illustration {
  const _SearchIllustration();

  @override
  Glyph get glyph => Glyphs.check;

  @override
  bool get isError => false;
}

Widget _pending(ValueNotifier<bool> loading) => ValueListenableBuilder<bool>(
  valueListenable: loading,
  builder: (_, value, _) => ui.NullStatusSwitcher(
    isLoading: value,
    loadingStatus: value ? const Text('loading') : null,
    child: const Text('content'),
  ),
);

void main() {
  testWidgets('a pushed first load stays visible for its minimum duration', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    await tester.pumpWidget(_host(const SizedBox(), navigatorKey: navigator));
    await tester.pumpAndSettle();
    unawaited(
      navigator.currentState!.push(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 200),
          pageBuilder: (_, _, _) => _pending(loading),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    loading.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 349));
    expect(find.text('loading'), findsOneWidget);
    expect(find.text('content'), findsNothing);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(find.text('content'), findsOneWidget);
    expect(find.byType(ui.ActivityIndicator), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('loading'), findsNothing);
  });

  testWidgets('loaded content waits for a longer route transition to settle', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    await tester.pumpWidget(_host(const SizedBox(), navigatorKey: navigator));
    await tester.pumpAndSettle();
    final route = PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 800),
      pageBuilder: (_, _, _) => _pending(loading),
    );
    unawaited(navigator.currentState!.push(route));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    loading.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(route.animation!.isAnimating, isTrue);
    expect(find.text('content'), findsNothing);

    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.pump();
    expect(route.animation!.isCompleted, isTrue);
    expect(find.text('content'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'popping during a pending reveal leaves no old content or timer',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final loading = ValueNotifier(true);
      addTearDown(loading.dispose);
      await tester.pumpWidget(_host(const SizedBox(), navigatorKey: navigator));
      await tester.pumpAndSettle();
      unawaited(
        navigator.currentState!.push(
          PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 200),
            reverseTransitionDuration: const Duration(milliseconds: 200),
            pageBuilder: (_, _, _) => _pending(loading),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      loading.value = false;
      navigator.currentState!.pop();
      await tester.pump();
      expect(find.text('content'), findsNothing);
      await tester.pumpAndSettle();
      await tester.pump(ui.minimumLoadingDuration);
      expect(find.text('content'), findsNothing);
      expect(find.text('loading'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposing while loading cancels the pending first-load timer', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    await tester.pumpWidget(_host(const SizedBox(), navigatorKey: navigator));
    await tester.pumpAndSettle();
    unawaited(
      navigator.currentState!.push(
        PageRouteBuilder<void>(pageBuilder: (_, _, _) => _pending(loading)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('loading'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('root content and later refreshes keep their existing behavior', (
    tester,
  ) async {
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    await tester.pumpWidget(_host(_pending(loading)));
    loading.value = false;
    await tester.pump();
    expect(find.text('content'), findsOneWidget);
    await tester.pumpAndSettle();

    loading.value = true;
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('loading'), findsOneWidget);
    expect(find.text('content'), findsNothing);
    loading.value = false;
    await tester.pump();
    expect(find.text('content'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('custom search status retains its illustration', (tester) async {
    await tester.pumpWidget(
      _host(
        const ui.NullStatusSwitcher(
          isEmpty: true,
          isSearching: true,
          searchStatus: ui.NullStatus(
            label: 'Custom source search',
            illustration: _SearchIllustration(),
          ),
          nullStatus: ui.NullStatus(
            label: 'Empty',
            illustration: _SearchIllustration(),
          ),
          child: Text('content'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Custom source search'), findsOneWidget);
    expect(
      tester.widget<ui.NullStatus>(find.byType(ui.NullStatus)).illustration,
      const _SearchIllustration(),
    );
  });
}
