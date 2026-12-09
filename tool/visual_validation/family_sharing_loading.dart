import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline Windows rendering of the production family-sharing loading state.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/family_sharing/family_sharing_controller.dart';
import 'package:fl_steam_lua/features/family_sharing/family_sharing_page.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, List<double>>{};
late Directory _output;
late _FamilyKernel _kernel;
var _networkAttempts = 0;

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _networkAttempts++;
    throw StateError('Family-sharing fixture must remain offline');
  }
}

class _FamilyKernel extends KernelService {
  _FamilyKernel({
    required super.paths,
    required super.settings,
    required super.client,
  });

  var pendingRead = Completer<KernelFamilyShareSettings>();
  Completer<void>? pendingSave;
  var value = KernelFamilyShareSettings();
  var failNextSave = false;
  final writes = <KernelFamilyShareSettings>[];
  var reads = 0;
  late final _familyController = FamilySharingController(
    root: installRoot,
    read: readFamilyShareSettings,
    save: saveFamilyShareSettings,
  );

  @override
  FamilySharingController get familySharing => _familyController;

  @override
  bool get supportsFamilySharing => true;

  @override
  String get installRoot => paths.root;

  @override
  Future<KernelFamilyShareSettings> readFamilyShareSettings() {
    reads++;
    return pendingRead.isCompleted ? Future.value(value) : pendingRead.future;
  }

