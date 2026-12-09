import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline rendering of the production patch source selector and cloud links.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/patching/patch_library.dart';
import 'package:fl_steam_lua/features/patching/patching_page.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/tools/online/online_fix_666_service.dart';
import 'package:fl_steam_lua/features/tools/online/online_fix_666_view.dart';
import 'package:fl_steam_lua/features/tools/online/online_services.dart';
import 'package:fl_steam_lua/features/tools/tools_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _navigatorKey = GlobalKey<NavigatorState>();
final _textScale = ValueNotifier(1.0);
final _assertions = <String, bool>{};
final _errors = <String>[];
final _captures = <String>[];
final _networkAttempts = <String>[];
late Directory _output;
const _articleUrl = 'https://www.onlinefix666.com/1822.html';
const _driveUrl = 'https://www.onlinefix666.com/dl/baidu/1822/';

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineClient();
}

class _OfflineClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter || invocation.memberName == #close) return null;
    final call = '${invocation.memberName} ${invocation.positionalArguments}';
    _networkAttempts.add(call);
    throw StateError('Unexpected network access in patch fixture: $call');
  }
}

class _CloudSource extends OnlineFix666Service {
  @override
  Future<OnlineFixFeedPage> list({String query = '', int page = 1}) async =>
      OnlineFixFeedPage(
        entries: const [
          OnlineFixEntry(
            title: '双人成行 / It Takes Two 联机补丁',
            url: _articleUrl,
            version: '1.0.0',
            updated: '2026-12-05',
          ),
          OnlineFixEntry(
            title: '星露谷物语 / Stardew Valley 联机补丁',
            url: 'https://www.onlinefix666.com/1823.html',
            updated: '2026-12-04',
          ),
          OnlineFixEntry(
            title: '远征计划：支持多人合作的联机补丁与安装说明',
            url: 'https://www.onlinefix666.com/1824.html',
            version: '2.4.1',
          ),
        ],
        page: page,
        pages: 1,
      );

  @override
  Future<OnlineFix666Detail> details(String url) async =>
      const OnlineFix666Detail(
        entry: OnlineFixEntry(
          title: '双人成行 / It Takes Two 联机补丁',
          url: _articleUrl,
          version: '1.0.0',
        ),
        instructions:
            '将补丁解压到游戏目录，启动 Steam 后运行游戏。\n'
            '所有玩家需要使用相同版本，联机前请先阅读来源页面的安装说明。',
        links: [
          OnlineFix666Link(label: '百度网盘', url: _driveUrl, accessCode: 'abcd'),
          OnlineFix666Link(
            label: '夸克网盘',
            url: 'https://www.onlinefix666.com/dl/quark/1822/',
          ),
        ],
      );
}

class _Services {
  _Services(AppPaths paths) {
    settings = SettingsStore(paths);
    luaLibrary = LibraryService(paths: paths, settings: settings);
    tools = ToolsService(paths: paths, settings: settings, library: luaLibrary);
    online = OnlineFixService(paths: paths);
    cloud = _CloudSource();
    library = PatchLibrary(
      paths: paths,
      onlineFix: online,
      onlineFix666: cloud,
    );
    patching = PatchingService(paths: paths, settings: settings);
  }

  final tasks = TaskCenter();
  late final SettingsStore settings;
  late final ToolsService tools;
  late final LibraryService luaLibrary;
  late final OnlineFixService online;
  late final _CloudSource cloud;
  late final PatchLibrary library;
  late final PatchingService patching;

