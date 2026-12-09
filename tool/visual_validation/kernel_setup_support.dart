import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline rendering of the production setup panel with both plugin capabilities.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_panel.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _assertions = <String, bool>{};
final _errors = <String>[];
final _captures = <String>[];
final _geometry = <String, List<double>>{};
late Directory _output;
late KernelSetupService _service;
final _tasks = TaskCenter();
var _scale = 1.0;

class _Backend implements KernelSetupBackend {
  bool supports760 = false;
  final completed = <KernelSetupStep>{
    KernelSetupStep.kernelInstall,
    KernelSetupStep.kernelEnable,
    KernelSetupStep.cloudInstall,
  };
  final calls = <KernelSetupStep>[];
  final enableStarted = Completer<void>();
  final enableReady = Completer<void>();

  @override
  Future<KernelSetupSnapshot> inspect() async => KernelSetupSnapshot(
    kernelInstalled: completed.contains(KernelSetupStep.kernelInstall),
    kernelEnabled: completed.contains(KernelSetupStep.kernelEnable),
    cloudInstalled: completed.contains(KernelSetupStep.cloudInstall),
    cloudEnabled: completed.contains(KernelSetupStep.cloudEnable),
    steam760Selected: completed.contains(KernelSetupStep.steam760),
    supportsSteam760: supports760,
    kernelVersion: 'v1.0.35',
    cloudVersion: 'v2.6.14',
  );

  @override
  Future<void> perform(KernelSetupStep step, {TaskContext? context}) async {
    calls.add(step);
    if (step == KernelSetupStep.cloudEnable && !enableReady.isCompleted) {
      enableStarted.complete();
      await enableReady.future;
    }
    completed.add(step);
  }
}

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineClient();
}

class _OfflineClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter || invocation.memberName == #close) return null;
    throw StateError('Setup fixture must remain offline');
  }
}

class _StatusCloud extends CloudService {
  _StatusCloud({required super.paths, required super.settings})
    : super(configDirectory: paths.file('cloud-fixture'));

  void finishRead() {
    status = const CloudStatus(
      enabled: true,
      pluginInstalled: true,
      configured: true,
      syncPath: '',
      provider: 'folder',
    );
    notifyListeners();
  }
}

class _StatusServices extends AppServices {
  _StatusServices(super.paths)
    : super(
        libraryProcessSnapshotReader: () async => [],
        libraryProcessRunner: (executable, arguments) async =>
            throw StateError('Setup fixture must not start processes'),
      ) {
    super.cloud.dispose();
  }

  @override
  _StatusCloud get cloud => _cloud;
  late final _cloud = _StatusCloud(paths: paths, settings: settings);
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

Element _row(KernelSetupStep step) => _elements().singleWhere(
  (element) => element.widget.key == ValueKey('kernel-setup-${step.name}'),
);

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle([int milliseconds = 450]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
    await File(p.join(_output.path, '$name.png')).writeAsBytes(
      bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      flush: true,
    );
    _captures.add('$name.png');
  } finally {
    image.dispose();
  }
}

