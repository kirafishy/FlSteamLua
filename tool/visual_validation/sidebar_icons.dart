import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;

// Offline rendering of the production sidebar's expanded and compact icons.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

final _captureKey = GlobalKey();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
late Directory _output;
var _networkAttempts = 0;

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      _networkAttempts++;
      throw StateError('Sidebar icon fixture must remain offline');
    };
    return client;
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

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle() async {
  await Future<void>.delayed(const Duration(milliseconds: 650));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

void _checkSidebar(
  String state, {
  required bool expanded,
  bool familySelected = false,
}) {
  final sidebar = _elements().singleWhere(
    (element) => element.widget is ui.NavigationSidebar,
  );
  final nodes = _elements(sidebar);
  final family = nodes.singleWhere(
    (element) => element.widget.key == const ValueKey('家庭共享'),
  );
  _require(
    _elements(family).any(
      (element) =>
          element.widget is ui.AnimatedGlyph &&
          (element.widget as ui.AnimatedGlyph).glyph ==
              flapp.AppGlyphs.account &&
          (element.widget as ui.AnimatedGlyph).filled == familySelected,
    ),
    '$state-family-uses-${familySelected ? 'filled' : 'outlined'}-groups-icon',
  );
  final navigation = sidebar.widget as ui.NavigationSidebar;
  final familyIndex = navigation.destinations.indexWhere(
    (destination) => destination.label == '家庭共享',
  );
  _require(
    (navigation.selectedIndex == familyIndex) == familySelected,
    '$state-family-selection-matches-the-rendered-icon',
  );
  final task = nodes.singleWhere(
    (element) =>
        element.widget is flapp.SidebarFooterButton &&
        (element.widget as flapp.SidebarFooterButton).label == '任务',
  );
  _require(
    _elements(task).any(
      (element) =>
          element.widget is ui.GlyphIcon &&
          (element.widget as ui.GlyphIcon).glyph == flapp.AppGlyphs.logs,
    ),
    '$state-tasks-uses-the-existing-log-glyph',
  );
  final box = sidebar.findRenderObject()! as RenderBox;
  _require(
    expanded ? box.size.width > 150 : box.size.width < 80,
    '$state-sidebar-has-the-requested-width',
  );
  _require(_errors.isEmpty, '$state-no-render-errors');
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
  final deadline = Timer(const Duration(seconds: 35), () => exit(124));
  AppServices? services;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    services = AppServices(paths);
    final steam = await Directory(p.join(_output.path, 'fixture', 'Steam'))
        .create(recursive: true);
    for (final entry in <String, Object>{
      'steamPath': steam.path,
      'language': 'zh',
      'theme': 'light',
      'themeFollowSystem': false,
      'quickStartDismissed': true,
      'sidebarExpanded': true,
      'autoCheckUpdates': false,
      'autoCheckKernelUpdate': false,
      'autoCheckCloudPluginUpdate': false,
      'autoLibraryRefresh': false,
    }.entries) {
      await services.settings.set(entry.key, entry.value);
    }
    // Match shell_test: omit initialize so no monitoring, scanning or checks run.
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
    runApp(
      RepaintBoundary(
        key: _captureKey,
        child: ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services)],
          child: const FlSteamLuaApp(),
        ),
      ),
    );
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle();
    _checkSidebar('expanded', expanded: true);
    await _capture('01-sidebar-icons-expanded');
    await services.settings.set('sidebarExpanded', false);
    await _settle();
    _checkSidebar('compact', expanded: false);
    await _capture('02-sidebar-icons-compact');
    await services.settings.set('sidebarExpanded', true);
    await _settle();
    final navigation =
        _elements()
                .singleWhere(
                  (element) => element.widget is ui.NavigationSidebar,
                )
                .widget
            as ui.NavigationSidebar;
    navigation.onSelected(
      navigation.destinations.indexWhere(
        (destination) => destination.label == '家庭共享',
      ),
    );
    await _settle();
    _checkSidebar('expanded-selected', expanded: true, familySelected: true);
    await _capture('03-sidebar-icons-family-selected');
    _require(_networkAttempts == 0, 'no-network-attempts');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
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
