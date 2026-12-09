import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;

// Isolated Windows rendering driven by callbacks and native window events.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/library_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:fl_steam_lua/platform/desktop/desktop_integration.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

final _captureKey = GlobalKey();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
var _networkAttempts = 0;
var _processAttempts = 0;
late Directory _output;

class _ScenarioBinding extends WidgetsFlutterBinding {
  void setLifecycle(AppLifecycleState state) =>
      handleAppLifecycleStateChanged(state);
}

class _NativeWindowEvents with WindowListener {
  final events = <String>[];

  @override
  void onWindowEvent(String eventName) => events.add(eventName);
}

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineClient();
}

class _OfflineClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter || invocation.memberName == #close) return null;
    _networkAttempts++;
    throw StateError('Unexpected network access: ${invocation.memberName}');
  }
}

class _FixtureCloud extends CloudService {
  _FixtureCloud({required super.paths, required super.settings})
    : super(configDirectory: paths.file('cloud-fixture'));

  @override
  Future<void> refreshStatus() async {}
}

class _FixtureServices extends AppServices {
  _FixtureServices(super.paths)
    : super(
        libraryProcessSnapshotReader: () async => [],
        libraryProcessRunner: (executable, arguments) async {
          _processAttempts++;
          throw StateError('Unexpected external process: $executable');
        },
      ) {
    super.cloud.dispose();
    super.preferences.dispose();
  }

  var reconciliations = 0;
  final refreshTimers = <Timer>[];
  @override
  CloudService get cloud => _cloud;
  late final _cloud = _FixtureCloud(paths: paths, settings: settings);
  @override
  PreferencesController get preferences => _preferences;
  late final _preferences = PreferencesController(
    paths: paths,
    settings: settings,
    library: library,
    tasks: tasks,
    supportsStartup: false,
    watchFiles: false,
    periodicTimer: (interval, callback) {
      final timer = Timer.periodic(interval, callback);
      refreshTimers.add(timer);
      return timer;
    },
    libraryRefresh: () async => reconciliations++,
  );
}

List<Element> _elements([Element? root]) {
  final result = <Element>[];
  void visit(Element element) {
    result.add(element);
    element.visitChildren(visit);
  }

  visit(root ?? _captureKey.currentContext! as Element);
  return result;
}

StatefulElement get _library =>
    _elements().singleWhere((element) => element.widget is LibraryPage)
        as StatefulElement;