Widget _app({AppServices? services}) => TestApp(
  theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(_scale)),
    child: flapp.StatusManager(child: child!),
  ),
  home: services != null
      ? SettingsPage(services: services, onOpenPage: (_) {})
      : Builder(
          builder: (context) => ui.Surface(
            color: ui.SurfaceLevel.page.colorOf(Theme.of(context).colorScheme),
            child: flapp.SideSheetScaffold(
              title: context.l10n.setupTitle,
              body: ListView(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  flapp.SideSheetScaffold.headerHeight + 16,
                  16,
                  24,
                ),
                children: [
                  KernelSetupPanel(
                    service: _service,
                    tasks: _tasks,
                    steamAvailable: true,
                    steamProcess: SteamProcessActions(
                      isRunning: () async => false,
                      start: () async {},
                      stop: () async {},
                      restart: () async {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
);

Element _settingRow(String title) => _elements().singleWhere((element) {
  final widget = element.widget;
  return widget is ui.DecorationListItem &&
      widget.title is Text &&
      (widget.title as Text).data == title;
});

String _settingSubtitle(String title) =>
    ((_settingRow(title).widget as ui.DecorationListItem).subtitle! as Text)
        .data!;

Future<void> _checkSettings({required bool narrow}) async {
  final prefix = narrow ? 'settings-narrow' : 'settings-wide';
  final paths = AppPaths(p.join(_output.path, 'fixture', prefix));
  await paths.initialize();
  final services = _StatusServices(paths);
  try {
    final steam = Directory(paths.file('Steam'));
    await steam.create();
    await services.settings.set('steamPath', steam.path);
    await File(p.join(steam.path, 'OpenSteamTool.dll'))
        .writeAsString('fixture');
    await File(p.join(steam.path, 'dwmapi.dll')).writeAsString('fixture');
    _scale = narrow ? 1.5 : 1;
    await windowManager.setSize(
      narrow ? const Size(760, 700) : const Size(1280, 1000),
    );
    runApp(
      RepaintBoundary(
        key: _captureKey,
        child: _app(services: services),
      ),
    );
    await _settle();
    final texts = localizationsFor('zh');
    final titles = [texts.openSteamtoolCore, texts.cloudRedirectPlugin];
    await Scrollable.ensureVisible(_settingRow(titles.last), alignment: 0.6);
    await _settle();
    final page = _elements().singleWhere(
      (element) => element.widget is SettingsPage,
    );
    final before = {
      for (final title in titles) title: _rect(_settingRow(title)),
    };
    _require(
      _settingSubtitle(titles.first) == texts.notInstalled,
      '$prefix-core-awaits-initial-detection',
    );
    _require(
      _settingSubtitle(titles.last) == texts.disabled,
      '$prefix-plugin-awaits-initial-detection',
    );
    await _capture(
      narrow ? '09-settings-narrow-before' : '07-settings-wide-before',
    );

    await services.kernel.refreshInstallation();
    services.cloud.finishRead();
    await _settle();
    _require(
      _settingSubtitle(titles.first) == texts.unknownVersion,
      '$prefix-core-updates-after-detection',
    );
    _require(
      _settingSubtitle(titles.last) == 'folder',
      '$prefix-plugin-updates-after-detection',
    );
    _require(
      identical(
        page,
        _elements().singleWhere((element) => element.widget is SettingsPage),
      ),
      '$prefix-retains-open-page',
    );
    final viewport =
        _captureKey.currentContext!.findRenderObject()! as RenderBox;
    for (final (index, title) in titles.indexed) {
      final rect = _rect(_settingRow(title));
      _require(rect == before[title], '$prefix-row-$index-geometry-stable');
      _require(
        rect.top >= flapp.pageContentTopInset &&
            rect.bottom <= viewport.size.height,
        '$prefix-row-$index-within-content',
      );
      _geometry['$prefix-row-$index'] = [
        rect.left,
        rect.top,
        rect.width,
        rect.height,
      ];
    }
    await _capture(
      narrow ? '10-settings-narrow-after' : '08-settings-wide-after',
    );
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    await services.cloud.shutdown();
    await services.applicationLog.close();
    services.dispose();
  }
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
  final priorOverrides = HttpOverrides.current;
  HttpOverrides.global = _Offline();
  final deadline = Timer(const Duration(seconds: 35), () => exit(124));
  final backend = _Backend();
  _service = KernelSetupService.withBackend(backend);
  var code = 0;
  try {
    await _service.refresh();
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(560, 720),
        minimumSize: Size(400, 500),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle();
    final before = {
      for (final step in KernelSetupStep.values) step: _rect(_row(step)),
    };
    final texts = localizationsFor('zh');
    _require(
      (_row(KernelSetupStep.steam760).widget as ui.DecorationListItem).subtitle
              is Text &&
          _elements(_row(KernelSetupStep.steam760)).any(
            (element) =>
                element.widget is Text &&
                (element.widget as Text).data == texts.setupSteam760Skipped,
          ),
      'unsupported-760-explains-skip',
    );
    _require(
      !_elements(_row(KernelSetupStep.steam760)).any(
        (element) =>
            element.widget is ui.TonalButton ||
            element.widget is ui.SelectionCheck,
      ),
      'unsupported-760-has-no-action-or-success-check',
    );
    await _capture('01-unsupported-ready');
    final operation = _service.runAll();
    await backend.enableStarted.future;
    await _settle();
    _require(
      _service.activeStep == KernelSetupStep.cloudEnable,
      'setup-continues-to-enable-cloud',
    );
    await _capture('02-unsupported-enabling');
    backend.enableReady.complete();
    await operation;
    await _settle(80);
    await _capture('03-completion-progress-animation');
    await _settle();
    _require(
      _service.complete &&
          _service.completedCount == 4 &&
          _service.stepCount == 4,
      'unsupported-setup-completes-four-steps',
    );
    _require(
      !backend.calls.contains(KernelSetupStep.steam760),
      'unsupported-setup-never-configures-760',
    );
    for (final step in KernelSetupStep.values) {
      _require(
        _rect(_row(step)) == before[step],
        '${step.name}-geometry-stable',
      );
    }
    await _capture('04-unsupported-complete');
    backend.supports760 = true;
    await _service.runStep(KernelSetupStep.steam760);
    await _settle();
    _require(
      _service.complete && _service.stepCount == 5,
      'supported-setup-completes-five-steps',
    );
    await _capture('05-supported-complete');
    backend.supports760 = false;
    backend.completed.remove(KernelSetupStep.steam760);
    await _service.refresh();
    _scale = 1.5;
    await windowManager.setSize(const Size(480, 900));
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await _settle();
    await _capture('06-unsupported-large-text');
    await _checkSettings(narrow: false);
    await _checkSettings(narrow: true);
    _require(_errors.isEmpty, 'no-render-errors');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    if (!backend.enableReady.isCompleted) backend.enableReady.complete();
    runApp(const SizedBox.shrink());
    await _settle(50);
    _service.dispose();
    _tasks.dispose();
    HttpOverrides.global = priorOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'geometry': _geometry,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
