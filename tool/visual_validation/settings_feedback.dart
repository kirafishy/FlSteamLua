import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;

// Offline Windows rendering of shared setting intents and production appearance.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/dashboard_page.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/app/theme_settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:fl_steam_lua/features/preferences/preferences_page.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

final _captureKey = GlobalKey();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, List<double>>{};
var _networkAttempts = 0;
var _processAttempts = 0;
late Directory _output;

class _ScenarioBinding extends WidgetsFlutterBinding {
  void resume() => handleAppLifecycleStateChanged(AppLifecycleState.resumed);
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

class _ControlledSettings extends SettingsStore {
  _ControlledSettings(super.paths);

  Completer<void>? gate;
  String? failNextKey;
  final writes = <String>[];

  @override
  Future<void> set(String key, Object? value) async {
    writes.add(key);
    final pending = gate;
    final fails = failNextKey == key;
    if (fails) failNextKey = null;
    await pending?.future;
    if (fails) {
      throw const FileSystemException('Fixture preference write failed');
    }
    await super.set(key, value);
  }

  void release() {
    final pending = gate;
    if (pending != null && !pending.isCompleted) pending.complete();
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
    super.settings.dispose();
    super.cloud.dispose();
    super.preferences.dispose();
  }

  @override
  _ControlledSettings get settings => _settings;
  late final _settings = _ControlledSettings(paths);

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

Element _ofType<T extends Widget>() =>
    _elements().singleWhere((element) => element.widget is T);

Element _keyed(String key) =>
    _elements().singleWhere((element) => element.widget.key == ValueKey(key));

Element _switchElement(String key) =>
    _elements(_keyed(key))
        .singleWhere((element) => element.widget is ui.Switch);

ui.Switch _switch(String key) => _switchElement(key).widget as ui.Switch;

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

({Rect track, Rect thumb}) _switchParts(String key) {
  final stack =
      _elements(_switchElement(key))
              .firstWhere((element) => element.widget is Stack)
              .findRenderObject()!
          as RenderStack;
  final track = stack.firstChild!;
  final thumb = stack.childAfter(track)!;
  return (
    track: track.localToGlobal(Offset.zero) & track.size,
    thumb: thumb.localToGlobal(Offset.zero) & thumb.size,
  );
}

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _nextFrame() async {
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _settle([int milliseconds = 500]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  await _nextFrame();
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final png = (await image.toByteData(format: graphics.ImageByteFormat.png))!;
    await File(p.join(_output.path, name)).writeAsBytes(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      flush: true,
    );
    _captures.add(name);
  } finally {
    image.dispose();
  }
}

Future<void> _viewport(
  _FixtureServices services,
  Size size,
  double scale,
) async {
  await services.settings.set('textScaleEnabled', scale != 1);
  await services.settings.set('textScale', scale);
  await windowManager.setSize(size);
  await _settle();
}

Future<void> _switchIntermediate(String key, Rect before) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 2)) {
    await _nextFrame();
    final parts = _switchParts(key);
    final targetX = parts.track.left + parts.track.height / 2;
    final between =
        (parts.thumb.center.dx - before.center.dx) *
            (parts.thumb.center.dx - targetX) <
        0;
    if (!between || parts.thumb.width <= before.width + .5) continue;
    _geometry['preference-switch-intermediate'] = [
      parts.thumb.left,
      parts.thumb.top,
      parts.thumb.width,
      parts.thumb.height,
    ];
    _require(true, 'preference-switch-production-animation-started-before-IO');
    return;
  }
  _require(false, 'preference-switch-production-animation-started-before-IO');
}

