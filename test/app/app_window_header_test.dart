import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_window_header.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/steam_client_status.dart';
import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/features/cloud/cloud_models.dart';
import 'package:fl_steam_lua/features/kernel/kernel_models.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/steam_logo.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  final calls = <String>[];
  const readyKernel = KernelInstallation(
    installed: true,
    enabled: true,
    entryState: InjectionEntryState.dwmapi,
    version: '1.5.5.5',
  );

  CloudStatus cloud({
    bool installed = true,
    bool enabled = true,
    bool pendingRestart = false,
  }) => CloudStatus(
    enabled: enabled,
    pluginInstalled: installed,
    syncPath: '',
    provider: 'folder',
    configured: false,
    coreReady: false,
    pendingRestart: pendingRestart,
  );

  setUp(() {
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'isAlwaysOnTop' || 'isMaximized' || 'isFullScreen' => false,
        _ => null,
      };
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> mount(
    WidgetTester tester, {
    KernelInstallation kernel = readyKernel,
    CloudStatus? cloudStatus,
    bool kernelReading = false,
    bool cloudReading = false,
    bool kernelReadFailed = false,
    bool cloudReadFailed = false,
    SteamClientStatus? steamStatus,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              ui.WindowHeader(
                leading: KernelPluginStatusIndicator(
                  kernel: kernel,
                  cloud: cloudStatus ?? cloud(),
                  kernelReading: kernelReading,
                  cloudReading: cloudReading,
                  kernelReadFailed: kernelReadFailed,
                  cloudReadFailed: cloudReadFailed,
                  steamStatus: steamStatus,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ColorScheme colors(WidgetTester tester) => Theme.of(
    tester.element(find.byType(KernelPluginStatusIndicator)),
  ).colorScheme;

  Color? iconColor(WidgetTester tester, String component) => tester
      .widget<ui.GlyphIcon>(
        find.byKey(ValueKey('caption-$component-status-icon')),
      )
      .color;

  testWidgets(
    'kernel and cloud independently report missing disabled and ready states',
    (tester) async {
      await mount(tester, kernel: const KernelInstallation());
      expect(iconColor(tester, 'kernel'), colors(tester).error);
      expect(iconColor(tester, 'cloud'), colors(tester).success);

      await mount(
        tester,
        kernel: const KernelInstallation(),
        cloudStatus: cloud(installed: false),
      );
      expect(iconColor(tester, 'kernel'), colors(tester).error);
      expect(iconColor(tester, 'cloud'), colors(tester).error);

      await mount(tester, cloudStatus: cloud(installed: false));
      expect(iconColor(tester, 'kernel'), colors(tester).success);
      expect(iconColor(tester, 'cloud'), colors(tester).error);

      await mount(
        tester,
        kernel: const KernelInstallation(
          installed: true,
          files: ['OpenSteamTool.dll.off'],
        ),
      );
      expect(iconColor(tester, 'kernel'), colors(tester).warning);
      expect(iconColor(tester, 'cloud'), colors(tester).success);

      await mount(
        tester,
        kernel: const KernelInstallation(
          installed: true,
          entryState: InjectionEntryState.bothActive,
        ),
        cloudStatus: cloud(enabled: false),
      );
      expect(iconColor(tester, 'kernel'), colors(tester).warning);
      expect(iconColor(tester, 'cloud'), colors(tester).warning);

      await mount(tester, cloudStatus: cloud(pendingRestart: true));
      expect(iconColor(tester, 'kernel'), colors(tester).success);
      expect(iconColor(tester, 'cloud'), colors(tester).success);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('reading and failures affect only their own status icon', (
    tester,
  ) async {
    await mount(tester, kernelReading: true);
    expect(iconColor(tester, 'kernel'), colors(tester).onSurfaceVariant);
    expect(iconColor(tester, 'cloud'), colors(tester).success);

    await mount(tester, cloudReading: true);
    expect(iconColor(tester, 'kernel'), colors(tester).success);
    expect(iconColor(tester, 'cloud'), colors(tester).onSurfaceVariant);

    await mount(tester, kernelReadFailed: true);
    expect(iconColor(tester, 'kernel'), colors(tester).warning);
    expect(iconColor(tester, 'cloud'), colors(tester).success);

    await mount(tester, cloudReadFailed: true);
    expect(iconColor(tester, 'kernel'), colors(tester).success);
    expect(iconColor(tester, 'cloud'), colors(tester).warning);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'caption shows two compact icons with separate details and remains draggable',
    (tester) async {
      await mount(tester);
      final indicator = find.byType(KernelPluginStatusIndicator);
      expect(
        find.descendant(of: indicator, matching: find.byType(ui.GlyphIcon)),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(ui.WindowHeader),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
      final tips = tester
          .widgetList<Tooltip>(
            find.descendant(of: indicator, matching: find.byType(Tooltip)),
          )
          .toList();
      expect(tips, hasLength(2));
      expect(tips[0].message, isNot(tips[1].message));
      expect(tips[0].message, contains('1.5.5.5'));
      expect(tips[1].message, isNot(contains('1.5.5.5')));

      final header = tester.getRect(find.byType(ui.WindowHeader));
      final core = tester.getRect(
        find.byKey(const ValueKey('caption-kernel-status-icon')),
      );
      final plugin = tester.getRect(
        find.byKey(const ValueKey('caption-cloud-status-icon')),
      );
      expect(header.height, ui.windowHeaderHeight);
      expect(core.center.dy, header.center.dy);
      expect(plugin.center.dy, core.center.dy);
      expect(plugin.right, lessThan(70));

      calls.clear();
      await tester.dragFrom(core.center, const Offset(80, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(calls, contains('startDragging'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Steam shows the supplied SVG and clicks start or restart once', (
    tester,
  ) async {
    late Directory temporary;
    late SettingsStore settings;
    late SteamClientStatus status;
    var running = false, starts = 0, restarts = 0;
    Completer<void>? startGate;
    await tester.runAsync(() async {
      temporary = await Directory.systemTemp.createTemp('steam-caption-');
      final paths = AppPaths('${temporary.path}/app');
      await paths.initialize();
      settings = SettingsStore(paths);
      await settings.set('steamPath', temporary.path);
      await File('${temporary.path}/steam.exe').writeAsBytes([77, 90]);
      status = SteamClientStatus(
        settings: settings,
        actions: SteamProcessActions(
          isRunning: () async => running,
          start: () async {
            starts++;
            await startGate?.future;
            running = true;
          },
          restart: () async {
            restarts++;
            running = true;
          },
          stop: () async => fail('Unexpected Steam stop'),
        ),
      );
      await status.refresh();
    });
    try {
      await mount(tester, steamStatus: status);
      await tester.pumpAndSettle();
      final steamImage = find.byKey(
        const ValueKey('caption-steam-status-icon'),
      );
      final steamButton = find.byKey(const ValueKey('caption-steam-status'));
      expect(tester.widget<SteamLogo>(steamImage).color, colors(tester).error);
      expect(find.byType(SteamLogo), findsOneWidget);
      expect(
        find.descendant(of: steamImage, matching: find.byType(CustomPaint)),
        findsOneWidget,
      );
      expect(
        tester.widget<IconButton>(steamButton).tooltip,
        contains('Click to start'),
      );
      expect(
        find.descendant(
          of: find.byType(ui.WindowHeader),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(KernelPluginStatusIndicator),
          matching: find.byType(ui.GlyphIcon),
        ),
        findsNWidgets(2),
      );
      startGate = Completer<void>();
      await tester.tap(steamButton);
      await tester.pump(const Duration(milliseconds: 350));
      expect(status.busy, isTrue);
      expect(tester.widget<IconButton>(steamButton).onPressed, isNull);
      startGate.complete();
      await tester.runAsync(() async {
        for (var i = 0; i < 100 && status.busy; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(starts, 1);
      expect(restarts, 0);
      expect(
        tester.widget<SteamLogo>(steamImage).color,
        colors(tester).success,
      );
      expect(
        tester.widget<IconButton>(steamButton).tooltip,
        contains('Click to restart'),
      );
      await tester.tap(steamButton);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(() async {
        for (var i = 0; i < 100 && status.busy; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(starts, 1);
      expect(restarts, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      status.dispose();
      settings.dispose();
      await tester.runAsync(() => temporary.delete(recursive: true));
    }
  });
}
