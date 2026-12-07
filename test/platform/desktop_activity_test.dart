import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:fl_steam_lua/platform/desktop/desktop_integration.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

class _RefreshTimer implements Timer {
  bool _active = true;

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

class _DesktopCloud extends CloudService {
  _DesktopCloud({required super.paths, required super.settings})
    : super(configDirectory: paths.file('cloud-fixture'));

  @override
  Future<void> refreshStatus() async {}
}

class _DesktopServices extends AppServices {
  _DesktopServices(super.paths) {
    super.cloud.dispose();
    super.preferences.dispose();
  }

  int reconciliations = 0;
  final refreshTimers = <_RefreshTimer>[];

  @override
  CloudService get cloud => _cloud;
  late final _cloud = _DesktopCloud(paths: paths, settings: settings);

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
      final timer = _RefreshTimer();
      refreshTimers.add(timer);
      return timer;
    },
    libraryRefresh: () async => reconciliations++,
  );
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const windowChannel = MethodChannel('window_manager');
  const trayChannel = MethodChannel('tray_manager');
  const screenChannel = MethodChannel(
    'dev.leanflutter.plugins/screen_retriever',
  );
  const display = <String, Object>{
    'id': 'fixture-display',
    'size': <String, double>{'width': 1920, 'height': 1080},
    'visiblePosition': <String, double>{'dx': 0, 'dy': 0},
    'visibleSize': <String, double>{'width': 1920, 'height': 1040},
  };
  late Directory root;
  late _DesktopServices services;
  late DesktopIntegration desktop;
  var minimized = false;
  var visible = true;

  setUp(() async {
    minimized = false;
    visible = true;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(windowChannel, (
      call,
    ) async {
      return switch (call.method) {
        'isMinimized' => minimized,
        'isVisible' => visible,
        'isMaximized' || 'isFullScreen' || 'isAlwaysOnTop' => false,
        'getBounds' => <String, double>{
          'x': 0,
          'y': 0,
          'width': 1280,
          'height': 820,
        },
        _ => null,
      };
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      trayChannel,
      (_) async => null,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(screenChannel, (
      call,
    ) async {
      return switch (call.method) {
        'getPrimaryDisplay' => display,
        'getAllDisplays' => <String, Object>{
          'displays': [display],
        },
        'getCursorScreenPoint' => <String, double>{'dx': 500, 'dy': 400},
        _ => null,
      };
    });
    final taskTemp = Directory(
      p.join(
        Directory.current.path,
        '.temp',
        'memory-analysis-20261207',
        'desktop-activity',
      ),
    );
    await taskTemp.create(recursive: true);
    root = await taskTemp.createTemp('fixture-');
    services = _DesktopServices(AppPaths(p.join(root.path, 'app')));
    await services.paths.initialize();
    await services.settings.set('quickStartDismissed', true);
    await services.settings.set('autoCheckUpdates', false);
    await services.settings.set('autoCheckKernelUpdate', false);
    await services.settings.set('themeFollowSystem', false);
    await services.settings.set('theme', 'light');
    await services.settings.set('liquidGlass', 'none');
    await services.preferences.initialize(runDueChecks: false);
    desktop = DesktopIntegration(
      settings: services.settings,
      onVisibilityChanged: services.setDesktopForeground,
    );
  });

  tearDown(() async {
    await desktop.dispose();
    await services.shutdown();
    services.dispose();
    await root.delete(recursive: true);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      windowChannel,
      null,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(trayChannel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      screenChannel,
      null,
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await desktop.initialize();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appServicesProvider.overrideWithValue(services)],
        child: const FlSteamLuaApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(windowManager.listeners, contains(desktop));
    expect(services.foreground.value, isTrue);
    expect(services.backgroundIdle.value, isFalse);
  }

  Future<void> event(String name) async {
    switch (name) {
      case 'minimize':
        minimized = true;
      case 'restore' || 'maximize':
        minimized = false;
      case 'hide':
        visible = false;
      case 'show':
        visible = true;
    }
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      windowChannel.name,
      windowChannel.codec.encodeMethodCall(
        MethodCall('onEvent', <String, Object>{'eventName': name}),
      ),
      null,
    );
  }

  testWidgets(
    'native minimize survives inactive and enters idle after the grace period',
    (tester) async {
      await mount(tester);
      final originalTimer = services.refreshTimers.single;
      await event('minimize');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await event('blur');
      expect(services.foreground.value, isFalse);
      expect(services.backgroundIdle.value, isFalse);

      await tester.pump(const Duration(milliseconds: 14999));
      expect(services.backgroundIdle.value, isFalse);
      expect(originalTimer.isActive, isTrue);
      await event('minimize');
      await tester.pump(const Duration(milliseconds: 1));
      expect(services.backgroundIdle.value, isTrue);
      expect(originalTimer.isActive, isFalse);
      expect(services.reconciliations, 0);

      await event('restore');
      await tester.pump();
      expect(services.foreground.value, isTrue);
      expect(services.backgroundIdle.value, isFalse);
      expect(services.reconciliations, 1);
      await event('restore');
      await event('show');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(services.reconciliations, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('brief native hiding keeps the original refresh timer', (
    tester,
  ) async {
    await mount(tester);
    final originalTimer = services.refreshTimers.single;
    await event('hide');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 5));
    expect(services.foreground.value, isFalse);
    expect(services.backgroundIdle.value, isFalse);

    await event('show');
    await tester.pump(const Duration(seconds: 20));
    expect(services.foreground.value, isTrue);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.reconciliations, 0);
    expect(services.refreshTimers, [same(originalTimer)]);
    expect(originalTimer.isActive, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('maximizing a minimized window resumes and reconciles once', (
    tester,
  ) async {
    await mount(tester);
    await event('maximize');
    await event('minimize');
    await tester.pump(AppServices.backgroundIdleDelay);
    expect(services.foreground.value, isFalse);
    expect(services.backgroundIdle.value, isTrue);
    expect(services.reconciliations, 0);
    expect(services.refreshTimers.every((timer) => !timer.isActive), isTrue);

    await event('maximize');
    await tester.pump();
    expect(services.foreground.value, isTrue);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.reconciliations, 1);
    expect(
      services.refreshTimers.where((timer) => timer.isActive),
      hasLength(1),
    );
    await event('maximize');
    await tester.pump();
    expect(services.reconciliations, 1);
    expect(
      services.refreshTimers.where((timer) => timer.isActive),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('show and restore require both visible and nonminimized state', (
    tester,
  ) async {
    await mount(tester);
    await event('minimize');
    await tester.pump(const Duration(seconds: 10));
    await event('show');
    expect(services.foreground.value, isFalse);
    await tester.pump(const Duration(seconds: 5));
    expect(services.backgroundIdle.value, isTrue);

    await event('hide');
    await event('restore');
    expect(services.foreground.value, isFalse);
    expect(services.backgroundIdle.value, isTrue);
    expect(services.reconciliations, 0);
    await event('show');
    await tester.pump();
    expect(services.foreground.value, isTrue);
    expect(services.backgroundIdle.value, isFalse);
    expect(services.reconciliations, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'disposing desktop integration removes native visibility events',
    (tester) async {
      await mount(tester);
      await desktop.dispose();
      expect(windowManager.listeners, isNot(contains(desktop)));
      await event('minimize');
      await event('hide');
      await tester.pump(const Duration(seconds: 16));
      expect(services.foreground.value, isTrue);
      expect(services.backgroundIdle.value, isFalse);
      expect(services.reconciliations, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
