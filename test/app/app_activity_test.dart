import 'package:prism_ui/prism_ui.dart' as ui;

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/dashboard_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

class _ActivityTimer implements Timer {
  bool _active = true;

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

class _ActivityCloud extends CloudService {
  _ActivityCloud({required super.paths, required super.settings})
    : super(configDirectory: paths.file('cloud-fixture'));

  @override
  Future<void> refreshStatus() async {}
}

class _ActivityServices extends AppServices {
  _ActivityServices(super.paths) {
    super.cloud.dispose();
    super.preferences.dispose();
  }

  int reconciliations = 0;
  final refreshTimers = <_ActivityTimer>[];

  @override
  CloudService get cloud => _cloud;

  late final _cloud = _ActivityCloud(paths: paths, settings: settings);

  @override
  PreferencesController get preferences => _preferences;

  late final _preferences = PreferencesController(
    paths: paths,
    settings: settings,
    library: library,
    tasks: tasks,
    supportsStartup: false,
    watchFiles: false,
    periodicTimer: (_, _) {
      final timer = _ActivityTimer();
      refreshTimers.add(timer);
      return timer;
    },
    libraryRefresh: () async {
      reconciliations++;
    },
  );
}

class _RetainedRoute extends StatefulWidget {
  const _RetainedRoute({super.key});

  @override
  State<_RetainedRoute> createState() => _RetainedRouteState();
}

class _RetainedRouteState extends State<_RetainedRoute> {
  int count = 0;

  @override
  Widget build(BuildContext context) => TestPage(
    child: Center(
      child: TextButton(
        onPressed: () => setState(() => count++),
        child: Text('Retained count: $count'),
      ),
    ),
  );
}

void main() {
  late Directory root;
  late _ActivityServices services;

  setUp(() async {
    final taskTemp = Directory(
      p.join(
        Directory.current.path,
        '.temp',
        'memory-optimization-20261207',
        'app-activity',
      ),
    );
    await taskTemp.create(recursive: true);
    root = await taskTemp.createTemp('fixture-');
    services = _ActivityServices(AppPaths(p.join(root.path, 'app')));
    await services.paths.initialize();
    await services.settings.set('quickStartDismissed', true);
    await services.settings.set('autoCheckUpdates', false);
    await services.settings.set('autoCheckKernelUpdate', false);
    await services.settings.set('themeFollowSystem', false);
    await services.settings.set('theme', 'light');
    await services.settings.set('liquidGlass', 'ultra');
    await services.preferences.initialize();
  });

  tearDown(() async {
    await services.shutdown();
    services.dispose();
    await root.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appServicesProvider.overrideWithValue(services)],
        child: const FlSteamLuaApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
    'inactive stays foreground and sustained hiding preserves navigation state',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await mount(tester);
      final routeKey = GlobalKey<_RetainedRouteState>();
      Navigator.of(tester.element(find.byType(DashboardPage))).push(
        FadePageRoute<void>(builder: (_) => _RetainedRoute(key: routeKey)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Retained count: 0'));
      await tester.pump();
      final retained = routeKey.currentState!;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(services.foreground.value, isTrue);
      await tester.pump();
      expect(TickerMode.valuesOf(routeKey.currentContext!).enabled, isTrue);
      expect(ui.LiquidGlassScope.of(routeKey.currentContext!), isTrue);
      expect(services.reconciliations, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(services.foreground.value, isFalse);
      expect(services.backgroundIdle.value, isFalse);
      expect(
        services.refreshTimers.where((timer) => timer.isActive),
        hasLength(1),
      );
      // Pump checks widget wiring; it does not simulate an OS-hidden render frame.
      await tester.pump(const Duration(seconds: 14));
      expect(services.backgroundIdle.value, isFalse);
      expect(TickerMode.valuesOf(routeKey.currentContext!).enabled, isTrue);
      expect(ui.LiquidGlassScope.of(routeKey.currentContext!), isTrue);
      expect(services.reconciliations, 0);

      await tester.pump(const Duration(seconds: 1));
      expect(services.backgroundIdle.value, isTrue);
      expect(services.refreshTimers.where((timer) => timer.isActive), isEmpty);
      // Hidden windows do not schedule frames; explicitly build the pending
      // widget update to verify its wiring separately from OS frame delivery.
      tester.binding.scheduleForcedFrame();
      await tester.pump();
      expect(TickerMode.valuesOf(routeKey.currentContext!).enabled, isFalse);
      expect(ui.LiquidGlassScope.of(routeKey.currentContext!), isTrue);
      expect(routeKey.currentState, same(retained));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(services.foreground.value, isTrue);
      expect(services.backgroundIdle.value, isFalse);
      await tester.pump();
      expect(services.reconciliations, 1);
      expect(TickerMode.valuesOf(routeKey.currentContext!).enabled, isTrue);
      expect(ui.LiquidGlassScope.of(routeKey.currentContext!), isTrue);
      expect(routeKey.currentState, same(retained));
      expect(find.text('Retained count: 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('brief hiding cancels pending suspension without reconciling', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await mount(tester);
    final originalTimer = services.refreshTimers.single;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 10));
    expect(services.foreground.value, isFalse);
    expect(services.backgroundIdle.value, isFalse);
    expect(originalTimer.isActive, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 6));
    expect(services.foreground.value, isTrue);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.reconciliations, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 14));
    expect(services.backgroundIdle.value, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 20));
    expect(services.foreground.value, isTrue);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.reconciliations, 0);
    expect(services.refreshTimers, [same(originalTimer)]);
    expect(originalTimer.isActive, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'hidden launch uses the grace period and restoration reconciles once',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await mount(tester);
      expect(services.foreground.value, isFalse);
      expect(services.backgroundIdle.value, isFalse);
      expect(
        services.refreshTimers.where((timer) => timer.isActive),
        hasLength(1),
      );
      expect(services.reconciliations, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(AppServices.backgroundIdleDelay);
      expect(services.foreground.value, isFalse);
      expect(services.backgroundIdle.value, isTrue);
      expect(services.refreshTimers.where((timer) => timer.isActive), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(services.reconciliations, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(services.foreground.value, isTrue);
      expect(services.backgroundIdle.value, isFalse);
      await tester.pump();
      expect(services.reconciliations, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(services.reconciliations, 1);
      expect(
        services.refreshTimers.where((timer) => timer.isActive),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