  @override
  Future<void> saveFamilyShareSettings(KernelFamilyShareSettings next) async {
    writes.add(next);
    final fails = failNextSave;
    failNextSave = false;
    await pendingSave!.future;
    if (fails) {
      throw const FileSystemException('Family settings write failed');
    }
    value = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _familyController.dispose();
    super.dispose();
  }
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

Widget _app() => TestApp(
  theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  scrollBehavior: const ui.BaseScrollBehavior(),
  builder: (context, child) => ValueListenableBuilder<double>(
    valueListenable: _textScale,
    child: child,
    builder: (context, scale, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: flapp.StatusManager(child: child!),
    ),
  ),
  home: TestPage(
    child: Column(
      children: [
        const appui.WindowHeader(),
        Expanded(
          child: FamilySharingPage(
            kernel: _kernel,
            games: const [],
            onOpenKernel: () =>
                throw StateError('Unexpected kernel navigation'),
          ),
        ),
      ],
    ),
  ),
);

void _checkLoading(String name) {
  final loading = _ofType<ui.ActivityIndicator>();
  final bounds = _rect(loading);
  late Element column;
  loading.visitAncestorElements((element) {
    if (element.widget is Column) {
      column = element;
      return false;
    }
    return true;
  });
  final content = _rect(column);
  for (final (key, rect) in [('loading', bounds), ('content', content)]) {
    _geometry['$name-$key'] = [rect.left, rect.top, rect.width, rect.height];
  }
  final dimension = MediaQuery.sizeOf(loading).height < 560 ? 96.0 : 128.0;
  _require(
    (bounds.width - dimension).abs() < .5 &&
        (bounds.height - dimension).abs() < .5,
    '$name-page-loading-uses-responsive-relay-size',
  );
  _require(
    (bounds.center - content.center).distance < .5,
    '$name-page-loading-is-centered-in-content',
  );
  _require(
    bounds.top >=
        _rect(_ofType<FamilySharingPage>()).top + flapp.pageContentTopInset,
    '$name-page-loading-clears-toolbar',
  );
  _require(
    !_kernel.pendingRead.isCompleted &&
        !_elements().any(
          (element) =>
              element.widget.key == const ValueKey('family-share-current'),
        ),
    '$name-waits-for-settings-before-showing-lists',
  );
}

Future<void> _resolve(String name) async {
  _kernel.pendingRead.complete(_kernel.value);
  await _settle();
  _require(
    !_elements().any((element) => element.widget is ui.ActivityIndicator),
    '$name-page-loading-disappears-after-settings-arrive',
  );
  for (final key in ['family-share-current', 'family-share-candidates']) {
    final bounds = _rect(_keyed(key));
    _require(bounds.width > 0 && bounds.height > 0, '$name-$key-is-visible');
  }
  _require(_errors.isEmpty, '$name-has-no-render-errors');
}

ui.Switch _switch() => _keyed('family-share-enabled').widget as ui.Switch;

Future<void> _saveSwitch({required bool fails}) async {
  final gate = Completer<void>();
  _kernel.pendingSave = gate;
  _kernel.failNextSave = fails;
  final before = _kernel.value.enabled;
  final target = !before;
  final control = _keyed('family-share-enabled') as StatefulElement;
  final state = control.state;
  _switch().onChanged!(target);
  await _settle(120);
  final name = fails ? 'failed-save' : 'successful-save';
  _require(!gate.isCompleted, '$name-is-held-in-background');
  _require(_kernel.value.enabled == before, '$name-keeps-confirmed-value');
  _require(_switch().value == target, '$name-shows-target-before-saving');
  _require(_switch().onChanged != null, '$name-retains-switch-presentation');
  _require(
    identical((_keyed('family-share-enabled') as StatefulElement).state, state),
    '$name-retains-switch-state',
  );
  _require(
    !_elements().any(
      (element) =>
          element.widget is ui.LinearProgressIndicator ||
          element.widget is ui.ActivityIndicator,
    ),
    '$name-does-not-add-a-page-loading-indicator',
  );
  await _capture(
    fails
        ? '07-family-sharing-save-pending-large-text-760'
        : '05-family-sharing-save-pending-1280',
  );
  gate.complete();
  await _settle();
  final expected = fails ? before : target;
  _require(_kernel.value.enabled == expected, '$name-confirms-persisted-value');
  _require(_switch().value == expected, '$name-shows-confirmed-value');
  if (fails) {
    final texts = AppLocalizations.of(_keyed('family-share-enabled'));
    _require(
      _elements().any(
        (element) =>
            element.widget is Text &&
            (element.widget as Text).data == texts.fileOperationFailedHint,
      ),
      '$name-reports-file-error',
    );
  }
  await _capture(
    fails
        ? '08-family-sharing-save-failed-large-text-760'
        : '06-family-sharing-save-confirmed-1280',
  );
}

Future<void> _runScenario() async {
  _checkLoading('wide');
  await _capture('01-family-sharing-loading-1280');
  await _resolve('wide');
  await _capture('02-family-sharing-loaded-1280');

  _textScale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle();
  _kernel.pendingRead = Completer<KernelFamilyShareSettings>();
  (_keyed('family-share-refresh').widget as flapp.DashboardIconButton)
      .onPressed!();
  await _settle(120);
  _checkLoading('large-text-760');
  await _capture('03-family-sharing-loading-large-text-760');
  await _resolve('large-text-760');
  await _capture('04-family-sharing-loaded-large-text-760');

  _textScale.value = 1;
  await windowManager.setSize(const Size(1280, 820));
  await _settle();
  await _saveSwitch(fails: false);
  _textScale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle();
  await _saveSwitch(fails: true);
  _require(
    _kernel.reads == 4,
    'each-loading-state-and-commit-reads-settings-once',
  );
  _require(_kernel.writes.length == 2, 'each-switch-operation-saves-once');
  _require(_networkAttempts == 0, 'no-network-attempts');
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
  SettingsStore? settings;
  _FamilyKernel? kernel;
  MockClient? client;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'zh');
    client = MockClient((request) async {
      _networkAttempts++;
      throw StateError('Unexpected HTTP request: ${request.url}');
    });
    kernel = _FamilyKernel(paths: paths, settings: settings, client: client);
    _kernel = kernel;
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 820),
        minimumSize: Size(600, 500),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle(120);
    await _runScenario();
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    kernel?.dispose();
    client?.close();
    settings?.dispose();
    _textScale.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'geometry': _geometry,
        'savedFamilySharing': _kernel.value.enabled,
        'familyWriteTargets': _kernel.writes
            .map((value) => value.enabled)
            .toList(),
        'networkAttempts': _networkAttempts,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
