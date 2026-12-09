// Offline rendering of the production store, including its refresh transition.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/store/store_page.dart';
import 'package:fl_steam_lua/features/store/store_service.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

const _coverUrl = 'https://fixture.invalid/store-cover.png';
final _captureKey = GlobalKey();
final _pageKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, List<double>>{};
final _networkAttempts = <String>[];
late Directory _output;
_FixtureStore? _service;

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
    throw StateError('Unexpected network request in store fixture: $call');
  }
}

class _FixtureStore extends StoreService {
  _FixtureStore(SettingsStore settings)
    : super(
        settings: settings,
        client: MockClient((request) async {
          _networkAttempts.add(request.url.toString());
          throw StateError('Unexpected store fixture request: ${request.url}');
        }),
      );

  Completer<StorePageResult>? refresh;
  var searches = 0;

  StorePageResult result({bool refreshed = false}) => StorePageResult(
    items: [
      for (var index = 0; index < 25; index++)
        StoreGame(
          appId: (refreshed ? 20000 : 10000) + index,
          name: '${refreshed ? '更新后的游戏' : '商店游戏'} ${index + 1}',
          headerImage: _coverUrl,
          priceText: '¥ ${(index + 1) * 18}.00',
          type: index == 2 ? 'dlc' : 'game',
        ),
    ],
    totalCount: 250,
    nextOffset: 25,
    hasMore: true,
  );

  @override
  Future<StorePageResult> search(
    String query, {
    StoreCategory category = StoreCategory.popular,
    int offset = 0,
    int count = 25,
    Future<void>? cancelled,
  }) async {
    searches++;
    if (offset != 0) {
      throw StateError(
        'The visible store fixture should not load another page',
      );
    }
    return refresh?.future ?? result();
  }

