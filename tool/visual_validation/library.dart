// Offline Windows rendering of the production Lua library and game cards.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/library_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/game_card.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

final _captureKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _sidebarExpanded = ValueNotifier<bool>(true);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _networkAttempts = <String>[];
late Directory _output;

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
    throw StateError('Unexpected network access in library fixture: $call');
  }
}

class _FixtureLibrary extends LibraryService {
  _FixtureLibrary(AppPaths paths, SettingsStore settings)
    : super(
        paths: paths,
        settings: settings,
        processSnapshotReader: () async => [],
      );

  List<GameEntry> entries = [];

  @override
  List<GameEntry> get games => entries;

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

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

bool _contains(Rect outer, Rect inner) =>
    inner.left >= outer.left - .5 &&
    inner.top >= outer.top - .5 &&
    inner.right <= outer.right + .5 &&
    inner.bottom <= outer.bottom + .5;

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

Future<void> _seedCover(AppPaths paths, GameEntry game, int index) async {
  const size = Size(640, 360);
  const palettes = [
    (Color(0xff172554), Color(0xff7c3aed), Color(0xfffbbf24)),
    (Color(0xff063b35), Color(0xff119e87), Color(0xffd9f99d)),
    (Color(0xff422006), Color(0xffc2410c), Color(0xffffedd5)),
    (Color(0xff312e81), Color(0xff9d174d), Color(0xfffbcfe8)),
    (Color(0xff0c4a6e), Color(0xff0284c7), Color(0xffbae6fd)),
    (Color(0xff3f3f46), Color(0xffa16207), Color(0xfffde68a)),
  ];
  final palette = palettes[index % palettes.length];
  final recorder = graphics.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [palette.$1, palette.$2],
      ).createShader(Offset.zero & size),
  );
  canvas.drawCircle(
    Offset(480 - index * 15, 98 + index * 5),
    48,
    Paint()..color = palette.$3.withValues(alpha: .9),
  );
  for (var layer = 0; layer < 3; layer++) {
    final ridge = Path()
      ..moveTo(0, 235 + layer * 35)
      ..lineTo(105, 138 + layer * 40)
      ..lineTo(220, 230 + layer * 20)
      ..lineTo(335, 125 + layer * 35)
      ..lineTo(495, 238 + layer * 25)
      ..lineTo(640, 160 + layer * 35)
      ..lineTo(640, 360)
      ..lineTo(0, 360)
      ..close();
    canvas.drawPath(
      ridge,
      Paint()..color = palette.$1.withValues(alpha: .45 + layer * .2),
    );
  }
  final label = TextPainter(
    text: TextSpan(
      text: [
        'NIGHTFALL',
        'WILDLANDS',
        'ODYSSEY',
        'STARLIGHT',
        'HORIZON',
        'RUINS',
      ][index],
      style: const TextStyle(
        color: Colors.white,
        fontSize: 40,
        fontWeight: FontWeight.w700,
        letterSpacing: 5,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: 580);
  label.paint(canvas, const Offset(28, 288));
  label.dispose();
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
  final digest = sha256.convert(utf8.encode(game.imageUrl)).toString();
  final target = File(paths.file('cache/covers/network-$digest.img'));
  await target.parent.create(recursive: true);
  await target.writeAsBytes(
    bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
  image.dispose();
  picture.dispose();
}

Widget _fixtureApp(_FixtureServices services) => MaterialApp(
  debugShowCheckedModeBanner: false,
  themeAnimationStyle: AnimationStyle.noAnimation,
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: ui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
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
          child: ui.StatusManager(
            topOffset: ui.windowHeaderHeight + ui.pageToolbarHeight,
            child: child!,
          ),
        ),
      ),
    ),
  ),
  home: Builder(
    builder: (context) => Scaffold(
      body: Column(
        children: [
          const ui.WindowHeader(),
          Expanded(
            child: Row(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: _sidebarExpanded,
                  builder: (context, expanded, _) => ui.NavigationSidebar(
                    destinations: [
                      ui.SidebarDestination(
                        icon: Icons.space_dashboard_outlined,
                        glyph: ui.AppGlyphs.dashboard,
                        label: context.l10n.dashboard,
                      ),
                      ui.SidebarDestination(
                        icon: Icons.grid_view_outlined,
                        glyph: ui.AppGlyphs.profiles,
                        label: context.l10n.library,
                      ),
                      ui.SidebarDestination(
                        icon: Icons.storefront_outlined,
                        glyph: ui.AppGlyphs.resources,
                        label: context.l10n.store,
                      ),
                      ui.SidebarDestination(
                        icon: Icons.emoji_events_outlined,
                        glyph: ui.AppGlyphs.star,
                        label: context.l10n.achievements,
                      ),
                      ui.SidebarDestination(
                        icon: Icons.cloud_outlined,
                        glyph: ui.AppGlyphs.cloudSync,
                        label: context.l10n.cloudSaves,
                      ),
                    ],
                    selectedIndex: 1,
                    expanded:
                        expanded && MediaQuery.sizeOf(context).width >= 900,
                    onSelected: (_) {},
                    onToggle: () {},
                    reduceMotion: true,
                  ),
                ),
                Expanded(
                  child: LibraryPage(
                    services: services,
                    detailBuilder: (_) => const SizedBox.shrink(),
                    onSettings: () {},
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

void _checkCards(String prefix, {int? columns}) {
  final cards = _elements()
      .where((element) => element.widget is GameCard)
      .toList();
  _require(cards.isNotEmpty, '$prefix-production-game-cards-visible');
  if (columns != null) {
    final firstTop = cards
        .map(_rect)
        .map((rect) => rect.top)
        .reduce((left, right) => left < right ? left : right);
    final firstRow = cards.where(
      (card) => (_rect(card).top - firstTop).abs() < 1,
    );
    _require(firstRow.length == columns, '$prefix-$columns-grid-columns');
  }
  for (final card in cards) {
    final game = (card.widget as GameCard).game;
    final scope = _elements(card);
    final cardRect = _rect(card);
    final id = '$prefix-${game.appId}';
    final appId = scope.singleWhere(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data == 'AppID ${game.appId}',
    );
    final paragraph = appId.findRenderObject()! as RenderParagraph;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: 'AppID ${game.appId}'.length),
    );
    _require(
      boxes.isNotEmpty &&
          boxes.every((box) => (box.top - boxes.first.top).abs() < .5),
      '$id-appid-single-line',
    );
    final text = appId.widget as Text;
    final measure = TextPainter(
      text: TextSpan(
        text: text.data,
        style: DefaultTextStyle.of(appId).style.merge(text.style),
      ),
      textDirection: Directionality.of(appId),
      textScaler: MediaQuery.textScalerOf(appId),
    )..layout();
    _require(
      measure.width <= paragraph.size.width + .5,
      '$id-complete-appid-fits',
    );
    measure.dispose();
    _require(_contains(cardRect, _rect(appId)), '$id-appid-inside-card');
    final title = scope.singleWhere(
      (element) =>
          element.widget is Text && (element.widget as Text).data == game.name,
    );
    _require(_contains(cardRect, _rect(title)), '$id-title-inside-card');
    final edit = scope.singleWhere(
      (element) =>
          element.widget is IconButton &&
          (element.widget as IconButton).tooltip == card.l10n.editLua,
    );
    final menu = scope.singleWhere(
      (element) =>
          element.widget is IconButton &&
          (element.widget as IconButton).tooltip ==
              card.l10n.manage2(game.name),
    );
    final toggle = scope.singleWhere(
      (element) => element.widget is ui.CommonSwitch,
    );
    for (final action in [('edit', edit), ('menu', menu), ('switch', toggle)]) {
      _require(
        _contains(cardRect, _rect(action.$2)),
        '$id-${action.$1}-inside-card',
      );
    }
    _require(
      scope.any(
            (element) =>
                element.widget is ui.AppImage &&
                (element.widget as ui.AppImage).bytes != null,
          ) &&
          scope.any(
            (element) =>
                element.widget is RawImage &&
                (element.widget as RawImage).image != null,
          ),
      '$id-offline-cover-decoded',
    );
  }
  _require(_errors.isEmpty, '$prefix-no-flutter-rendering-errors');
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
  final deadline = Timer(const Duration(seconds: 40), () => exit(124));
  _FixtureServices? services;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    services = _FixtureServices(paths);
    await services.settings.set('language', 'zh');
    await services.settings.set('coverCdn', 'direct');
    await services.settings.set('dartProxyMode', 'direct');
    final steam = p.join(_output.path, 'fixture', 'Steam');
    await services.settings.set('steamPath', steam);
    final names = [
      'A 夜幕远征：失落王国与永恒之海的漫长旅程',
      'B Wildlands — The Complete Expedition Collection',
      'C 奥德赛：重返群星与远古文明',
      'D Starlight Adventures Beyond the Last Frontier',
      'E 地平线：深海遗迹与风暴之城',
      'F Ruins of the Forgotten Kingdom Definitive Edition',
    ];
    final ids = [1962700, 2197400, 1145360, 367520, 1245620, 646570];
    final games = [
      for (var index = 0; index < ids.length; index++)
        GameEntry(
          appId: ids[index],
          name: names[index],
          luaPath: p.join(steam, 'config', 'lua', '${ids[index]}.lua'),
          luaEnabled: index != 2,
          versionPinned: index == 1 || index == 4,
          isInstalled: index == 0 || index == 3,
          playtimeMinutes: index == 0 ? 1234 : null,
          coverUrl: 'https://visual-fixture.invalid/${ids[index]}.png',
        ),
    ];
    services._fixtureLibrary!.entries = games;
    for (var index = 0; index < games.length; index++) {
      final lua = File(games[index].luaPath!);
      await lua.parent.create(recursive: true);
      await lua.writeAsString('addappid(${games[index].appId})\n');
      await _seedCover(paths, games[index], index);
    }
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1566, 1018),
        minimumSize: Size(600, 500),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(RepaintBoundary(key: _captureKey, child: _fixtureApp(services)));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle(1000);
    _checkCards('wide', columns: 3);
    await _capture('01-lua-library-1566');
    await windowManager.setSize(const Size(760, 560));
    await _settle();
    _checkCards('narrow');
    await _capture('02-lua-library-760');
    _textScale.value = 1.5;
    await windowManager.setSize(const Size(1566, 1018));
    await _settle();
    _checkCards('wide-large-text');
    await _capture('03-lua-library-large-text-1566');
    await windowManager.setSize(const Size(760, 560));
    await _settle();
    _checkCards('narrow-large-text');
    await _capture('04-lua-library-large-text-760');
    _textScale.value = 1;
    _sidebarExpanded.value = false;
    await windowManager.setSize(const Size(1253, 814));
    await _settle();
    _checkCards('compact-reference', columns: 3);
    _require(
      _elements()
          .where((element) => element.widget is GameCard)
          .every((card) => _rect(card).width < 390),
      'compact-reference-cards-reproduce-narrow-three-column-layout',
    );
    await _capture('05-lua-library-compact-1253');
    _require(_networkAttempts.isEmpty, 'no-network-attempts');
    _require(services.tasks.tasks.isEmpty, 'browsing-starts-no-tasks');
    _require(!services.initialized, 'fixture-skips-background-initialization');
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    await services?.shutdown();
    services?.dispose();
    HttpOverrides.global = previousOverrides;
    _textScale.dispose();
    _sidebarExpanded.dispose();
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
