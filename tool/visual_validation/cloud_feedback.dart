import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline rendering of the production cloud-plugin settings feedback.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_redirect_plugin_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, List<double>>{};
late Directory _output;
late _FixtureCloud _cloud;
Completer<void>? _pendingGate;
Future<void>? _pendingBlocker;
var _networkAttempts = 0;
var _fixtureRequests = 0;

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _networkAttempts++;
    throw StateError('Cloud feedback fixture must remain offline');
  }
}

class _FixtureCloud extends CloudService {
  _FixtureCloud({
    required super.paths,
    required super.settings,
    required super.configDirectory,
    required super.client,
  }) : super(
         credentialCodec: CredentialCodec(
           protect: (bytes) => bytes,
           unprotect: (bytes) => bytes,
         ),
         processReader: () async => [],
         capabilityProbe: (_) async => const CloudPluginCapabilities(),
       );

  var failNextSave = false;
  final writes = <bool>[];
  var refreshes = 0;

  @override
  Future<CloudPluginStatus> inspectPlugin() async => CloudPluginStatus(
    installed: true,
    enabled: false,
    path: p.join(settings.steamPath, 'cloud_redirect.dll'),
    managedVersion: 'v2.6.10',
  );

  @override
  Future<void> setMetadataSync({
    required bool achievements,
    required bool playtime,
  }) async {
    writes.add(achievements);
    if (failNextSave) {
      failNextSave = false;
      throw const FileSystemException('Fixture cloud settings write failed');
    }
    await super.setMetadataSync(achievements: achievements, playtime: playtime);
  }

  @override
  Future<void> refresh({
    int? appId,
    TaskContext? context,
    bool includeRemote = true,
  }) {
    refreshes++;
    return super.refresh(
      appId: appId,
      context: context,
      includeRemote: includeRemote,
    );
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

Element _keyed(String key) =>
    _elements().singleWhere((element) => element.widget.key == ValueKey(key));

Element _settingRow(String title) => _elements().singleWhere(
  (element) =>
      element.widget is flapp.FormRowSwitch &&
      (element.widget as flapp.FormRowSwitch).title == title,
);

flapp.FormRowSwitch _setting(String title) =>
    _settingRow(title).widget as flapp.FormRowSwitch;

Element _switchElement(String title) =>
    _elements(_settingRow(title))
        .singleWhere((element) => element.widget is ui.Switch);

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

Future<void> _waitFor(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Cloud feedback fixture');
    }
    await _settle(20);
  }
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
  builder: (_, child) => flapp.StatusManager(child: child!),
  home: TestPage(
    child: Column(
      children: [
        const appui.WindowHeader(),
        Expanded(child: CloudRedirectPluginPage(service: _cloud)),
      ],
    ),
  ),
);

