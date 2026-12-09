import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline production Steam update controls with held file commits.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

const _checkKey = 'disable-steam-update-check';
const _forcedKey = 'disable-steam-forced-update';
const _originalConfig =
    '# Isolated Steam update fixture\nFixtureSetting=keep\n';

final _captureKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, List<double>>{};
final _states = <String, Object?>{};
final _actions = <Future<void>>[];
late Directory _output;
Completer<void>? _ioGate;
Future<void>? _holdingFile;
var _networkAttempts = 0;
var _processAttempts = 0;
var _stoppedChecks = 0;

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

Future<ProcessResult> _processBoundary(
  String executable,
  List<String> arguments,
) async {
  if (executable == 'tasklist.exe') {
    _stoppedChecks++;
    return ProcessResult(0, 0, '', '');
  }
  _processAttempts++;
  throw StateError('Unexpected external process: $executable');
}

class _FixtureLibrary extends LibraryService {
  _FixtureLibrary(AppPaths paths, SettingsStore settings)
    : super(
        paths: paths,
        settings: settings,
        processSnapshotReader: () async => [],
        processRunner: _processBoundary,
      );

  bool failNextCommit = false;
  var failedCommits = 0;
  final patches = <Map<String, Object?>>[];

  @override
  Future<SteamUpdateControlSettings> persistSteamUpdateControl(
    String root, {
    bool? disableUpdateCheck,
    bool? disableForcedUpdate,
  }) async {
    patches.add({
      'root': root,
      'disableUpdateCheck': ?disableUpdateCheck,
      'disableForcedUpdate': ?disableForcedUpdate,
    });
    if (failNextCommit) {
      failNextCommit = false;
      failedCommits++;
      throw const FileSystemException('Fixture Steam.cfg write failed');
    }
    return super.persistSteamUpdateControl(
      root,
      disableUpdateCheck: disableUpdateCheck,
      disableForcedUpdate: disableForcedUpdate,
    );
  }
}

class _FixtureServices extends AppServices {
  _FixtureServices(super.paths) {
    super.preferences.dispose();
    super.library.dispose();
  }

  @override
  _FixtureLibrary get library => _library;
  late final _library = _FixtureLibrary(paths, settings);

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

Future<void> _waitFor(bool Function() condition, String name) async {
  final elapsed = Stopwatch()..start();
  while (!condition() && elapsed.elapsed < const Duration(seconds: 5)) {
    await _settle(20);
  }
  _require(condition(), name);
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

Widget _app(_FixtureServices services) => TestApp(
  theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  scrollBehavior: const ui.BaseScrollBehavior(),
  builder: (_, child) => ValueListenableBuilder<double>(
    valueListenable: _textScale,
    child: child,
    builder: (context, scale, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: flapp.StatusManager(
        topOffset: appui.windowHeaderHeight + ui.pageToolbarHeight,
        child: child!,
      ),
    ),
  ),
  home: TestPage(
    child: Column(
      children: [
        const appui.WindowHeader(),
        Expanded(child: SteamFilesPage(services: services)),
      ],
    ),
  ),
);

void _holdFile(File file) {
  _ioGate = Completer<void>();
  _holdingFile = ResourceCoordinator.shared.run([
    ResourceAccess.write(ResourceScope.file(file.path)),
  ], () => _ioGate!.future);
}

Future<void> _releaseFile() async {
  final gate = _ioGate;
  if (gate != null && !gate.isCompleted) gate.complete();
  await _holdingFile;
  _holdingFile = null;
}

void _change(String key, bool value) {
  final callback = _switch(key).onChanged;
  _require(callback != null, '$key-remains-interactive-before-choice-$value');
  _actions.add((callback as dynamic)(value) as Future<void>);
}

Future<void> _switchIntermediate(String key, Rect before, bool value) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 2)) {
    await _nextFrame();
    final parts = _switchParts(key);
    final rtl = Directionality.of(_switchElement(key)) == TextDirection.rtl;
    final targetX = value != rtl
        ? parts.track.right - parts.track.height / 2
        : parts.track.left + parts.track.height / 2;
    final between =
        (parts.thumb.center.dx - before.center.dx) *
            (parts.thumb.center.dx - targetX) <
        0;
    if (!between || parts.thumb.width <= before.width + .5) continue;
    _geometry['steam-update-switch-intermediate'] = [
      parts.thumb.left,
      parts.thumb.top,
      parts.thumb.width,
      parts.thumb.height,
    ];
    _require(
      true,
      'production-switch-animation-starts-while-file-write-is-held',
    );
    return;
  }
  _require(
    false,
    'production-switch-animation-starts-while-file-write-is-held',
  );
}

