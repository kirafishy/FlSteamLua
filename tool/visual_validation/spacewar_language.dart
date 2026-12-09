import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline Windows rendering of the production Spacewar language controls.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/tools/online/online_pages.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _hostKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _openedUris = <Uri>[];
late Directory _output;
late LibraryService _library;
late File _manifest;
var _networkAttempts = 0;

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _networkAttempts++;
    throw StateError('Spacewar language fixture must not access the network');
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

Element get _languageRow => _elements().singleWhere(
  (element) =>
      element.widget is flapp.ListItem<String> &&
      element.widget.key == const ValueKey('spacewar-language'),
);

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

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

bool _contains(Rect outer, Rect inner) =>
    inner.left >= outer.left - .5 &&
    inner.top >= outer.top - .5 &&
    inner.right <= outer.right + .5 &&
    inner.bottom <= outer.bottom + .5;

Widget _app() => TestApp(
  theme: appui.buildAppTheme(),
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
  home: Builder(
    key: _hostKey,
    builder: (context) => TestPage(
      child: Column(
        children: [
          const appui.WindowHeader(),
          Expanded(
            child: flapp.AppScaffold(
              title: context.l10n.steamGames,
              body: ListView(
                padding: const EdgeInsets.fromLTRB(
                  24,
                  flapp.pageContentTopInset,
                  24,
                  24,
                ),
                children: [
                  ui.generateSection(
                    items: [
                      ui.DecorationListItem(
                        leading: const ui.GlyphIcon(
                          flapp.AppGlyphs.connections,
                        ),
                        title: Text(context.l10n.spacewar480),
                        onPressed: () =>
                            showSpacewarSetupSheet(context, library: _library),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);

Future<void> _checkLanguageRow(String prefix) async {
  final row = _languageRow;
  await Scrollable.ensureVisible(row, alignment: .5);
  await _settle(150);
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  final viewport = _captureKey.currentContext!.findRenderObject()! as RenderBox;
  final rowRect = _rect(row);
  final sheetRect = _rect(sheet);
  final button = _elements(row)
      .singleWhere((element) => element.widget is TextButton);
  _require(
    (sheetRect.right - viewport.size.width).abs() < 1 && sheetRect.width <= 560,
    '$prefix-shared-right-side-sheet',
  );
  _require(
    _contains(sheetRect, rowRect) && _contains(rowRect, _rect(button)),
    '$prefix-language-row-and-selector-fit',
  );
  _require(
    rowRect.top >= sheetRect.top + flapp.SideSheetScaffold.headerHeight,
    '$prefix-language-row-clears-floating-header',
  );
  _require(_errors.isEmpty, '$prefix-no-rendering-errors');
}

Future<void> _runScenario() async {
  unawaited(
    showSpacewarSetupSheet(_hostKey.currentContext!, library: _library),
  );
  await _settle();
  await _checkLanguageRow('initial');
  _require(
    _elements(_languageRow).any(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data ==
              _hostKey.currentContext!.l10n.patchLanguageEnglish,
    ),
    'initial-language-loads-english-from-existing-manifest',
  );
  await _capture('01-spacewar-language-1280');

  final install = _elements().firstWhere(
    (element) => element.widget.key == const ValueKey('spacewar-install'),
  );
  final installRow = _elements(install)
      .map((element) => element.widget)
      .whereType<ui.DecorationListItem>()
      .single;
  _require(installRow.onPressed != null, 'spacewar-install-action-enabled');
  final manifestBeforeInstall = await _manifest.readAsString();
  installRow.onPressed!();
  await _settle();
  _require(
    _openedUris.length == 1 &&
        _openedUris.single.toString() == 'steam://install/480',
    'spacewar-install-requests-exact-steam-install-uri',
  );
  _require(
    await _manifest.readAsString() == manifestBeforeInstall,
    'spacewar-install-preserves-language-manifest',
  );

  final button = _elements(_languageRow)
      .map((element) => element.widget)
      .whereType<TextButton>()
      .single;
  _require(button.onPressed != null, 'installed-language-selector-enabled');
  button.onPressed!();
  await _settle();
  final menu = _elements().singleWhere(
    (element) => element.widget is ui.PopupMenu,
  );
  final items = (menu.widget as ui.PopupMenu).items;
  final texts = _hostKey.currentContext!.l10n;
  _require(
    [
      texts.patchLanguageSimplifiedChinese,
      texts.patchLanguageTraditionalChinese,
      texts.patchLanguageEnglish,
      texts.patchLanguageJapanese,
    ].every((label) => items.any((item) => item.label == label)),
    'common-language-presets-present',
  );
  _require(
    items
            .singleWhere((item) => item.label == texts.patchLanguageEnglish)
            .checked ==
        true,
    'current-language-is-checked',
  );
  await _capture('02-spacewar-language-menu-1280');
  final chinese = items.singleWhere(
    (item) => item.label == texts.patchLanguageSimplifiedChinese,
  );
  Navigator.of(menu).pop();
  chinese.onPressed!();
  await _settle();
  final appState = Kv1.parse(await _manifest.readAsString())['AppState'];
  _require(
    appState['UserConfig']['language'] == 'schinese' &&
        appState['MountedConfig']['language'] == 'schinese',
    'language-selection-updates-both-manifest-configurations',
  );
  _require(
    appState['buildid'] == '123456' &&
        appState['UserConfig']['fixture'] == 'user-setting' &&
        appState['MountedConfig']['fixture'] == 'mounted-setting',
    'language-save-preserves-unrelated-manifest-values',
  );
  _require(
    _elements(_languageRow).any(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data == texts.patchLanguageSimplifiedChinese,
    ),
    'selected-language-reflects-saved-value',
  );
  await _capture('03-spacewar-language-schinese-1280');

  _textScale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle();
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  final list = _elements(sheet)
      .singleWhere((element) => element.widget is ListView);
  // The first scrollable belongs to ListView; SelectableText has nested ones.
  final scrollable = _elements(list)
      .whereType<StatefulElement>()
      .map((element) => element.state)
      .whereType<ScrollableState>()
      .first;
  scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
  await _settle();
  await _checkLanguageRow('large-text-760');
  await _capture('04-spacewar-language-large-text-760');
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
  final deadline = Timer(const Duration(seconds: 40), () => exit(124));
  SettingsStore? settings;
  LibraryService? library;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'zh');
    final steam = p.join(_output.path, 'fixture', 'Steam');
    await settings.set('steamPath', steam);
    _manifest = File(p.join(steam, 'steamapps', 'appmanifest_480.acf'));
    await _manifest.parent.create(recursive: true);
    await _manifest.writeAsString(
      Kv1.stringify({
        'AppState': {
          'appid': '480',
          'name': 'Spacewar',
          'installdir': 'Spacewar',
          'StateFlags': '4',
          'buildid': '123456',
          'UserConfig': {'language': 'english', 'fixture': 'user-setting'},
          'MountedConfig': {
            'language': 'english',
            'fixture': 'mounted-setting',
          },
        },
      }),
    );
    await Directory(p.join(steam, 'steamapps', 'common', 'Spacewar'))
        .create(recursive: true);
    library = LibraryService(
      paths: paths,
      settings: settings,
      processRunner: (command, arguments) async => ProcessResult(1, 0, '', ''),
      processSnapshotReader: () async => [],
      uriOpener: (uri) async {
        _openedUris.add(uri);
        return true;
      },
    );
    _library = library;
    await library.scan();
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 900),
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
    await _settle();
    await _runScenario();
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    library?.dispose();
    settings?.dispose();
    HttpOverrides.global = previousOverrides;
    _textScale.dispose();
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'networkAttempts': _networkAttempts,
        'openedUris': _openedUris.map((uri) => uri.toString()).toList(),
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
      }),
    );
    deadline.cancel();
    exit(code);
  }
}
