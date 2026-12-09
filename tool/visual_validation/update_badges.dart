import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/update_release_sheet.dart'
    as appui;

// Offline production service-to-sidebar update notification regression.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/settings_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/cloud/cloud_redirect_plugin_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

const _oldKernel = '1.5.8';
const _newKernel = '1.5.9';
const _oldPlugin = '2.6.10';
const _newPlugin = '2.6.11';
const _kernelReleasePath = '/LoyDgIk/OpenSteamTool/releases';
const _cloudReleasePath = '/LoyDgIk/CloudRedirect/releases';
const _kernelZipPath =
    '$_kernelReleasePath/download/v$_newKernel/OpenSteamTool-Release.zip';

final _captureKey = GlobalKey();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _requests = <String>[];
final _states = <String, Object?>{};
late Directory _output;
late List<int> _kernelZip;
var _kernelLookups = 0;
var _kernelDownloads = 0;
var _cloudLookups = 0;
var _networkAttempts = 0;
var _processAttempts = 0;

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

List<int> _marker(String version) => [
  255,
  255,
  255,
  255,
  0,
  0,
  0,
  0,
  ...ascii.encode(version),
  0,
];

String _markerVersion(List<int> bytes) =>
    ascii.decode(bytes.skip(8).takeWhile((byte) => byte != 0).toList());