void _checkNoPageLoading(String phase) {
  final scaffold = _elements()
      .map((element) => element.widget)
      .whereType<flapp.AppScaffold>()
      .single;
  _require(!scaffold.isLoading, '$phase-does-not-start-page-loading');
  _require(
    !_elements().any(
      (element) =>
          element.widget is ui.LinearProgressIndicator ||
          element.widget is ui.ActivityIndicator,
    ),
    '$phase-has-no-extra-loading-indicators',
  );
}

void _record(String phase, _FixtureServices services) {
  final controller = services.library.steamUpdateControl;
  final check = controller.disableUpdateCheck;
  final forced = controller.disableForcedUpdate;
  _states[phase] = {
    'disableUpdateCheck': {
      'target': check.value,
      'confirmed': check.confirmed,
      'phase': check.phase.name,
      'error': check.error?.toString(),
    },
    'disableForcedUpdate': {
      'target': forced.value,
      'confirmed': forced.confirmed,
      'phase': forced.phase.name,
      'error': forced.error?.toString(),
    },
    'checkSwitch': _switch(_checkKey).value,
    'forcedSwitch': _switch(_forcedKey).value,
    'persistenceAttempts': services.library.patches.length,
    'failedCommits': services.library.failedCommits,
  };
}

Future<void> _showControls() async {
  await Scrollable.ensureVisible(
    _keyed(_forcedKey),
    alignment: .85,
    duration: Duration.zero,
  );
  await _settle();
}

