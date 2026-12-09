import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_window_header.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/steam_client_status.dart';
import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/features/cloud/cloud_models.dart';
import 'package:fl_steam_lua/features/kernel/kernel_models.dart';
import 'package:fl_steam_lua/app/presentation/steam_logo.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _ThemeSettings extends SettingsStore {
  _ThemeSettings() : super(AppPaths('unused-theme-settings'));

  String _mode = 'system';
  final writes = <String>[];
  Completer<void>? pendingWrite;

  @override
  String get theme => _mode;

  @override
  Future<void> set(String key, Object? value) async {
    expect(key, 'theme');
    final mode = value! as String;
    writes.add(mode);
    await pendingWrite?.future;
    _mode = mode;
    notifyListeners();
  }
}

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
    binding.platformDispatcher.clearPlatformBrightnessTestValue();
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
    VoidCallback? onSetup,
  }) async {
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TestPage(
          child: Column(
            children: [
              appui.WindowHeader(
                leading: KernelPluginStatusIndicator(
                  kernel: kernel,
                  cloud: cloudStatus ?? cloud(),
                  kernelReading: kernelReading,
                  cloudReading: cloudReading,
                  kernelReadFailed: kernelReadFailed,
                  cloudReadFailed: cloudReadFailed,
                  steamStatus: steamStatus,
                  onSetup: onSetup,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ColorScheme colors(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(KernelPluginStatusIndicator)))
          .colorScheme;

  Color? iconColor(WidgetTester tester, String component) => tester
      .widget<ui.GlyphIcon>(
        find.byKey(ValueKey('caption-$component-status-icon')),
      )
      .color;

  Future<void> mountThemeButton(WidgetTester tester, _ThemeSettings settings) =>
      tester.pumpWidget(
        ListenableBuilder(
          listenable: settings,
          builder: (context, _) => TestApp(
            theme: appui.buildAppTheme(),
            darkTheme: appui.buildAppTheme(brightness: Brightness.dark),
            themeMode: switch (settings.theme) {
              'light' => ThemeMode.light,
              'dark' => ThemeMode.dark,
              _ => ThemeMode.system,
            },
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: flapp.ThemeTransition(
              reduceMotion: true,
              child: TestPage(
                child: Column(
                  children: [
                    appui.WindowHeader(
                      actions: [ThemeModeButton(settings: settings)],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('theme shortcut toggles effective brightness and saves once', (
    tester,
  ) async {
    binding.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    final settings = _ThemeSettings();
    addTearDown(settings.dispose);
    await mountThemeButton(tester, settings);
    await tester.pumpAndSettle();

    final toggle = find.byType(ThemeModeButton);
    final button = find.descendant(
      of: toggle,
      matching: find.byType(IconButton),
    );
    final pin = find.byTooltip('Pin window');
    expect(tester.getRect(toggle).right, tester.getRect(pin).left);
    expect(tester.getSize(toggle), const Size.square(appui.windowHeaderHeight));
    expect(tester.widget<IconButton>(button).tooltip, 'Switch to light theme');
    expect(
      tester
          .widget<ui.GlyphIcon>(
            find.byKey(const ValueKey('caption-theme-icon')),
          )
          .glyph,
      flapp.AppGlyphs.sun,
    );

    settings.pendingWrite = Completer<void>();
    calls.clear();
    await tester.tapAt(tester.getTopLeft(toggle) + const Offset(9, 11));
    await tester.pump();
    expect(settings.writes, ['light']);
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    expect(calls, isEmpty);
    settings.pendingWrite!.complete();
    await tester.pumpAndSettle();
    expect(settings.theme, 'light');
    expect(tester.widget<IconButton>(button).tooltip, 'Switch to dark theme');
    expect(
      tester
          .widget<ui.GlyphIcon>(
            find.byKey(const ValueKey('caption-theme-icon')),
          )
          .glyph,
      flapp.AppGlyphs.moon,
    );

    settings.pendingWrite = null;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(settings.writes, ['light', 'dark']);
    expect(settings.theme, 'dark');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('theme shortcut supports keyboard activation', (tester) async {
    final settings = _ThemeSettings();
    addTearDown(settings.dispose);
    await mountThemeButton(tester, settings);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(settings.writes, ['dark']);
    expect(settings.theme, 'dark');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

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
    'all component states open initialization and retain their details',
    (tester) async {
      var opened = 0;
      final texts = lookupAppLocalizations(const Locale('en'));
      void onSetup() => opened++;
      void expectDetails(String kernel, String plugin) {
        for (final (component, details) in [
          ('kernel', kernel),
          ('cloud', plugin),
        ]) {
          final tip = find.ancestor(
            of: find.byKey(ValueKey('caption-$component-status-icon')),
            matching: find.byType(Tooltip),
          );
          expect(tip, findsOneWidget);
          expect(tester.widget<Tooltip>(tip).message, details);
        }
      }

      Future<void> tapStatuses() async {
        await tester.tap(
          find.byKey(const ValueKey('caption-kernel-status-icon')),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(
          find.byKey(const ValueKey('caption-cloud-status-icon')),
        );
        await tester.pump(const Duration(milliseconds: 400));
      }

      await mount(tester, kernel: const KernelInstallation(), onSetup: onSetup);
      expectDetails(
        texts.captionKernelDetails(texts.kernelStateNotInstalled),
        texts.captionCloudDetails(texts.configurationEnabled),
      );
      await tapStatuses();
      expect(opened, 2);

      await mount(
        tester,
        cloudStatus: cloud(installed: false),
        onSetup: onSetup,
      );
      expectDetails(
        texts.captionKernelDetails('1.5.5.5 · ${texts.configurationEnabled}'),
        texts.captionCloudDetails(texts.notInstalled),
      );
      await tapStatuses();
      expect(opened, 4);

      await mount(tester, onSetup: onSetup);
      expectDetails(
        texts.captionKernelDetails('1.5.5.5 · ${texts.configurationEnabled}'),
        texts.captionCloudDetails(texts.configurationEnabled),
      );
      await tapStatuses();
      expect(opened, 6);

      await mount(
        tester,
        kernel: const KernelInstallation(),
        cloudStatus: cloud(installed: false),
        kernelReading: true,
        cloudReading: true,
        onSetup: onSetup,
      );
      expectDetails(
        texts.captionKernelDetails(texts.captionStatusChecking),
        texts.captionCloudDetails(texts.captionStatusChecking),
      );
      await tapStatuses();
      expect(opened, 8);

      await mount(
        tester,
        kernel: const KernelInstallation(),
        cloudStatus: cloud(installed: false),
        kernelReadFailed: true,
        cloudReadFailed: true,
        onSetup: onSetup,
      );
      expectDetails(
        texts.captionKernelDetails(texts.captionStatusReadFailed),
        texts.captionCloudDetails(texts.captionStatusReadFailed),
      );
      await tapStatuses();
      expect(opened, 10);

      await mount(
        tester,
        kernel: const KernelInstallation(
          installed: true,
          files: ['OpenSteamTool.dll.off'],
        ),
        cloudStatus: cloud(enabled: false),
        onSetup: onSetup,
      );
      expectDetails(
        texts.captionKernelDetails(texts.kernelStateDisabled),
        texts.captionCloudDetails(texts.disabled),
      );
      await tapStatuses();
      expect(opened, 12);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
          of: find.byType(appui.WindowHeader),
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

      final header = tester.getRect(find.byType(appui.WindowHeader));
      final core = tester.getRect(
        find.byKey(const ValueKey('caption-kernel-status-icon')),
      );
      final plugin = tester.getRect(
        find.byKey(const ValueKey('caption-cloud-status-icon')),
      );
      expect(header.height, appui.windowHeaderHeight);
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
          of: find.byType(appui.WindowHeader),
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