http.Response _kernelResponse(http.Request request) {
  _requests.add(request.url.toString());
  if (request.url.host == 'gitee.com' &&
      request.url.path == _kernelReleasePath) {
    _kernelLookups++;
    return http.Response(
      '''
<div class="releases-layout">
  <div class="release-tag-item" data-tag="v$_newKernel">
    <textarea>Isolated kernel update fixture</textarea>
    <div class="releases-download-list"><div class="item">
      <a href="$_kernelZipPath">OpenSteamTool-Release.zip</a>
    </div></div>
  </div>
</div>''',
      200,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
  }
  if (request.url.host == 'gitee.com' && request.url.path == _kernelZipPath) {
    _kernelDownloads++;
    return http.Response.bytes(_kernelZip, 200);
  }
  throw StateError('Unexpected kernel fixture request: ${request.url}');
}

http.Response _cloudResponse(http.Request request) {
  _requests.add(request.url.toString());
  if (request.url.host == 'gitee.com' &&
      request.url.path == _cloudReleasePath) {
    _cloudLookups++;
    return http.Response(
      '''
<div class="releases-layout">
  <div class="release-tag-item" data-tag="v$_newPlugin">
    <textarea>Isolated cloud plugin update fixture</textarea>
    <div class="releases-download-list">
      <div class="item"><a href="$_cloudReleasePath/download/v$_newPlugin/cloud_redirect.dll">cloud_redirect.dll</a></div>
      <div class="item"><a href="$_cloudReleasePath/download/v$_newPlugin/cloud_redirect.dll.sha256">cloud_redirect.dll.sha256</a></div>
    </div>
  </div>
</div>''',
      200,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
  }
  throw StateError('Unexpected cloud fixture request: ${request.url}');
}

class _FixtureCloud extends CloudService {
  _FixtureCloud({
    required super.paths,
    required super.settings,
    required super.client,
    required super.kernelRoot,
  }) : super(
         configDirectory: paths.file('cloud-fixture'),
         credentialCodec: CredentialCodec(
           protect: (value) => value,
           unprotect: (value) => value,
         ),
         processReader: () async => [],
         capabilityProbe: (_) async => const CloudPluginCapabilities(),
       );

  // Only replace the Windows ProductVersion command boundary. Presence, stat,
  // managed metadata/hash, release lookup and update comparison remain real.
  @override
  Future<CloudPluginStatus> inspectPlugin() async {
    final file = File(p.join(kernelRoot, 'cloud_redirect.dll'));
    final installed = await file.exists();
    final config = KernelConfig(kernelRoot).readSync()['cloud'] as Map?;
    if (!installed) {
      return CloudPluginStatus(
        installed: false,
        enabled: config?['enabled'] == true,
        path: file.path,
      );
    }
    final stat = await file.stat();
    final metadata = await installedPluginMetadata();
    return CloudPluginStatus(
      installed: true,
      enabled: config?['enabled'] == true,
      path: file.path,
      size: stat.size,
      modifiedAt: stat.modified,
      version: _markerVersion(await file.readAsBytes()),
      managedVersion: metadata?.tag,
    );
  }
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
    super.preferences.dispose();
    super.cloud.dispose();
    super.kernel.dispose();
  }

  late final _kernelClient = MockClient(
    (request) async => _kernelResponse(request),
  );
  late final _cloudClient = MockClient(
    (request) async => _cloudResponse(request),
  );

  @override
  KernelService get kernel => _kernel;
  late final _kernel = KernelService(
    paths: paths,
    settings: settings,
    client: _kernelClient,
    isSteamRunning: () async => false,
  );

  @override
  CloudService get cloud => _cloud;
  late final _cloud = _FixtureCloud(
    paths: paths,
    settings: settings,
    client: _cloudClient,
    kernelRoot: () => kernel.installRoot,
  );

  @override
  PreferencesController get preferences => _preferences;
  late final _preferences = PreferencesController(
    paths: paths,
    settings: settings,
    library: library,
    tasks: tasks,
    cloud: cloud,
    supportsStartup: false,
    watchFiles: false,
  );

  @override
  void dispose() {
    super.dispose();
    _kernelClient.close();
    _cloudClient.close();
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

Element _updateElement() => _elements().singleWhere(
  (element) =>
      element.widget is flapp.SidebarFooterButton &&
      (element.widget as flapp.SidebarFooterButton).label ==
          localizationsFor('zh').availableUpdates,
);

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle([int milliseconds = 550]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _waitFor(bool Function() condition, String name) async {
  final elapsed = Stopwatch()..start();
  while (!condition() && elapsed.elapsed < const Duration(seconds: 5)) {
    await _settle(25);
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

void _checkCount(int count, String name) {
  final element = _updateElement();
  final button = element.widget as flapp.SidebarFooterButton;
  _require(
    button.compactBadgeCount == count,
    '$name-service-count-binds-to-sidebar',
  );
  _require(
    _elements(element).any(
      (node) =>
          node.widget is ui.TonalChip &&
          (node.widget as ui.TonalChip).label == '$count',
    ),
    '$name-native-badge-renders-count',
  );
}

Future<List<String>> _openUpdateMenu({
  required bool kernel,
  required bool cloud,
}) async {
  (_updateElement().widget as flapp.SidebarFooterButton).onTap();
  await _settle();
  final menu = _ofType<ui.PopupMenu>().widget as ui.PopupMenu;
  final labels = menu.items.map((item) => item.label).toList();
  final texts = localizationsFor('zh');
  _require(
    labels.length == (kernel ? 1 : 0) + (cloud ? 1 : 0) &&
        labels.contains(texts.kernelUpdateNotification('v$_newKernel')) ==
            kernel &&
        labels.contains(texts.cloudPluginUpdateNotification('v$_newPlugin')) ==
            cloud,
    '${kernel ? 'both' : 'cloud-only'}-menu-matches-live-service-candidates',
  );
  return labels;
}

Future<void> _closeMenu() async {
  Navigator.of(_ofType<ui.PopupMenu>()).pop();
  await _settle();
}

void _record(String name, _FixtureServices services, {List<String>? menu}) {
  _states[name] = {
    'sidebarCount': (_updateElement().widget as flapp.SidebarFooterButton)
        .compactBadgeCount,
    'installedKernel': services.kernel.installed.version,
    'kernelHasUpdate': services.kernel.updateInfo?.hasUpdate,
    'kernelCandidate': services.kernel.updateInfo?.package.version,
    'cloudRelease': services.cloud.latestPluginRelease?.tag,
    'cloudCandidate': services.preferences.cloudPluginUpdateRelease?.tag,
    'automaticCloudChecks': services.preferences.autoCloudPluginUpdateCheck,
    'kernelReleaseLookups': _kernelLookups,
    'cloudReleaseLookups': _cloudLookups,
    'kernelZipDownloads': _kernelDownloads,
    'menuItems': ?menu,
  };
}

Future<void> _runScenario(_FixtureServices services) async {
  final update = await services.kernel.checkForUpdate();
  await _settle();
  _require(
    update?.hasUpdate == true &&
        update?.localVersion == _oldKernel &&
        update?.package.version == 'v$_newKernel',
    'real-kernel-release-check-finds-newer-marker-version',
  );
  _require(
    services.preferences.cloudPluginUpdateRelease == null,
    'cloud-has-no-candidate-before-manual-check',
  );
  _checkCount(1, 'kernel-only');
  _record('kernel-only', services);
  await _capture('01-kernel-update-expanded-1280.png');

  final settingsPage = _ofType<SettingsPage>().widget as SettingsPage;
  settingsPage.onOpenPage(
    CloudRedirectPluginPage(service: services.cloud, tasks: services.tasks),
  );
  await _waitFor(
    () =>
        _cloudLookups == 1 &&
        services.cloud.latestPluginRelease?.tag == 'v$_newPlugin',
    'production-plugin-page-read-completes-with-cached-release',
  );
  await _settle();
  _require(
    !services.preferences.autoCloudPluginUpdateCheck &&
        services.preferences.cloudPluginUpdateRelease == null,
    'automatic-checks-off-and-passive-page-load-does-not-publish-manual-result',
  );
  final button =
      _keyed('cloud-plugin-check-update').widget as flapp.DashboardIconButton;
  _require(
    button.onPressed != null,
    'production-plugin-manual-check-button-is-enabled',
  );
  final manualCheck = (button.onPressed as dynamic)() as Future<void>;
  await _waitFor(
    () =>
        services.preferences.cloudPluginUpdateRelease?.tag == 'v$_newPlugin' &&
        _elements().any(
          (element) => element.widget is appui.UpdateReleaseSheet,
        ),
    'manual-service-result-publishes-sidebar-candidate-with-automatic-checks-off',
  );
  _require(_cloudLookups == 2, 'manual-button-performs-a-fresh-release-query');
  Navigator.of(_ofType<appui.UpdateReleaseSheet>()).pop(false);
  await manualCheck;
  await _settle();
  Navigator.of(_ofType<CloudRedirectPluginPage>()).pop();
  await _settle();
  _checkCount(2, 'kernel-and-cloud');
  final both = await _openUpdateMenu(kernel: true, cloud: true);
  _record('kernel-and-cloud', services, menu: both);
  await _capture('02-kernel-cloud-updates-menu-1280.png');
  await _closeMenu();

  final pluginFile = File(
    p.join(services.settings.steamPath, 'cloud_redirect.dll'),
  );
  final pluginDigest = sha256
      .convert(await pluginFile.readAsBytes())
      .toString();
  final installed = await services.kernel.switchTo(update!.package);
  _require(
    installed.success,
    'production-switchTo-installs-the-fixture-release-ZIP',
  );
  await _settle();
  _require(
    services.kernel.installed.version == _newKernel &&
        _markerVersion(
              await File(
                p.join(services.settings.steamPath, 'OpenSteamTool.dll'),
              ).readAsBytes(),
            ) ==
            _newKernel &&
        services.kernel.updateInfo?.hasUpdate == false,
    'confirmed-kernel-installation-clears-its-update-without-another-query',
  );
  _require(
    _kernelLookups == 1 && _kernelDownloads == 1,
    'kernel-install-reconciles-the-existing-candidate-without-network-recheck',
  );
  _require(
    services.preferences.cloudPluginUpdateRelease?.tag == 'v$_newPlugin' &&
        (await services.cloud.installedPluginMetadata())?.tag ==
            'v$_oldPlugin' &&
        sha256.convert(await pluginFile.readAsBytes()).toString() ==
            pluginDigest,
    'kernel-install-keeps-the-unrelated-cloud-update-and-DLL',
  );
  _checkCount(1, 'cloud-remains');
  final remaining = await _openUpdateMenu(kernel: false, cloud: true);
  _record('after-kernel-install', services, menu: remaining);
  _states['kernelSwitch'] = {
    'success': installed.success,
    'backupId': installed.backupId,
  };
  await _capture('03-cloud-update-remains-after-kernel-install-1280.png');
  await _closeMenu();

  await services.settings.set('sidebarExpanded', false);
  await windowManager.setSize(const Size(760, 700));
  await _settle();
  _checkCount(1, 'compact-cloud-remains');
  _require(
    !(_ofType<ui.NavigationSidebar>().widget as ui.NavigationSidebar).expanded,
    'compact-sidebar-displays-the-remaining-cloud-update',
  );
  _record('compact-cloud-remains', services);
  await _capture('04-cloud-update-compact-760.png');
  _require(_errors.isEmpty, 'production-shell-has-no-rendering-errors');
  _require(
    _networkAttempts == 0 && _processAttempts == 0,
    'no-real-network-process-or-Steam-attempts',
  );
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
  final deadline = Timer(const Duration(seconds: 40), () => exit(124));
  _FixtureServices? services;
  var code = 0;
  try {
    final core = _marker(_newKernel);
    _kernelZip = ZipEncoder().encode(
      Archive()
        ..addFile(ArchiveFile('Release/OpenSteamTool.dll', core.length, core))
        ..addFile(ArchiveFile.string('Release/xinput1_4.dll', 'fixture-side'))
        ..addFile(ArchiveFile.string('Release/dwmapi.dll', 'fixture-entry'))
        ..addFile(
          ArchiveFile.string(
            'Release/version.dll.disabled',
            'fixture-disabled-entry',
          ),
        ),
    );
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    final fixture = services = _FixtureServices(paths);
    final steam = Directory(p.join(_output.path, 'fixture', 'Steam'));
    await steam.create(recursive: true);
    await File(p.join(steam.path, 'steam.exe')).writeAsBytes([77, 90]);
    await File(p.join(steam.path, 'OpenSteamTool.dll'))
        .writeAsBytes(_marker(_oldKernel));
    await File(p.join(steam.path, 'dwmapi.dll'))
        .writeAsString('fixture-old-entry');
    final plugin = File(p.join(steam.path, 'cloud_redirect.dll'));
    final pluginBytes = _marker(_oldPlugin);
    await plugin.writeAsBytes(pluginBytes);
    await KernelConfig(steam.path).file
        .writeAsString('[cloud]\nenabled = false\n');
    await File(paths.file('data/cloud-redirect-plugin.json')).writeAsString(
      jsonEncode({
        'repository': cloudPluginCommunityRepository,
        'tag': 'v$_oldPlugin',
        'sha256': sha256.convert(pluginBytes).toString(),
        'path': plugin.path,
        'installedAt': '2026-12-07T00:00:00Z',
      }),
    );
    final config = File(p.join(fixture.cloud.configDirectory, 'config.json'));
    await config.parent.create(recursive: true);
    await config.writeAsString(
      jsonEncode({
        'provider': 'folder',
        'sync_path': p.join(_output.path, 'fixture', 'saves'),
        'auto_update_dll': false,
      }),
    );
    for (final entry in <String, Object>{
      'steamPath': steam.path,
      'kernelRepository': kernelMaintainedRepository,
      'cloudPluginRepository': cloudPluginCommunityRepository,
      'language': 'zh',
      'theme': 'light',
      'themeFollowSystem': false,
      'quickStartDismissed': true,
      'rememberLastTab': true,
      'lastTab': 'settings',
      'sidebarExpanded': true,
      'tabAnimation': 'none',
      'liquidGlass': 'none',
      'autoCheckUpdates': false,
      'autoCheckKernelUpdate': false,
      'autoCheckCloudPluginUpdate': false,
      'autoLibraryRefresh': false,
    }.entries) {
      await fixture.settings.set(entry.key, entry.value);
    }
    await fixture.preferences.initialize(runDueChecks: false);
    await fixture.kernel.refreshInstallation();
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
    binding.resume();
    runApp(
      ProviderScope(
        overrides: [appServicesProvider.overrideWithValue(fixture)],
        child: RepaintBoundary(key: _captureKey, child: const FlSteamLuaApp()),
      ),
    );
    await binding.waitUntilFirstFrameRasterized;
    await _settle();
    await _runScenario(fixture);
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    try {
      await services?.shutdown();
    } catch (error, stack) {
      _errors.add('Shutdown: $error\n$stack');
    }
    services?.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'states': _states,
        'mockRequests': _requests,
        'networkAttempts': _networkAttempts,
        'processAttempts': _processAttempts,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
        'driver': 'production release checks, cloud manual button, KernelService.switchTo and AppShell footer',
        'versionBoundary': 'fixture inspectPlugin reads marker DLL and real managed metadata; no PowerShell command',
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
