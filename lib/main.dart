import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:fl_steam_lua/app/presentation/licenses.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  appui.registerAppLicenses();
  final services = AppServices(AppPaths.platform());
  installAppLogHooks(services.applicationLog);
  services.applicationLog.record(
    LogLevel.info,
    'application',
    'Starting FlSteamLua',
  );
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
    try {
      await desktop.initialize();
    } catch (error, stack) {
      services.startupErrors.add('Desktop: $error');
      services.applicationLog.record(
        LogLevel.error,
        'desktop',
        '$error',
        stack: stack,
      );
    }
  }
  runApp(
    ProviderScope(
      overrides: [appServicesProvider.overrideWithValue(services)],
      child: FlSteamLuaApp(startupInitialization: services.initialize),
    ),
  );
}

class FlSteamLuaApp extends ConsumerStatefulWidget {
  const FlSteamLuaApp({super.key, this.startupInitialization});

  final Future<void> Function()? startupInitialization;

  @override
  ConsumerState<FlSteamLuaApp> createState() => _FlSteamLuaAppState();
}

class _FlSteamLuaAppState extends ConsumerState<FlSteamLuaApp>
    with WidgetsBindingObserver {
  (Object, StackTrace)? _startupError;
  var _startupStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Seed the lifecycle before subsequent window or engine events arrive.
    scheduleMicrotask(() {
      if (mounted) _updateVisibility(WidgetsBinding.instance.lifecycleState);
    });
    if (widget.startupInitialization case final initialize?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_initialize(initialize));
      });
    }
  }

  Future<void> _initialize(Future<void> Function() initialize) async {
    if (_startupStarted) return;
    _startupStarted = true;
    try {
      await initialize();
    } catch (error, stack) {
      final services = ref.read(appServicesProvider);
      services.applicationLog.record(
        LogLevel.error,
        'startup',
        '$error',
        stack: stack,
      );
      if (mounted) setState(() => _startupError = (error, stack));
    }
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
        services,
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
        return PrismApp(
          title: 'FlSteamLua',
          debugShowCheckedModeBanner: false,
          theme: appui.buildAppTheme(
            seedColor: seed,
            colorStyle: colorStyle,
            fontFamily: fontFamily.isEmpty ? null : fontFamily,
          ),
          darkTheme: appui.buildAppTheme(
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
          localizationsDelegates: appLocalizationsDelegates,
          textScale: appearance.textScaleEnabled.value
              ? appearance.textScale.value
              : null,
          liquidGlass: appearance.liquidGlass.value == 'none'
              ? null
              : appearance.liquidGlass.value == 'standard'
              ? LiquidGlassQuality.standard
              : LiquidGlassQuality.ultra,
          themeTransitionBuilder: (context, child) => flapp.ThemeTransition(
            reduceMotion: MediaQuery.disableAnimationsOf(context),
            suspended: services.backgroundIdle,
            child: child!,
          ),
          builder: (context, child) => LayoutBuilder(
            builder: (context, constraints) => ViewScope(
              size: constraints.biggest,
              isMobile: false,
              windowControls: Size.zero,
              child: ValueListenableBuilder<bool>(
                valueListenable: services.backgroundIdle,
                builder: (context, idle, _) => TickerMode(
                  enabled: !idle,
                  child: flapp.StatusManager(
                    key: appui.appFeedbackKey,
                    topOffset: appui.windowHeaderHeight + ui.pageToolbarHeight,
                    child: ListenableBuilder(
                      listenable: services.library,
                      builder: (context, _) => LocalGameCatalog(
                        games: services.library.games,
                        child: child!,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          home: Builder(
            builder: (context) =>
                widget.startupInitialization != null && !services.initialized
                ? _StartupPage(error: _startupError)
                : settings.quickStartDismissed
                ? AppShell(services: services)
                : QuickStartWindow(services: services),
          ),
        );
      },
    );
  }
}

class _StartupPage extends StatelessWidget {
  const _StartupPage({this.error});

  final (Object, StackTrace)? error;

  @override
  Widget build(BuildContext context) {
    final failure = error;
    final colorScheme = Theme.of(context).colorScheme;
    return Surface(
      color: colorScheme.surface,
      child: Center(
        child: failure == null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset('assets/branding/app.png', width: 88, height: 88),
                  const SizedBox(height: 24),
                  Text('FlSteamLua', style: AppTextStyle.title1.of(context)),
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.appStarting,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 24),
                  const ui.ActivityIndicator(size: 32),
                ],
              )
            : ui.NullStatus(
                label: context.l10n.startupFailed,
                description: '${failure.$1}',
                illustration: flapp.AppIllustration.error,
                action: ui.TonalButton(
                  label: context.l10n.details,
                  glyph: flapp.AppGlyphs.info,
                  onPressed: () => appui.AppDialogs.alert(
                    context,
                    title: context.l10n.startupFailed,
                    message: '${failure.$1}\n\n${failure.$2}',
                  ),
                ),
              ),
      ),
    );
  }
}
