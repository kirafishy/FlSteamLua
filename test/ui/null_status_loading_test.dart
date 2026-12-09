import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

Widget _host(Widget child, {GlobalKey<NavigatorState>? navigatorKey}) =>
    TestApp(
      navigatorKey: navigatorKey,
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: TestPage(child: child),
    );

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

  testWidgets('custom source search status is retained', (tester) async {
    await tester.pumpWidget(
      _host(
        const ui.NullStatusSwitcher(
          isEmpty: true,
          isSearching: true,
          searchStatus: ui.NullStatus(
            label: 'Custom source search',
            illustration: flapp.AppIllustration.lua,
          ),
          nullStatus: ui.NullStatus(
            label: 'Empty',
            illustration: flapp.AppIllustration.lua,
          ),
          child: Text('content'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Custom source search'), findsOneWidget);
    expect(
      tester.widget<ui.NullStatus>(find.byType(ui.NullStatus)).illustration,
      flapp.AppIllustration.lua,
    );
  });

  testWidgets(
    'page loading uses relay shapes at the upstream responsive size',
    (tester) async {
      for (final (height, size) in [(800.0, 128.0), (500.0, 96.0)]) {
        await tester.pumpWidget(
          _host(
            MediaQuery(
              data: MediaQueryData(size: Size(1000, height)),
              child: const Center(child: ui.ActivityIndicator.page()),
            ),
          ),
        );
        expect(
          tester.getSize(find.byType(ui.ActivityIndicator)),
          Size.square(size),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(SchedulerBinding.instance.transientCallbackCount, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(SchedulerBinding.instance.transientCallbackCount, 0);
      }
    },
  );

  testWidgets(
    'page indicator shares its switcher presence and obeys TickerMode',
    (tester) async {
      final presence = AnimationController(vsync: tester, value: 1);
      addTearDown(presence.dispose);
      Widget scene(bool active) => _host(
        Center(
          child: TickerMode(
            enabled: active,
            child: ui.ActivityPresence(
              animation: presence,
              child: const ui.ActivityIndicator.page(),
            ),
          ),
        ),
      );
      await tester.pumpWidget(scene(true));
      await tester.pump(const Duration(milliseconds: 300));
      presence.value = 0;
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(scene(false));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      await tester.pump(const Duration(milliseconds: 500));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