void _checkPreferenceTargets(_FixtureServices services) {
  final controller = services.preferences;
  _require(
    !services.settings.gate!.isCompleted,
    'preference-write-gate-is-pending',
  );
  _require(
    !_switch('auto-library-refresh').value &&
        !_switch('auto-update-check').value,
    'two-independent-preference-targets-are-visible',
  );
  _require(
    controller.autoRefresh &&
        controller.autoUpdateCheck &&
        controller.autoRefreshSetting.confirmed &&
        controller.autoUpdateSetting.confirmed,
    'both-confirmed-preferences-remain-unchanged-before-write',
  );
  _require(
    _switch('auto-key-cache-update').onChanged != null &&
        _switch('auto-library-refresh').onChanged != null,
    'unrelated-and-current-preference-controls-remain-interactive',
  );
  final scaffold = _elements(_ofType<PreferencesPage>())
      .map((element) => element.widget)
      .whereType<flapp.AppScaffold>()
      .single;
  _require(!scaffold.isLoading, 'preference-save-does-not-start-page-loading');
}

Future<void> _preferencesScenario(_FixtureServices services) async {
  final settingsElement = _ofType<SettingsPage>();
  _require(
    !_elements(settingsElement).any(
      (element) => element.widget.key == const ValueKey('general-settings'),
    ),
    'settings-does-not-expose-a-general-settings-entry',
  );
  final settingsPage = settingsElement.widget as SettingsPage;
  settingsPage.onOpenPage(
    PreferencesPage(
      controller: services.preferences,
      settings: services.settings,
    ),
  );
  await _settle();
  const firstKey = 'auto-library-refresh';
  final firstState = (_switchElement(firstKey) as StatefulElement).state;
  final before = _switchParts(firstKey).thumb;
  final topBefore = _rect(_keyed(firstKey)).top;
  services.settings.gate = Completer<void>();
  services.settings.failNextKey = 'autoLibraryRefresh';
  final first = (_switch(firstKey).onChanged as dynamic)(false) as Future<void>;
  final second = (_switch('auto-update-check').onChanged as dynamic)(
    false,
  ) as Future<void>;
  await _switchIntermediate(firstKey, before);
  _checkPreferenceTargets(services);
  _require(
    identical(
          (_switchElement(firstKey) as StatefulElement).state,
          firstState,
        ) &&
        (_rect(_keyed(firstKey)).top - topBefore).abs() < .5,
    'preference-intents-retain-switch-state-and-row-position',
  );
  await _capture('01-preferences-targets-intermediate-1280.png');
  await _settle();
  _checkPreferenceTargets(services);
  services.settings.release();
  await Future.wait([first, second]);
  await _settle();
  _require(
    _switch(firstKey).value &&
        !_switch('auto-update-check').value &&
        services.preferences.autoRefresh &&
        !services.preferences.autoUpdateCheck,
    'failure-restores-only-its-setting-and-keeps-the-other-success',
  );
  _require(
    services.preferences.autoRefreshSetting.error is FileSystemException &&
        services.preferences.autoUpdateSetting.error == null,
    'controller-retains-the-specific-setting-error',
  );
  _require(
    _elements().any(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data ==
              localizationsFor('zh').fileOperationFailedHint,
    ),
    'preference-failure-uses-production-error-feedback',
  );
  await _capture('02-preferences-failure-and-success-1280.png');
  await _viewport(services, const Size(760, 700), 1.5);
  _require(
    MediaQuery.textScalerOf(_ofType<PreferencesPage>()).scale(10) == 15 &&
        _switch(firstKey).value &&
        !_switch('auto-update-check').value,
    'narrow-large-text-keeps-confirmed-setting-values',
  );
  await _capture('03-preferences-large-text-760.png');
  final page = _ofType<PreferencesPage>();
  final scroll = _elements(page).firstWhere(
    (element) => element is StatefulElement && element.state is ScrollableState,
  ) as StatefulElement;
  final position = (scroll.state as ScrollableState).position;
  position.jumpTo(position.maxScrollExtent);
  await _settle(50);
  final tray = _keyed('tray-switch');
  await Scrollable.ensureVisible(tray, alignment: .2);
  await _settle(50);
  final pageBounds = _rect(page);
  final trayBounds = _rect(tray);
  _require(
    pageBounds.contains(trayBounds.topLeft) &&
        pageBounds.contains(trayBounds.bottomRight) &&
        _switch('tray-switch').onChanged != null,
    'tray-preference-is-fully-visible-and-interactive-in-narrow-large-text',
  );
  await _capture('09-tray-preference-large-text-760.png');
  Navigator.of(_ofType<PreferencesPage>()).pop();
  await _viewport(services, const Size(1280, 960), 1);
}

