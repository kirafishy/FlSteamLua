import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline rendering of the production Goldberg page while generation is pending.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_settings.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_sheet.dart';
import 'package:fl_steam_lua/features/patching/goldberg_local_context.dart';
import 'package:fl_steam_lua/features/patching/goldberg_settings_page.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_protocol_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _tasks = TaskCenter();
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, Object?>{};
late Directory _output;
late Directory _game;
late GoldbergGameSettingsService _service;
late _Generator _generator;
var _networkAttempts = 0;

const _appId = 123456;
const _gameName = '离线游戏配置';
const _generatedFile = 'supported_languages.txt';
const _generatedResult = GoldbergGameInfoResult(
  files: {_generatedFile: 'english\nschinese\n'},
  assets: {},
  parts: [
    GoldbergInfoPart(
      GoldbergInfoKind.application,
      GoldbergInfoStatus.complete,
      1,
    ),
  ],
);

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _networkAttempts++;
    throw StateError('Goldberg overlay fixture must remain offline');
  }
}

class _Generator extends GoldbergGameInfoService {
  _Generator({
    required super.settings,
    required super.steam,
    required super.client,
  });

  final gate = Completer<GoldbergGameInfoResult>();
  int calls = 0;

  @override
  Future<GoldbergGameInfoResult> generate(
    int appId, {
    String language = 'english',
    GoldbergLocalContext? localContext,
    TaskContext? task,
  }) async {
    calls++;
    _require(
      appId == _appId && localContext?.gameDirectory == _game.path,
      'generator-receives-isolated-game-context',
    );
    task!.reportProgress(localizationsFor('zh').goldbergGenerateSchema, .4);
    final result = await gate.future;
    task.checkCancelled();
    return result;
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

bool _hasKey(String key) =>
    _elements().any((element) => element.widget.key == ValueKey(key));

Element _keyed(String key) =>
    _elements().singleWhere((element) => element.widget.key == ValueKey(key));

Element _ofType<T extends Widget>() =>
    _elements().singleWhere((element) => element.widget is T);

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

List<double> _bounds(Rect rect) => [
  rect.left,
  rect.top,
  rect.width,
  rect.height,
];

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle([int milliseconds = 450]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _until(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Fixture wait timed out');
    }
    await _settle(50);
  }
}

void _generate() =>
    (_keyed('goldberg-generate-info').widget as IconButton).onPressed!();

Future<void> _closeGenerationSheet() async {
  Navigator.of(_ofType<GoldbergGenerationSheet>()).pop();
  await _settle();
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
  await File(p.join(_output.path, '$name.png')).writeAsBytes(
    bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    flush: true,
  );
  image.dispose();
  _captures.add('$name.png');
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
          child: GoldbergGameSettingsPage(
            service: _service,
            gameDirectory: _game.path,
            gameName: _gameName,
            gameAppId: _appId,
            knownGames: [
              GameEntry(
                appId: _appId,
                name: _gameName,
                installPath: _game.path,
              ),
            ],
            configurationLocations: [_game.path],
            preferredLanguage: 'english',
            infoGenerator: _generator,
            tasks: _tasks,
          ),
        ),
      ],
    ),
  ),
);