  @override
  Future<Map<int, String>> typesForIds(
    Iterable<int> appIds, {
    Future<void>? cancelled,
  }) async => const {};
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

Element _ofType<T extends Widget>() =>
    _elements().singleWhere((element) => element.widget is T);

bool _hasKey(String key) =>
    _elements().any((element) => element.widget.key == ValueKey(key));

bool _loadingBarIsPainting() {
  final bar = _ofType<ui.LoadingBar>();
  return _elements(bar).any((element) => element.widget is CustomPaint);
}

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

void _remember(String key, Rect rect) {
  _geometry[key] = [rect.left, rect.top, rect.width, rect.height];
}

Future<void> _frame([int milliseconds = 100]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _waitForCard(int appId) async {
  for (var attempt = 0; attempt < 35; attempt++) {
    await _frame();
    if (_hasKey('store-card-$appId')) return;
  }
  _require(false, 'store-result-$appId-arrives');
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final data = await image.toByteData(format: graphics.ImageByteFormat.png);
    await File(p.join(_output.path, '$name.png')).writeAsBytes(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
    _captures.add('$name.png');
  } finally {
    image.dispose();
  }
}

void _checkGeometry(String sample, int appId) {
  final page = _rect(_ofType<StorePage>());
  final toolbar = _rect(_ofType<flapp.ToolbarSearchBar>());
  final search = _rect(_keyed('toolbar-search-button'));
  final card = _rect(_keyed('store-card-$appId'));
  final cover = _keyed('store-card-image-$appId').widget as ClipRRect;
  final capsule = _rect(_ofType<flapp.PageProgressCapsule>());
  final group = _ofType<ui.TonalButtonGroup>();
  final groupBounds = _rect(group);
  for (final (name, bounds) in [
    ('page', page),
    ('toolbar', toolbar),
    ('search', search),
    ('first-card', card),
    ('capsule', capsule),
    ('action-group', groupBounds),
  ]) {
    _remember('$sample-$name', bounds);
  }
  final bodyTopGap = card.top - toolbar.bottom;
  _geometry['$sample-body-top'] = [
    page.top,
    toolbar.top,
    toolbar.bottom,
    card.top,
    bodyTopGap,
  ];
  _require(
    toolbar.width > 0 && toolbar.height > 0,
    '$sample-toolbar-has-layout',
  );
  _require(
    search.width > 0 &&
        search.height > 0 &&
        groupBounds.contains(search.center),
    '$sample-search-control-is-laid-out-in-action-group',
  );
  final gap = card.top - toolbar.bottom;
  _require(
    card.width > 0 && card.height > 0 && gap >= 0,
    '$sample-first-card-is-visible-below-toolbar',
  );
  _require(
    cover.borderRadius ==
        const BorderRadius.only(
          topLeft: Radius.circular(ui.AppCorner.listGroup),
          bottomLeft: Radius.circular(ui.AppCorner.listGroup),
        ),
    '$sample-first-card-cover-keeps-rounded-leading-corners',
  );
  _require(
    capsule.width > 0 &&
        capsule.height > 0 &&
        capsule.width > capsule.height &&
        capsule.bottom <= page.bottom,
    '$sample-page-capsule-is-visible-inside-page',
  );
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
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: flapp.StatusManager(child: child!),
    ),
  ),
  home: TestPage(
    child: Column(
      children: [
        const appui.WindowHeader(),
        Expanded(
          child: StorePage(
            key: _pageKey,
            service: _service!,
            onOpenGame: (_) => throw StateError('Unexpected game navigation'),
            onAddGame: (_) async {},
            onDirectEntry: () =>
                throw StateError('Unexpected direct entry navigation'),
          ),
        ),
      ],
    ),
  ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await _output.create(recursive: true);
  HttpOverrides.global = _OfflineOverrides();
  FlutterError.onError = (details) => _errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  final deadline = Timer(const Duration(seconds: 30), () => exit(124));
  SettingsStore? settings;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'store'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'zh');
    await settings.set('coverCdn', 'direct');
    final image = await rootBundle.load('assets/branding/app.png');
    final digest = sha256.convert(utf8.encode(_coverUrl));
    final cover = File(paths.file('cache/covers/network-$digest.img'));
    await cover.parent.create(recursive: true);
    await cover.writeAsBytes(
      image.buffer.asUint8List(image.offsetInBytes, image.lengthInBytes),
      flush: true,
    );
    _service = _FixtureStore(settings);
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 850),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _waitForCard(10000);
    await _frame(550);
    _checkGeometry('wide', 10000);
    await _capture('01-store-wide');

    final before = _rect(_keyed('store-card-10000'));
    final service = _service!;
    final pending = service.refresh = Completer<StorePageResult>();
    (_keyed('store-refresh').widget as flapp.DashboardIconButton).onPressed!();
    await _frame(120);
    _require(
      !pending.isCompleted && _hasKey('store-card-10000'),
      'refresh-keeps-existing-results-visible-while-request-pends',
    );
    _require(
      _rect(_keyed('store-card-10000')) == before,
      'refresh-keeps-existing-card-position',
    );
    _require(service.searches == 2, 'refresh-does-not-start-load-more');
    _require(
      _loadingBarIsPainting(),
      'refresh-pending-shows-toolbar-loading-bar',
    );
    _checkGeometry('refresh-pending', 10000);
    await _capture('02-store-refresh-pending');

    pending.complete(service.result(refreshed: true));
    await _waitForCard(20000);
    await _frame(450);
    _require(!_hasKey('store-card-10000'), 'refresh-replaces-old-results');
    _require(
      !_loadingBarIsPainting(),
      'refresh-complete-hides-toolbar-loading-bar',
    );
    _checkGeometry('refreshed', 20000);
    await _capture('03-store-refreshed');

    _textScale.value = 1.5;
    await windowManager.setSize(const Size(760, 560));
    await _frame(650);
    _checkGeometry('narrow-large-text', 20000);
    await _capture('04-store-narrow-large-text');
    _require(_networkAttempts.isEmpty, 'fixture-performs-no-network-requests');
    _require(_errors.isEmpty, 'no-render-errors');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _frame(40);
    _service?.dispose();
    settings?.dispose();
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'assertions': _assertions,
        'captures': _captures,
        'errors': _errors,
        'geometry': _geometry,
        'networkAttempts': _networkAttempts,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
        'limitations': [
          'Refresh uses the production callback with an offline service; no real store request or desktop input.',
        ],
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