Future<void> _save({required bool fail}) async {
  final texts = localizationsFor('zh');
  final title = texts.cloudSyncAchievements;
  final prefix = fail ? 'failed-save' : 'successful-save';
  final before = _cloud.syncAchievements.confirmed;
  final beforeRefreshes = _cloud.refreshes;
  final target = !before;
  final switchState = (_switchElement(title) as StatefulElement).state;
  final bounds = _rect(_settingRow(title));
  _pendingGate = Completer<void>();
  _pendingBlocker = _cloud.coordinator.run([
    ResourceAccess.write(
      ResourceScope.file(p.join(_cloud.configDirectory, 'config.json')),
    ),
  ], () => _pendingGate!.future);
  _cloud.failNextSave = fail;
  _setting(title).onChanged!(target);
  await _settle(120);
  _require(!_pendingGate!.isCompleted, '$prefix-keeps-io-pending');
  _require(
    _cloud.syncAchievements.phase == OperationPhase.waiting,
    '$prefix-registers-before-io',
  );
  _require(
    _cloud.status.syncAchievements == before,
    '$prefix-retains-confirmed-value',
  );
  _require(_setting(title).value == target, '$prefix-displays-user-target');
  _require(
    _setting(texts.cloudSyncPlaytime).onChanged != null,
    '$prefix-keeps-other-setting-available',
  );
  _require(
    (_keyed('cloud-plugin-repository').widget as ui.DecorationListItem)
            .onPressed !=
        null,
    '$prefix-keeps-repository-action-available',
  );
  _require(
    identical((_switchElement(title) as StatefulElement).state, switchState),
    '$prefix-retains-switch-animation-state',
  );
  _require(
    !_elements().any(
      (element) =>
          element.widget is ui.LinearProgressIndicator ||
          element.widget is ui.ActivityIndicator,
    ),
    '$prefix-has-no-page-loading-indicator',
  );
  _require(_rect(_settingRow(title)) == bounds, '$prefix-retains-row-geometry');
  _geometry[prefix] = [bounds.left, bounds.top, bounds.width, bounds.height];
  if (!fail) await _capture('01-cloud-setting-pending');
  _pendingGate!.complete();
  await _pendingBlocker;
  _pendingGate = null;
  _pendingBlocker = null;
  await _waitFor(() => !_cloud.syncAchievements.isPending);
  await _settle();
  final expected = fail ? before : target;
  _require(
    _cloud.syncAchievements.confirmed == expected,
    '$prefix-confirms-actual-result',
  );
  _require(
    _setting(title).value == expected,
    '$prefix-displays-confirmed-result',
  );
  _require(
    _cloud.refreshes == beforeRefreshes + (fail ? 0 : 1),
    '$prefix-has-one-success-refresh',
  );
  if (fail) {
    _require(
      _cloud.syncAchievements.error is FileSystemException,
      '$prefix-retains-concrete-error',
    );
    _require(
      _elements().any(
        (element) =>
            element.widget is Text &&
            (element.widget as Text).data == texts.fileOperationFailedHint,
      ),
      '$prefix-shows-file-error',
    );
  }
  await _capture(
    fail ? '03-cloud-setting-failed' : '02-cloud-setting-confirmed',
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
  final deadline = Timer(const Duration(seconds: 25), () => exit(124));
  SettingsStore? settings;
  _FixtureCloud? cloud;
  MockClient? client;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'zh');
    await settings.set('steamPath', p.join(_output.path, 'fixture', 'Steam'));
    await settings.set('cloudPluginRepository', cloudPluginCommunityRepository);
    final config = File(
      p.join(_output.path, 'fixture', 'config', 'config.json'),
    );
    await config.parent.create(recursive: true);
    await config.writeAsString(
      jsonEncode({
        'provider': 'folder',
        'sync_path': p.join(_output.path, 'fixture', 'saves'),
      }),
    );
    client = MockClient((request) async {
      _fixtureRequests++;
      if (request.url.host != 'gitee.com') {
        throw StateError('Unexpected fixture host');
      }
      return http.Response('''<div class="release-tag-item" data-tag="v2.6.10">
<textarea>Offline fixture</textarea><div class="releases-download-list">
<div class="item"><a href="/LoyDgIk/CloudRedirect/releases/download/v2.6.10/cloud_redirect.dll">DLL</a></div>
<div class="item"><a href="/LoyDgIk/CloudRedirect/releases/download/v2.6.10/cloud_redirect.dll.sha256">SHA</a></div>
</div></div>''', 200);
    });
    cloud = _FixtureCloud(
      paths: paths,
      settings: settings,
      configDirectory: config.parent.path,
      client: client,
    );
    _cloud = cloud;
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 1050),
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
    await _waitFor(() => _cloud.pluginPreferences != null);
    await _settle();
    await _save(fail: false);
    await _save(fail: true);
    _require(_cloud.writes.length == 2, 'each-accepted-setting-saves-once');
    _require(_networkAttempts == 0, 'no-network-attempts');
    _require(_errors.isEmpty, 'no-render-errors');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    if (_pendingGate != null && !_pendingGate!.isCompleted) {
      _pendingGate!.complete();
    }
    await _pendingBlocker;
    runApp(const SizedBox.shrink());
    await _settle(50);
    await cloud?.shutdown();
    cloud?.dispose();
    client?.close();
    settings?.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'geometry': _geometry,
        'settingWriteTargets': cloud?.writes,
        'networkAttempts': _networkAttempts,
        'fixtureRequests': _fixtureRequests,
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