Future<void> _waitForFeedbackToClear(String text) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 7) &&
      _elements().any(
        (element) =>
            element.widget is Text && (element.widget as Text).data == text,
      )) {
    await _settle(100);
  }
  _require(
    !_elements().any(
      (element) =>
          element.widget is Text && (element.widget as Text).data == text,
    ),
    'previous-error-feedback-cleared-before-appearance-captures',
  );
}

flapp.MiniScreen _livePreview() =>
    _elements(_keyed('theme-preview'))
        .map((element) => element.widget)
        .whereType<flapp.MiniScreen>()
        .single;

Future<void> _revealGlassChoices() async {
  final page = _ofType<ThemeSettingsPage>();
  final scroll = _elements(page).firstWhere(
    (element) => element is StatefulElement && element.state is ScrollableState,
  ) as StatefulElement;
  final position = (scroll.state as ScrollableState).position;
  while (!_elements(page).any(
    (element) => element.widget.key == const ValueKey('liquid-glass-none'),
  )) {
    _require(
      position.pixels < position.maxScrollExtent,
      'glass-choices-reachable',
    );
    position.jumpTo((position.pixels + 400).clamp(0, position.maxScrollExtent));
    await _settle(50);
  }
  await Scrollable.ensureVisible(_keyed('liquid-glass-none'), alignment: .15);
  await _settle();
}