void _checkOverlay(String prefix) {
  final element = _keyed('goldberg-generating-overlay');
  final overlay = _rect(element);
  final content = _elements(element);
  final texts = localizationsFor('zh');
  final spinner = content.singleWhere(
    (entry) => entry.widget is ui.ActivityIndicator,
  );
  final paragraphs = [
    for (final label in [
      texts.goldbergGeneratingInfo,
      texts.goldbergGenerationLeavePageWarning,
    ])
      content.singleWhere(
        (entry) => entry.widget is Text && (entry.widget as Text).data == label,
      ),
  ];
  _require(
    element.widget is flapp.FileDropOverlay,
    '$prefix-reuses-shared-overlay',
  );
  for (var index = 0; index < paragraphs.length; index++) {
    final bounds = _rect(paragraphs[index]);
    final paragraph = paragraphs[index].findRenderObject()! as RenderParagraph;
    _require(
      !paragraph.didExceedMaxLines &&
          overlay.contains(bounds.topLeft) &&
          overlay.contains(bounds.bottomRight),
      '$prefix-message-$index-visible-and-unclipped',
    );
  }
  _require(
    overlay.contains(_rect(spinner).center) && _rect(spinner).width > 0,
    '$prefix-shared-loading-circle-visible',
  );
  _require(
    !_hasKey('goldberg-generation-sheet') &&
        _tasks.tasks.single.status == TaskStatus.running &&
        !_tasks.tasks.single.cancellationRequested &&
        !_generator.gate.isCompleted,
    '$prefix-generation-continues-with-sheet-closed',
  );
  _require(
    (_keyed('goldberg-generate-info').widget as IconButton).onPressed != null &&
        (_keyed('goldberg-manager-save').widget as IconButton).onPressed ==
            null,
    '$prefix-progress-can-reopen-and-save-is-blocked',
  );
  _geometry[prefix] = {
    'overlay': _bounds(overlay),
    'spinner': _bounds(_rect(spinner)),
    'message': _bounds(_rect(paragraphs[0])),
    'description': _bounds(_rect(paragraphs[1])),
    'generateAction': _bounds(_rect(_keyed('goldberg-generate-info'))),
  };
  _require(_errors.isEmpty, '$prefix-no-rendering-errors');
}

void _checkCategory(String category, String prefix, {required bool selected}) {
  final element = _keyed('goldberg-category-$category');
  final card = element.widget as ui.Card;
  final button = _elements(element)
      .map((entry) => entry.widget)
      .whereType<FilledButton>()
      .single;
  final colors = Theme.of(element).colorScheme;
  final background = selected
      ? colors.primary
      : ui.SurfaceScope.of(element).next.colorOf(colors);
  _require(
    card.isSelected == selected &&
        card.fillsSelection &&
        card.shape == ui.AppShape.full &&
        card.padding == const EdgeInsets.symmetric(horizontal: 14) &&
        (_rect(element).height - ui.TonalButtonSize.section.button).abs() < .5,
    '$prefix-$category-reuses-log-filter-capsule',
  );
  _require(
    button.style!.backgroundColor!.resolve({}) == background &&
        button.style!.foregroundColor!.resolve({}) ==
            (selected ? colors.onPrimary : colors.onSurfaceVariant),
    '$prefix-$category-shared-selected-and-unselected-colors',
  );
  _geometry['$prefix-category-$category'] = _bounds(_rect(element));
}

Element _categoryList() =>
    _elements(_ofType<GoldbergGameSettingsPage>()).singleWhere(
      (element) =>
          element.widget is ListView &&
          (element.widget as ListView).scrollDirection == Axis.horizontal,
    );

ScrollableState _categoryScroll() =>
    _elements(_categoryList())
        .whereType<StatefulElement>()
        .map((element) => element.state)
        .whereType<ScrollableState>()
        .first;