  void dispose() {
    library.dispose();
    cloud.close();
    online.dispose();
    patching.dispose();
    tools.dispose();
    luaLibrary.dispose();
    settings.dispose();
    tasks.dispose();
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

Element _keyed(String key) =>
    _elements().singleWhere((element) => element.widget.key == ValueKey(key));

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _require(bool condition, String name) {
  _assertions[name] = condition;
  if (!condition) throw StateError(name);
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

Widget _app(_Services services) => TestApp(
  navigatorKey: _navigatorKey,
  theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  scrollBehavior: const ui.BaseScrollBehavior(),
  builder: (context, child) => ValueListenableBuilder<double>(
    valueListenable: _textScale,
    child: child,
    builder: (context, scale, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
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
  ),
  home: TestPage(
    child: Column(
      children: [
        const appui.WindowHeader(),
        Expanded(
          child: GamePatchDownloadPage(
            tasks: services.tasks,
            tools: services.tools,
            library: services.library,
            patching: services.patching,
          ),
        ),
      ],
    ),
  ),
);

void _checkList(String size) {
  _require(
    _elements().any((element) => element.widget is OnlineFix666View),
    '$size-production-cloud-source-rendered',
  );
  final sources = _elements().singleWhere(
    (element) => element.widget is ui.SegmentedControl<PatchAcquisitionSource>,
  );
  final sourceRect = _rect(sources);
  final firstRow = _rect(_keyed('online-fix-$_articleUrl'));
  _require(
    sourceRect.top >= appui.windowHeaderHeight + ui.pageToolbarHeight &&
        firstRow.top >= sourceRect.bottom,
    '$size-source-and-list-below-toolbar',
  );
  _require(
    !_elements().any(
      (element) =>
          element.widget.key == const ValueKey('patch-onlinefix-popular'),
    ),
    '$size-no-unsupported-popular-feed',
  );
}

Future<void> _openDetail(String size) async {
  (_keyed('online-fix-$_articleUrl').widget as ui.DecorationListItem)
      .onPressed!();
  await _settle();
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  final link = _keyed('online-fix-666-link-$_driveUrl');
  await Scrollable.ensureVisible(link, alignment: .5);
  await _settle(150);
  final sheetRect = _rect(sheet);
  final linkRect = _rect(link);
  _require(
    sheetRect.contains(linkRect.topLeft) &&
        sheetRect.contains(linkRect.bottomRight - const Offset(.1, .1)),
    '$size-cloud-action-inside-sheet',
  );
  _require(
    _elements().any(
      (element) =>
          element.widget.key ==
          const ValueKey('online-fix-666-code-$_driveUrl'),
    ),
    '$size-access-code-action-available',
  );
  final labels = _elements()
      .map((element) => element.widget)
      .whereType<ui.TonalButton>()
      .map((button) => button.label);
  final texts = localizationsFor('zh');
  _require(
    !labels.contains(texts.downloadOnly) &&
        !labels.contains(texts.patchDownloadAndInstall),
    '$size-no-direct-download-or-install-action',
  );
}

Future<void> _runScenario(_Services services) async {
  final selector = _elements()
      .map((element) => element.widget)
      .whereType<ui.SegmentedControl<PatchAcquisitionSource>>()
      .single;
  _require(selector.segments.length == 3, 'three-patch-sources-available');
  selector.onChanged(PatchAcquisitionSource.onlineFix666);
  await _settle();
  _checkList('1280');
  await _capture('01-onlinefix666-list-1280');
  await _openDetail('1280');
  await _capture('02-onlinefix666-cloud-links-1280');
  _navigatorKey.currentState!.pop();
  await _settle();

  await windowManager.setSize(const Size(760, 560));
  _textScale.value = 1.5;
  await _settle();
  _checkList('760-large-text');
  await _capture('03-onlinefix666-list-large-text-760');
  await _openDetail('760-large-text');
  await _capture('04-onlinefix666-cloud-links-large-text-760');
  _require(services.tasks.tasks.isEmpty, 'no-download-or-install-task');
  _require(
    (await services.library.downloads.load()).isEmpty,
    'patch-inventory-remains-empty',
  );
  _require(_networkAttempts.isEmpty, 'no-network-attempts');
  _require(_errors.isEmpty, 'no-rendering-errors');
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
  final deadline = Timer(const Duration(seconds: 60), () => exit(124));
  _Services? services;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    services = _Services(paths);
    await services.settings.set('language', 'zh');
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
    await _runScenario(services);
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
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
        'networkAttempts': _networkAttempts,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
      }),
    );
    deadline.cancel();
    exit(code);
  }
}
