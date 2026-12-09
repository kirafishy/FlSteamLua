import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline Windows rendering of multi-file local patch drops over the library.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/library_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/patching/patch_download_store.dart';
import 'package:fl_steam_lua/features/patching/patching_page.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _navigatorKey = GlobalKey<NavigatorState>();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _networkAttempts = <String>[];
late Directory _output;
const _game = GameEntry(appId: 123456, name: '离线补丁测试游戏');
const _patchDropKey = ValueKey('patch-archive-drop');

class _OfflineHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineHttpClient();
}

class _OfflineHttpClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter || invocation.memberName == #close) return null;
    final call = '${invocation.memberName} ${invocation.positionalArguments}';
    _networkAttempts.add(call);
    throw StateError(
      'Unexpected network access in patch import fixture: $call',
    );
  }
}

class _FixtureLibrary extends LibraryService {
  _FixtureLibrary(AppPaths paths, SettingsStore settings)
    : super(
        paths: paths,
        settings: settings,
        processSnapshotReader: () async => [],
      );

  @override
  String get steamPath => settings.steamPath;
}

class _FixtureServices extends AppServices {
  _FixtureServices(super.paths) {
    _fixtureLibrary = _FixtureLibrary(paths, settings);
  }

  _FixtureLibrary? _fixtureLibrary;

  @override
  LibraryService get library => _fixtureLibrary ?? super.library;

  @override
  void dispose() {
    super.library.dispose();
    super.dispose();
  }
}

List<Element> _elements() {
  final result = <Element>[];
  void visit(Element element) {
    result.add(element);
    element.visitChildren(visit);
  }

  visit(_captureKey.currentContext! as Element);
  return result;
}

DropTarget get _patchDrop =>
    _elements()
            .singleWhere((element) => element.widget.key == _patchDropKey)
            .widget
        as DropTarget;