Future<void> _runScenario(_FixtureServices services, File config) async {
  final controller = services.library.steamUpdateControl;
  _require(
    _switch(_checkKey).value &&
        _switch(_forcedKey).value &&
        controller.disableUpdateCheck.confirmed == false &&
        controller.disableForcedUpdate.confirmed == false,
    'production-page-starts-with-both-confirmed-update-settings-allowed',
  );
  await _showControls();
  final firstState = (_switchElement(_checkKey) as StatefulElement).state;
  final before = _switchParts(_checkKey).thumb;
  final rowTop = _rect(_keyed(_checkKey)).top;
  _holdFile(config);
  services.library.failNextCommit = true;
  _change(_checkKey, false);
  _change(_forcedKey, false);
  await _switchIntermediate(_checkKey, before, false);
  _require(
    !(_ioGate?.isCompleted ?? true) &&
        controller.disableUpdateCheck.isPending &&
        controller.disableForcedUpdate.isPending,
    'actual-Steam-cfg-lock-holds-both-accepted-commits',
  );
  _require(
    !_switch(_checkKey).value &&
        !_switch(_forcedKey).value &&
        controller.disableUpdateCheck.confirmed == false &&
        controller.disableForcedUpdate.confirmed == false &&
        await config.readAsString() == _originalConfig,
    'targets-change-before-confirmed-values-or-Steam-cfg',
  );
  _require(
    _switch(_checkKey).onChanged != null &&
        _switch(_forcedKey).onChanged != null &&
        services.library.patches.isEmpty,
    'independent-update-switch-accepts-intent-before-any-file-commit',
  );
  _require(
    identical(
          (_switchElement(_checkKey) as StatefulElement).state,
          firstState,
        ) &&
        (_rect(_keyed(_checkKey)).top - rowTop).abs() < .5,
    'pending-save-keeps-the-switch-state-and-row-position',
  );
  _checkNoPageLoading('pending-save');
  _record('two-targets-pending', services);
  await _capture('01-steam-update-targets-intermediate-1280.png');
  await _releaseFile();
  await Future.wait(_actions);
  _actions.clear();
  await _settle();
  final saved = await services.library.readSteamUpdateControl();
  _require(
    _switch(_checkKey).value &&
        !_switch(_forcedKey).value &&
        !saved.disableUpdateCheck &&
        saved.disableForcedUpdate,
    'one-failed-setting-rolls-back-while-the-other-choice-is-saved',
  );
  _require(
    controller.disableUpdateCheck.error is FileSystemException &&
        controller.disableForcedUpdate.error == null &&
        services.library.failedCommits == 1,
    'business-controller-retains-only-the-failed-setting-error',
  );
  _require(
    _elements().any(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data ==
              localizationsFor('zh').fileOperationFailedHint,
    ),
    'failed-save-displays-production-error-feedback',
  );
  _require(
    (await config.readAsString()).contains('FixtureSetting=keep'),
    'successful-commit-preserves-unrelated-Steam-cfg-values',
  );
  _checkNoPageLoading('failed-save');
  _record('first-failed-second-confirmed', services);
  await _capture('02-steam-update-failure-and-independent-save-1280.png');

  _holdFile(config);
  services.library.failNextCommit = true;
  _change(_checkKey, false);
  _change(_checkKey, true);
  await _waitFor(
    () =>
        controller.disableUpdateCheck.isPending &&
        controller.disableUpdateCheck.value == false,
    'later-choice-becomes-the-target-while-earlier-retry-is-still-pending',
  );
  _require(
    controller.disableForcedUpdate.confirmed == true,
    'retry-keeps-the-other-setting-confirmed',
  );
  await _releaseFile();
  await Future.wait(_actions);
  _actions.clear();
  await _settle();
  final latest = await services.library.readSteamUpdateControl();
  _require(
    !latest.disableUpdateCheck &&
        latest.disableForcedUpdate &&
        controller.disableUpdateCheck.value == false &&
        controller.disableUpdateCheck.confirmed == false &&
        controller.disableUpdateCheck.error == null &&
        !controller.disableUpdateCheck.isPending &&
        services.library.failedCommits == 2 &&
        services.library.patches.length == 4,
    'earlier-retry-failure-does-not-drop-the-later-accepted-choice',
  );
  _textScale.value = 1.25;
  await windowManager.setSize(const Size(760, 700));
  await _settle();
  await _showControls();
  _require(
    _switch(_checkKey).value && !_switch(_forcedKey).value,
    'narrow-window-retains-final-confirmed-setting-values',
  );
  _checkNoPageLoading('latest-choice-confirmed');
  _record('latest-choice-confirmed', services);
  await _capture('03-steam-update-latest-choice-confirmed-760.png');
  _require(_errors.isEmpty, 'production-page-has-no-rendering-errors');
  _require(
    _networkAttempts == 0 && _processAttempts == 0,
    'scenario-uses-no-real-network-Steam-or-external-commands',
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await _output.create(recursive: true);
  FlutterError.onError = (details) => _errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  final previousOverrides = HttpOverrides.current;
  HttpOverrides.global = _OfflineOverrides();
  final deadline = Timer(const Duration(seconds: 30), () => exit(124));
  _FixtureServices? services;
  String? finalConfig;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    final fixture = services = _FixtureServices(paths);
    final steam = Directory(p.join(_output.path, 'fixture', 'Steam'));
    await steam.create(recursive: true);
    await File(p.join(steam.path, 'steam.exe')).writeAsBytes([77, 90]);
    final config = File(p.join(steam.path, 'Steam.cfg'));
    await config.writeAsString(_originalConfig);
    await fixture.settings.set('steamPath', steam.path);
    await fixture.settings.set('language', 'zh');
    await fixture.library.readSteamUpdateControl();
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
    runApp(RepaintBoundary(key: _captureKey, child: _app(fixture)));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle();
    await _runScenario(fixture, config);
    finalConfig = await config.readAsString();
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    await _releaseFile();
    await Future.wait(_actions);
    runApp(const SizedBox.shrink());
    await _settle(50);
    try {
      await services?.shutdown();
    } catch (error, stack) {
      _errors.add('Shutdown: $error\n$stack');
    }
    final patches = services?.library.patches ?? const <Map<String, Object?>>[];
    services?.dispose();
    _textScale.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'states': _states,
        'geometry': _geometry,
        'commitPatches': patches,
        'finalSteamConfig': finalConfig,
        'stubbedStoppedChecks': _stoppedChecks,
        'networkAttempts': _networkAttempts,
        'processAttempts': _processAttempts,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
        'driver': 'production SteamFilesPage and update controller; actual Steam.cfg resource gate',
        'failureBoundary': 'one-shot FileSystemException before persistence; successful commits use production file writes',
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