Future<void> _scenario() async {
  await _until(
    () =>
        _hasKey('goldberg-generate-info') &&
        (_keyed('goldberg-generate-info').widget as IconButton).onPressed !=
            null,
  );
  _generate();
  await _until(
    () => _hasKey('goldberg-generation-sheet') && _generator.calls == 1,
  );
  await _settle();
  final sheet =
      _ofType<GoldbergGenerationSheet>().widget as GoldbergGenerationSheet;
  final task = _tasks.tasks.single;
  await _closeGenerationSheet();
  _checkOverlay('wide-1280');
  await _capture('01-goldberg-generating-overlay-1280');

  _generate();
  await _settle();
  final reopened =
      _ofType<GoldbergGenerationSheet>().widget as GoldbergGenerationSheet;
  _require(
    identical(reopened.result, sheet.result) &&
        identical(reopened.task, task) &&
        _generator.calls == 1,
    'toolbar-reopens-the-same-running-generation',
  );
  await _closeGenerationSheet();
  _textScale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle(700);
  _checkOverlay('large-text-760');
  await _capture('02-goldberg-generating-overlay-large-text-760');

  _generator.gate.complete(_generatedResult);
  await sheet.result;
  await _until(() => !_hasKey('goldberg-generating-overlay'));
  await _settle();
  _require(
    task.status == TaskStatus.succeeded,
    'generation-completes-successfully',
  );
  _require(
    (_keyed('goldberg-manager-save').widget as IconButton).onPressed != null,
    'completed-page-can-save-the-generated-draft',
  );
  _require(
    !await File(p.join(_game.path, 'steam_settings', _generatedFile)).exists(),
    'generation-does-not-save-the-draft-automatically',
  );
  _require(_errors.isEmpty, 'completed-page-has-no-rendering-errors');
  _checkCategory('main', 'large-text-760', selected: true);
  _checkCategory('user', 'large-text-760', selected: false);
  await _capture('03-goldberg-generation-completed-760');

  (_keyed('goldberg-category-user').widget as ui.Card).onPressed!();
  await _settle();
  _checkCategory('user', 'large-text-760-user', selected: true);
  _checkCategory('main', 'large-text-760-user', selected: false);
  _require(
    (_keyed('goldberg-document-info').widget as ui.Tooltip).message.contains(
      '\nconfigs.user.ini\n',
    ),
    'category-press-opens-the-corresponding-user-document',
  );

  _textScale.value = 1;
  await _settle();
  final scroll = _categoryScroll();
  _require(
    scroll.position.maxScrollExtent > 0,
    'category-list-overflows-horizontally',
  );
  scroll.position.jumpTo(scroll.position.maxScrollExtent);
  await _settle();
  _require(
    scroll.position.pixels > 0,
    'category-list-scrolls-to-later-categories',
  );
  (_keyed('goldberg-category-metadata').widget as ui.Card).onPressed!();
  await _settle();
  _checkCategory('metadata', 'normal-text-760', selected: true);
  _checkCategory('network', 'normal-text-760', selected: false);
  _require(
    _rect(_categoryList())
            .contains(_rect(_keyed('goldberg-category-metadata')).center) &&
        (_keyed('goldberg-document-info').widget as ui.Tooltip).message
            .contains('\nsupported_languages.txt\n'),
    'scrolled-category-remains-visible-and-opens-its-generated-document',
  );
  _require(
    !await File(p.join(_game.path, 'steam_settings', _generatedFile))
            .exists() &&
        (_keyed('goldberg-manager-save').widget as IconButton).onPressed !=
            null,
    'category-navigation-preserves-the-unsaved-generated-draft',
  );
  _require(_errors.isEmpty, 'category-capsules-have-no-rendering-errors');
  await _capture('04-goldberg-category-capsules-scrolled-760');
  _require(_networkAttempts == 0, 'no-network-or-steam-requests');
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
  SteamProtocolService? steam;
  MockClient? client;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'zh');
    _game = await Directory(p.join(_output.path, 'fixture', 'game'))
        .create(recursive: true);
    final config = await Directory(p.join(_game.path, 'steam_settings'))
        .create();
    for (final entry in {
      'steam_appid.txt': '$_appId\n',
      'configs.main.ini': '[main::general]\nsteam_deck=0\n',
      'configs.user.ini':
          '[user::general]\naccount_name=本机玩家\nlanguage=english\n',
    }.entries) {
      await File(p.join(config.path, entry.key))
          .writeAsString(entry.value, encoding: utf8);
    }
    _service = GoldbergGameSettingsService(
      packageTemplateDirectory: p.join(_output.path, 'fixture', 'templates'),
    );
    client = MockClient((request) async {
      _networkAttempts++;
      throw StateError('Unexpected fixture request ${request.url}');
    });
    steam = SteamProtocolService(
      paths: paths,
      settings: settings,
      httpClient: client,
    );
    _generator = _Generator(settings: settings, steam: steam, client: client);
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
    await _scenario();
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    if (steam != null) {
      if (!_generator.gate.isCompleted) {
        _generator.gate.complete(_generatedResult);
      }
      await _tasks.cancelAndWait();
      _generator.close();
    }
    steam?.dispose();
    settings?.dispose();
    client?.close();
    _tasks.dispose();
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