flapp.AppScaffold get _libraryScaffold =>
    _elements(_library)
        .map((element) => element.widget)
        .whereType<flapp.AppScaffold>()
        .single;

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle() async {
  await Future<void>.delayed(const Duration(milliseconds: 700));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _waitForWindowEvent(bool Function() received) async {
  final timeout = Stopwatch()..start();
  while (!received() && timeout.elapsed < const Duration(seconds: 2)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final png = (await image.toByteData(format: graphics.ImageByteFormat.png))!;
    await File(p.join(_output.path, name)).writeAsBytes(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    );
    _captures.add(name);
  } finally {
    image.dispose();
  }
}

Future<void> main() async {
  final binding = _ScenarioBinding();
  _output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await _output.create(recursive: true);
  FlutterError.onError = (details) => _errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  final previousOverrides = HttpOverrides.current;
  HttpOverrides.global = _OfflineOverrides();
  final deadline = Timer(const Duration(seconds: 75), () => exit(124));
  final nativeEvents = _NativeWindowEvents();
  _FixtureServices? services;
  DesktopIntegration? desktop;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    final fixture = services = _FixtureServices(paths);
    for (final entry in <String, Object>{
      'quickStartDismissed': true,
      'autoCheckUpdates': false,
      'autoCheckKernelUpdate': false,
      'autoCheckCloudPluginUpdate': false,
      'autoUpdateKeyCache': false,
      'themeFollowSystem': false,
      'theme': 'light',
      'language': 'zh',
      'liquidGlass': 'ultra',
    }.entries) {
      await fixture.settings.set(entry.key, entry.value);
    }
    await fixture.preferences.initialize(runDueChecks: false);
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 820),
        minimumSize: Size(760, 560),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    binding.setLifecycle(AppLifecycleState.resumed);
    runApp(
      ProviderScope(
        overrides: [appServicesProvider.overrideWithValue(fixture)],
        child: RepaintBoundary(key: _captureKey, child: const FlSteamLuaApp()),
      ),
    );
    await binding.waitUntilFirstFrameRasterized;
    await _settle();
    _elements()
        .map((element) => element.widget)
        .whereType<ui.NavigationSidebar>()
        .single
        .onSelected(1);
    await _settle();
    final title = localizationsFor('zh').steamGames;
    _libraryScaffold.titleMenuItems
        .singleWhere((item) => item.label == title)
        .onPressed!();
    await _settle();
    final retained = _library.state;
    final originalTimer = fixture.refreshTimers.single;
    _require(_libraryScaffold.title == title, 'initial-steam-library-mode');
    await _capture('01-before-background-1280.png');

    binding.setLifecycle(AppLifecycleState.hidden);
    await Future<void>.delayed(const Duration(seconds: 5));
    _require(
      !fixture.foreground.value && !fixture.backgroundIdle.value,
      'five-seconds-hidden-remains-in-grace-period',
    );
    binding.setLifecycle(AppLifecycleState.resumed);
    await _settle();
    _require(
      fixture.reconciliations == 0 &&
          originalTimer.isActive &&
          fixture.refreshTimers.length == 1,
      'brief-hide-keeps-scan-timer-and-skips-reconciliation',
    );

    binding.setLifecycle(AppLifecycleState.hidden);
    await Future<void>.delayed(
      AppServices.backgroundIdleDelay + const Duration(milliseconds: 200),
    );
    _require(
      fixture.backgroundIdle.value,
      'fifteen-second-real-timer-enters-idle',
    );
    _require(
      fixture.refreshTimers.every((timer) => !timer.isActive),
      'idle-pauses-library-reconciliation',
    );
    _require(
      identical(_library.state, retained),
      'idle-retains-navigation-state',
    );
    binding.setLifecycle(AppLifecycleState.resumed);
    await _settle();
    _require(
      !fixture.backgroundIdle.value && fixture.foreground.value,
      'restoration-resumes-foreground',
    );
    _require(
      fixture.reconciliations == 1 &&
          fixture.refreshTimers.where((timer) => timer.isActive).length == 1,
      'restoration-reconciles-once-and-resumes-periodic-timer',
    );
    _require(
      identical(_library.state, retained) && _libraryScaffold.title == title,
      'restoration-keeps-library-mode-and-navigation-state',
    );
    _require(
      TickerMode.valuesOf(_library).enabled,
      'restored-page-tickers-enabled',
    );

    // Register the production desktop owner only after the callback-only
    // checks. Once registered, native visibility owns the service state.
    windowManager.addListener(nativeEvents);
    final nativeDesktop = desktop = DesktopIntegration(
      settings: fixture.settings,
      onVisibilityChanged: fixture.setDesktopForeground,
      onError: (error) => _errors.add('Desktop: $error'),
    );
    await nativeDesktop.initialize();
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    await _settle();
    _require(
      fixture.foreground.value && !fixture.backgroundIdle.value,
      'production-desktop-owner-starts-in-foreground',
    );
    final reconciliationsBeforeNative = fixture.reconciliations;
    nativeEvents.events.clear();
    await windowManager.minimize();
    await _waitForWindowEvent(() => nativeEvents.events.contains('minimize'));
    _require(
      nativeEvents.events.contains('minimize') &&
          await windowManager.isMinimized(),
      'real-native-minimize-event-and-window-state',
    );
    _require(
      !fixture.foreground.value && !fixture.backgroundIdle.value,
      'native-minimize-starts-background-grace-period',
    );
    await Future<void>.delayed(
      AppServices.backgroundIdleDelay + const Duration(milliseconds: 200),
    );
    _require(
      fixture.backgroundIdle.value && !fixture.foreground.value,
      'native-minimize-enters-idle-after-fifteen-seconds',
    );
    _require(
      fixture.refreshTimers.every((timer) => !timer.isActive) &&
          fixture.reconciliations == reconciliationsBeforeNative,
      'native-idle-pauses-reconciliation',
    );
    final restoreEventIndex = nativeEvents.events.length;
    await windowManager.restore();
    await _waitForWindowEvent(
      () => nativeEvents.events.skip(restoreEventIndex).contains('restore'),
    );
    _require(
      nativeEvents.events.skip(restoreEventIndex).contains('restore') &&
          !await windowManager.isMinimized(),
      'real-native-restore-event-and-window-state',
    );
    // The native validation guard deliberately prevents an OS-visible window.
    // Complete the production show request so its visibility owner can resume
    // even when the guarded runner does not emit a native show event.
    await nativeDesktop.show();
    await _settle();
    _require(
      fixture.foreground.value && !fixture.backgroundIdle.value,
      'native-restore-and-production-show-resume-foreground',
    );
    _require(
      fixture.reconciliations == reconciliationsBeforeNative + 1 &&
          fixture.refreshTimers.where((timer) => timer.isActive).length == 1,
      'native-restoration-reconciles-once-and-resumes-periodic-timer',
    );
    _require(
      identical(_library.state, retained) && _libraryScaffold.title == title,
      'native-restoration-keeps-library-mode-and-navigation-state',
    );
    _require(
      TickerMode.valuesOf(_library).enabled,
      'native-restored-page-tickers-enabled',
    );
    await _capture('02-after-background-1280.png');
    _require(
      _networkAttempts == 0 && _processAttempts == 0,
      'no-network-or-external-process-attempts',
    );
    _require(
      !fixture.initialized && fixture.tasks.tasks.isEmpty,
      'fixture-skips-real-steam-and-background-initialization',
    );
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    windowManager.removeListener(nativeEvents);
    await desktop?.dispose();
    binding.setLifecycle(AppLifecycleState.resumed);
    runApp(const SizedBox.shrink());
    await _settle();
    await services?.shutdown();
    services?.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'networkAttempts': _networkAttempts,
        'processAttempts': _processAttempts,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
        'nativeWindowEvents': nativeEvents.events,
        'lifecycleDriver':
            'typed lifecycle + native minimize/restore + production show request; '
            'guarded hidden runner, no tray click or focus validation',
      }),
    );
    deadline.cancel();
    exit(code);
  }
}