DropTarget get _libraryDrop =>
    _elements()
            .singleWhere(
              (element) =>
                  element.widget is DropTarget &&
                  element.widget.key != _patchDropKey,
            )
            .widget
        as DropTarget;

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle([int milliseconds = 650]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
  await File(p.join(_output.path, '$name.png')).writeAsBytes(
    bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
  image.dispose();
  _captures.add('$name.png');
}

Widget _window(Widget page) => TestPage(
  child: Column(
    children: [
      const appui.WindowHeader(),
      Expanded(child: page),
    ],
  ),
);

Widget _app(_FixtureServices services) => TestApp(
  navigatorKey: _navigatorKey,
  theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  scrollBehavior: const ui.BaseScrollBehavior(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: ui.LiquidGlassScope(
      enabled: true,
      quality: ui.LiquidGlassQuality.ultra,
      child: ui.LiquidGlassHost(
        enabled: true,
        child: flapp.StatusManager(
          topOffset: appui.windowHeaderHeight + ui.pageToolbarHeight,
          child: child!,
        ),
      ),
    ),
  ),
  home: _window(
    LibraryPage(
      services: services,
      detailBuilder: (_) => const SizedBox.shrink(),
      onSettings: () {},
    ),
  ),
);

Future<List<File>> _writeArchives() async {
  final directory = await Directory(
    p.join(_output.path, 'fixture', 'source-patches'),
  ).create(recursive: true);
  final files = <File>[];
  for (var index = 1; index <= 2; index++) {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'OnlineFix.ini',
          '[Main]\r\nRealAppId=${_game.appId}\r\nBuildId=$index\r\n',
        ),
      )
      ..addFile(ArchiveFile.string('example.dll', 'offline-fixture-$index'));
    files.add(
      await File(p.join(directory.path, 'local-patch-$index.zip'))
          .writeAsBytes(ZipEncoder().encode(archive)),
    );
  }
  return files;
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> _runScenario(
  _FixtureServices services,
  Directory steam,
  List<File> archives,
) async {
  final sourceDigests = [
    for (final archive in archives) await _digest(archive),
  ];
  _require(_libraryDrop.enable, 'library-drop-enabled-before-navigation');
  unawaited(
    _navigatorKey.currentState!.push<void>(
      HomeRoute(
        builder: (_) => _window(
          PatchManagerPage(
            paths: services.paths,
            settings: services.settings,
            tasks: services.tasks,
            tools: services.tools.service,
            library: services.patches,
            patching: services.patching,
            game: _game,
            games: const [_game],
            onVerifyFiles: (_) =>
                throw StateError('Unexpected file verification'),
          ),
        ),
      ),
    ),
  );
  await _settle();
  _require(!_libraryDrop.enable, 'hidden-library-drop-disabled');
  _require(_patchDrop.enable, 'patch-drop-enabled-on-current-route');
  _require(
    (await services.patches.downloads.load()).isEmpty,
    'patch-library-starts-empty',
  );
  await _capture('01-local-patches-empty-1280');

  _patchDrop.onDragEntered!(
    DropEventDetails(
      localPosition: const Offset(300, 220),
      globalPosition: const Offset(300, 340),
    ),
  );
  await _settle();
  final overlays = _elements()
      .map((element) => element.widget)
      .whereType<flapp.FileDropOverlay>()
      .toList();
  _require(
    overlays.length == 1 &&
        overlays.single.message == localizationsFor('zh').patchDropArchives,
    'patch-specific-shared-drop-overlay-visible',
  );
  await _capture('02-local-patches-drop-overlay-1280');

  _patchDrop.onDragDone!(
    DropDoneDetails(
      files: archives.map((file) => DropItemFile(file.path)).toList(),
      localPosition: const Offset(300, 220),
      globalPosition: const Offset(300, 340),
    ),
  );
  while (services.tasks.runningCount > 0) {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  await _settle();
  final records = await services.patches.downloads.load();
  _require(records.length == 2, 'one-drop-imports-two-patch-archives');
  _require(
    records.every(
      (record) =>
          record.appId == _game.appId && record.source == PatchSource.local,
    ),
    'both-patches-bound-to-current-game',
  );
  _require(
    services.tasks.tasks.length == 1 &&
        services.tasks.tasks.single.status == TaskStatus.succeeded,
    'single-batch-import-task-succeeded',
  );
  for (var index = 0; index < archives.length; index++) {
    final source = archives[index];
    final record = records.singleWhere(
      (item) => item.name == p.basename(source.path),
    );
    _require(
      await _digest(source) == sourceDigests[index] &&
          await _digest(services.patches.archiveFile(record)) ==
              sourceDigests[index],
      'archive-${index + 1}-source-and-managed-copy-match',
    );
    final label = _elements().singleWhere(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data == record.name,
    );
    final box = label.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    _require(
      top >= appui.windowHeaderHeight + ui.pageToolbarHeight &&
          top + box.size.height <= MediaQuery.sizeOf(label).height,
      'archive-${index + 1}-row-visible-below-toolbar',
    );
  }
  _require(
    !_elements().any((element) => element.widget is flapp.FileDropOverlay),
    'drop-overlay-clears-after-import',
  );
  _require(!_libraryDrop.enable, 'hidden-library-drop-remains-disabled');
  _require(
    await steam.list(recursive: true).isEmpty,
    'lua-and-steam-fixture-directories-unchanged',
  );
  _require(_errors.isEmpty, 'no-rendering-errors');
  _require(_networkAttempts.isEmpty, 'no-network-attempts');
  _require(!services.initialized, 'fixture-skips-background-initialization');
  await _capture('03-local-patches-two-imported-1280');
  _navigatorKey.currentState!.pop();
  await _settle();
  _require(_libraryDrop.enable, 'library-drop-reenabled-after-return');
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
  HttpOverrides.global = _OfflineHttpOverrides();
  final deadline = Timer(const Duration(seconds: 60), () => exit(124));
  _FixtureServices? services;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    services = _FixtureServices(paths);
    await services.settings.set('language', 'zh');
    await services.settings.set('dartProxyMode', 'direct');
    final steam = await Directory(p.join(_output.path, 'fixture', 'Steam'))
        .create(recursive: true);
    await services.settings.set('steamPath', steam.path);
    final archives = await _writeArchives();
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
    runApp(RepaintBoundary(key: _captureKey, child: _app(services)));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle();
    await _runScenario(services, steam, archives);
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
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
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
        'dropInteraction': 'typed callbacks; native OS drag not exercised',
      }),
    );
    deadline.cancel();
    exit(code);
  }
}