Future<void> _appearanceScenario(_FixtureServices services) async {
  await _waitForFeedbackToClear(localizationsFor('zh').fileOperationFailedHint);
  final settingsPage = _ofType<SettingsPage>().widget as SettingsPage;
  settingsPage.onOpenPage(ThemeSettingsPage(settings: services.settings));
  await _settle();
  final appearance = services.settingsController;
  services.settings.gate = Completer<void>();
  (_keyed('theme-mode-dark').widget as ui.DecorationListItem).onPressed!();
  await _settle();
  _require(
    !services.settings.gate!.isCompleted &&
        appearance.theme.value == 'dark' &&
        appearance.theme.confirmed == 'light' &&
        services.settings.theme == 'light',
    'appearance-target-is-dark-while-storage-remains-light',
  );
  _require(
    Theme.of(_ofType<ThemeSettingsPage>()).brightness == Brightness.dark &&
        _livePreview().colorScheme.brightness == Brightness.dark &&
        (_keyed('theme-mode-dark').widget as ui.DecorationListItem)
                .isSelected ==
            true,
    'production-root-page-and-preview-all-show-the-target-theme',
  );
  await _capture('04-theme-dark-target-before-confirmation-1280.png');

  final animation = appearance.tabAnimation.set('slide');
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 2)) {
    await _nextFrame();
    final preview = _livePreview();
    if (preview.previous == null ||
        preview.progress <= 0 ||
        preview.progress >= 1) {
      continue;
    }
    _require(
      preview.tabAnimation == flapp.MiniTabAnimation.slide &&
          !services.settings.gate!.isCompleted &&
          appearance.tabAnimation.confirmed == 'fade' &&
          services.settings.tabAnimation == 'fade',
      'production-preview-animates-target-style-before-confirmed-storage',
    );
    _geometry['appearance-preview-intermediate-progress'] = [preview.progress];
    final bounds = _rect(_keyed('theme-preview-desktop'));
    _geometry['appearance-preview'] = [
      bounds.left,
      bounds.top,
      bounds.width,
      bounds.height,
    ];
    break;
  }
  _require(
    _assertions['production-preview-animates-target-style-before-confirmed-storage'] ==
        true,
    'appearance-animation-intermediate-frame-was-observed',
  );
  await _capture('05-theme-preview-animation-before-confirmation-1280.png');
  services.settings.release();
  await animation;
  await appearance.flush();
  await _viewport(services, const Size(760, 700), 1.5);
  _require(
    appearance.theme.confirmed == 'dark' &&
        services.settings.theme == 'dark' &&
        appearance.tabAnimation.confirmed == 'slide' &&
        services.settings.tabAnimation == 'slide',
    'appearance-targets-become-confirmed-after-persistence',
  );
  _require(
    Theme.of(_ofType<ThemeSettingsPage>()).brightness == Brightness.dark &&
        MediaQuery.textScalerOf(_ofType<ThemeSettingsPage>()).scale(10) == 15,
    'confirmed-appearance-remains-visible-in-narrow-large-text-window',
  );
  await _capture('06-theme-confirmed-large-text-760.png');

  await _viewport(services, const Size(1280, 960), 1);
  await _revealGlassChoices();
  final standardBefore = _rect(_keyed('liquid-glass-standard'));
  services.settings.gate = Completer<void>();
  (_keyed('liquid-glass-standard').widget as ui.DecorationListItem)
      .onPressed!();
  await _settle();
  _require(
    appearance.liquidGlass.value == 'standard' &&
        appearance.liquidGlass.confirmed == 'none' &&
        services.settings.liquidGlass == 'none' &&
        !services.settings.gate!.isCompleted,
    'standard-selection-shows-before-persistence',
  );
  _require(
    ui.LiquidGlassScope.of(_ofType<ThemeSettingsPage>()) &&
        ui.LiquidGlassScope.qualityOf(_ofType<ThemeSettingsPage>()) ==
            ui.LiquidGlassQuality.standard &&
        (_keyed('liquid-glass-standard').widget as ui.DecorationListItem)
                .isSelected ==
            true,
    'production-root-uses-standard-quality',
  );
  _require(
    _rect(_keyed('liquid-glass-standard')) == standardBefore,
    'standard-selection-retains-row-geometry',
  );
  await _capture('07-standard-glass-pending-1280.png');
  services.settings.release();
  await appearance.flush();
  final saved = SettingsStore(services.paths);
  await saved.load();
  _require(
    saved.liquidGlass == 'standard' &&
        appearance.liquidGlass.confirmed == 'standard',
    'standard-selection-persists-and-reloads',
  );
  saved.dispose();
  await _viewport(services, const Size(760, 700), 1.5);
  await _revealGlassChoices();
  _require(
    ui.LiquidGlassScope.qualityOf(_ofType<ThemeSettingsPage>()) ==
            ui.LiquidGlassQuality.standard &&
        (_keyed('liquid-glass-standard').widget as ui.DecorationListItem)
                .isSelected ==
            true,
    'standard-selection-remains-in-narrow-large-text-window',
  );
  await _capture('08-standard-glass-confirmed-large-text-760.png');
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
  final deadline = Timer(const Duration(seconds: 35), () => exit(124));
  _FixtureServices? services;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    final fixture = services = _FixtureServices(paths);
    for (final entry in <String, Object>{
      'quickStartDismissed': true,
      'rememberLastTab': true,
      'lastTab': 'settings',
      'autoLibraryRefresh': true,
      'autoCheckUpdates': true,
      'autoCheckKernelUpdate': false,
      'autoCheckCloudPluginUpdate': false,
      'autoUpdateKeyCache': false,
      'themeFollowSystem': false,
      'theme': 'light',
      'tabAnimation': 'fade',
      'language': 'zh',
      'liquidGlass': 'none',
      'sidebarExpanded': false,
    }.entries) {
      await fixture.settings.set(entry.key, entry.value);
    }
    fixture.settings.writes.clear();
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 960),
        minimumSize: Size(600, 500),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    binding.resume();
    final startupGate = Completer<void>();
    runApp(
      ProviderScope(
        overrides: [appServicesProvider.overrideWithValue(fixture)],
        child: RepaintBoundary(
          key: _captureKey,
          child: FlSteamLuaApp(startupInitialization: () => startupGate.future),
        ),
      ),
    );
    await binding.waitUntilFirstFrameRasterized;
    await _settle();
    _require(
      _elements().any((element) => element.widget is ui.NavigationSidebar),
      'main-shell-visible-before-startup-finishes',
    );
    _require(
      !_elements().any((element) {
        final widget = element.widget;
        return widget is Text &&
            widget.data ==
                localizationsFor(fixture.settings.language).appStarting;
      }),
      'no-full-screen-startup-loading-gate',
    );
    final tasks = List.generate(
      12,
      (index) => fixture.tasks.begin('Fixture task $index'),
    );
    try {
      await _settle(50);
      final footer = _elements().singleWhere((element) {
        final widget = element.widget;
        return widget is flapp.SidebarFooterButton &&
            widget.label == localizationsFor('zh').tasks;
      });
      final badge = _elements(footer).firstWhere((element) {
        final widget = element.widget;
        return widget is Text && widget.data == '12';
      });
      final badgeBounds = _rect(badge);
      final iconBounds = _rect(
        _elements(footer)
            .singleWhere((element) => element.widget is ui.GlyphIcon),
      );
      final sidebarBounds = _rect(_ofType<ui.NavigationSidebar>());
      _require(
        sidebarBounds.contains(badgeBounds.topLeft) &&
            sidebarBounds.contains(badgeBounds.bottomRight) &&
            badgeBounds.center.dx > iconBounds.center.dx &&
            badgeBounds.center.dy < iconBounds.center.dy,
        'compact-task-badge-remains-at-icon-top-right-inside-sidebar',
      );
      _geometry['compact-task-badge'] = [
        badgeBounds.left,
        badgeBounds.top,
        badgeBounds.width,
        badgeBounds.height,
      ];
      await _capture('00-main-shell-while-startup-pending-1280.png');
    } finally {
      for (final task in tasks) {
        fixture.tasks.complete(task);
      }
      fixture.tasks.clearCompleted();
    }
    final sidebar =
        _ofType<ui.NavigationSidebar>().widget as ui.NavigationSidebar;
    final dashboardIndex = sidebar.destinations.indexWhere(
      (destination) => destination.label == localizationsFor('zh').dashboard,
    );
    sidebar.onSelected(dashboardIndex);
    await _settle();
    _require(
      !startupGate.isCompleted &&
          (_ofType<ui.NavigationSidebar>().widget as ui.NavigationSidebar)
                  .selectedIndex ==
              dashboardIndex &&
          _elements().any((element) => element.widget is DashboardPage),
      'main-shell-navigates-while-startup-is-pending',
    );
    _require(
      _elements().any((element) {
        final widget = element.widget;
        return widget is Text &&
            widget.data == localizationsFor('zh').detectingKernel;
      }),
      'dashboard-keeps-pending-kernel-status',
    );
    await _capture('00-dashboard-while-startup-pending-1280.png');
    _elements()
        .map((element) => element.widget)
        .whereType<flapp.SidebarFooterButton>()
        .singleWhere(
          (button) => button.label == localizationsFor('zh').settings,
        )
        .onTap();
    await _settle();
    _require(
      !startupGate.isCompleted &&
          _elements().any((element) => element.widget is SettingsPage) &&
          _elements()
              .map((element) => element.widget)
              .whereType<flapp.SidebarFooterButton>()
              .singleWhere(
                (button) => button.label == localizationsFor('zh').settings,
              )
              .selected,
      'settings-remains-available-before-startup-finishes',
    );
    startupGate.complete();
    await _settle(50);
    await _preferencesScenario(fixture);
    await _appearanceScenario(fixture);
    _require(_errors.isEmpty, 'production-pages-have-no-rendering-errors');
    _require(
      _networkAttempts == 0 && _processAttempts == 0,
      'no-network-or-process-attempts',
    );
    _require(
      !fixture.initialized && fixture.tasks.tasks.isEmpty,
      'fixture-skips-Steam-and-background-startup',
    );
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    services?.settings.release();
    runApp(const SizedBox.shrink());
    await _settle(50);
    await services?.shutdown();
    final writes = services?.settings.writes.toList() ?? const <String>[];
    services?.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'geometry': _geometry,
        'settingWriteKeys': writes,
        'networkAttempts': _networkAttempts,
        'processAttempts': _processAttempts,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
        'driver': 'production FlSteamLuaApp with held startup initialization, typed page callbacks and held fixture settings writes',
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
