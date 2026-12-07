import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app_services.dart';
import 'app/app_shell.dart';
import 'app/quick_start_page.dart';
import 'core/app_paths.dart';
import 'core/system_appearance.dart';
import 'features/library/local_game_picker.dart';
import 'features/logs/app_log_hooks.dart';
import 'features/logs/log_entry.dart';
import 'platform/desktop/desktop_integration.dart';
import 'ui/localization.dart';
import 'ui/ui.dart' as ui;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ui.registerAppLicenses();
  final services = AppServices(AppPaths.platform());
  installAppLogHooks(services.applicationLog);
  services.applicationLog.record(
    LogLevel.info,
    'application',
    'Starting FlSteamLua',
  );
  try {
    await services.initialize();
  } catch (error, stack) {
    services.applicationLog.record(
      LogLevel.error,
      'startup',
      '$error',
      stack: stack,
    );
    await services.applicationLog.flush();
    rethrow;
  }
  if (Platform.isWindows) {
    final desktop = DesktopIntegration(
      settings: services.settings,
      onExitRequested: services.shutdown,
      onVisibilityChanged: services.setDesktopForeground,
      onRestartSteam: services.library.processActions.restart,
      onError: (error) {
        services.startupErrors.add('Desktop: $error');
        services.applicationLog.record(LogLevel.error, 'desktop', '$error');
      },
    );
    await desktop.initialize();
  }
  runApp(
    ProviderScope(
      overrides: [appServicesProvider.overrideWithValue(services)],
      child: const FlSteamLuaApp(),
    ),
  );
}

class FlSteamLuaApp extends ConsumerStatefulWidget {
  const FlSteamLuaApp({super.key});

  @override
  ConsumerState<FlSteamLuaApp> createState() => _FlSteamLuaAppState();
}

class _FlSteamLuaAppState extends ConsumerState<FlSteamLuaApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Seed the lifecycle before subsequent window or engine events arrive.
    scheduleMicrotask(() {
      if (mounted) _updateVisibility(WidgetsBinding.instance.lifecycleState);
    });
  }

  void _updateVisibility(AppLifecycleState? state) {
    ref.read(appServicesProvider).setLifecycleForeground(switch (state) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _updateVisibility(state);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(appServicesProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([
        services.settings,
        services.settingsController,
      ]),
      builder: (context, _) {
        final settings = services.settings;
        final appearance = services.settingsController;
        final fontFamily = appearance.fontFamily.value;
        final colorStyle = switch (appearance.colorStyle.value) {
          'tinted' => ui.ColorStyle.tinted,
          'soft' => ui.ColorStyle.soft,
          'monochrome' => ui.ColorStyle.monochrome,
          _ => ui.ColorStyle.vivid,
        };
        final seed = Color(
          appearance.themeFollowSystem.value
              ? systemAccentColor()
              : appearance.themeSeed.value,
        );
        return MaterialApp(
          title: 'FlSteamLua',
          debugShowCheckedModeBanner: false,
          themeAnimationStyle: AnimationStyle.noAnimation,
          theme: ui.buildAppTheme(
            seedColor: seed,
            colorStyle: colorStyle,
            fontFamily: fontFamily.isEmpty ? null : fontFamily,
          ),
          darkTheme: ui.buildAppTheme(
            brightness: Brightness.dark,
            seedColor: seed,
            colorStyle: colorStyle,
            pureBlack: appearance.pureBlack.value,
            fontFamily: fontFamily.isEmpty ? null : fontFamily,
          ),
          themeMode: switch (appearance.theme.value) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          locale: resolveAppLocale(appearance.setting('language', 'zh').value),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          scrollBehavior: const ui.BaseScrollBehavior(),
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return ValueListenableBuilder<bool>(
              valueListenable: services.backgroundIdle,
              builder: (context, backgroundIdle, _) => TickerMode(
                enabled: !backgroundIdle,
                child: MediaQuery(
                  data: appearance.textScaleEnabled.value
                      ? media.copyWith(
                          textScaler: TextScaler.linear(
                            appearance.textScale.value,
                          ),
                        )
                      : media,
                  child: ui.LiquidGlassScope(
                    enabled: appearance.liquidGlass.value != 'none',
                    quality: appearance.liquidGlass.value == 'standard'
                        ? ui.LiquidGlassQuality.standard
                        : ui.LiquidGlassQuality.ultra,
                    child: ui.LiquidGlassHost(
                      enabled: appearance.liquidGlass.value != 'none',
                      suspended: services.backgroundIdle,
                      child: ui.StatusManager(
                        key: ui.appFeedbackKey,
                        topOffset: ui.windowHeaderHeight + ui.pageToolbarHeight,
                        child: ui.ThemeCrossFade(
                          reduceMotion: MediaQuery.disableAnimationsOf(context),
                          suspended: services.backgroundIdle,
                          child: ListenableBuilder(
                            listenable: services.library,
                            child: child,
                            builder: (context, child) => LocalGameCatalog(
                              games: services.library.games,
                              child: child!,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          home: settings.quickStartDismissed
              ? AppShell(services: services)
              : QuickStartWindow(services: services),
        );
      },
    );
  }
}
