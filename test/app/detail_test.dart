import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/routes.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/dashboard_page.dart';
import 'package:fl_steam_lua/app/game_detail_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/content_sources/content_import_dialog.dart';
import 'package:fl_steam_lua/features/key_cache/key_cache_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:fl_steam_lua/features/store/store_screenshot.dart';
import 'package:fl_steam_lua/features/store/store_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _Library extends LibraryService {
  _Library(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);
  List<GameEntry> entries = [];
  bool connected = true;
  int launches = 0;
  int installs = 0;
  int removals = 0;
  int metadataWrites = 0;
  @override
  List<GameEntry> get games => List.unmodifiable(entries);
  @override
  String? get steamPath => connected ? 'C:/FixtureSteam' : null;
  @override
  List<String> get warnings => [];
  @override
  bool get isScanning => false;
  void replace(GameEntry game) {
    entries = [
      for (final item in entries)
        if (item.appId == game.appId) game else item,
    ];
    notifyListeners();
  }

  @override
  Future<void> updateGameMetadata(
    int appId, {
    required String name,
    String? coverUrl,
  }) async {
    metadataWrites++;
    replace(
      entries
          .firstWhere((game) => game.appId == appId)
          .copyWith(name: name, coverUrl: coverUrl),
    );
  }

  @override
  Future<void> setFavorite(int appId, bool favorite) async => replace(
    entries.firstWhere((g) => g.appId == appId).copyWith(isFavorite: favorite),
  );
  @override
  Future<void> persistLuaEnabled(int appId, bool enabled) async => replace(
    entries.firstWhere((g) => g.appId == appId).copyWith(luaEnabled: enabled),
  );
  @override
  Future<void> deleteLua(int appId) async {
    removals++;
    entries = entries.where((game) => game.appId != appId).toList();
    notifyListeners();
  }

  @override
  Future<void> launch(
    int appId, {
    List<String> launchArguments = const [],
  }) async {
    launches++;
  }

  @override
  Future<void> install(int appId) async {
    installs++;
  }
}

class _Store extends StoreService {
  bool fail = false;
  Completer<StoreGameDetails>? pending;
  final Map<int, StoreGameDetails> detailsById = {};
  final requestedIds = <int>[];
  @override
  Future<StoreGameDetails> details(int appId, {Future<void>? cancelled}) async {
    requestedIds.add(appId);
    if (fail) throw const StoreException('Fixture: offline');
    if (pending != null) return pending!.future;
    final fixture = detailsById[appId];
    if (fixture != null) return fixture;
    return StoreGameDetails(
      appId: appId,
      name: 'Fixture Adventure',
      headerImage: 'https://example.invalid/header.jpg',
      description: 'A real fixture description.',
      dlcIds: appId == 440 ? [441, 442] : [],
      screenshots: const [
        'https://example.invalid/screenshot-1.jpg',
        'https://example.invalid/screenshot-2.jpg',
      ],
      developers: const ['Fixture Studio'],
    );
  }
}

class _KeyCache extends KeyCacheService {
  _KeyCache(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  final requestedIds = <int>[];
  final cache = <int, SteamAppInfo>{};

  @override
  Future<SteamAppInfo?> cachedPublicAppMetadata(int appId) async =>
      cache[appId];

  @override
  Future<SteamAppInfo> loadPublicAppMetadata(
    int appId, {
    TaskContext? task,
    bool forceRefresh = false,
  }) async {
    requestedIds.add(appId);
    return cache.putIfAbsent(
      appId,
      () => SteamAppInfo.fromData(appId, {
        'common': {
          'name': appId == 440 ? 'Fixture Adventure' : 'SteamCMD DLC $appId',
          'type': appId == 440 ? 'Game' : 'DLC',
        },
        'extended': appId == 440
            ? {'listofdlc': '441,443'}
            : {'dlcforappid': '440'},
      }),
    );
  }
}

class _Services extends AppServices {
  _Services(super.paths, this.fakeStore)
    : fakeLibrary = _Library(paths, SettingsStore(paths)),
      fakeKeys = _KeyCache(paths, SettingsStore(paths));
  final _Library fakeLibrary;
  final _KeyCache fakeKeys;
  final _Store fakeStore;
  @override
  LibraryService get library => fakeLibrary;
  @override
  StoreService get store => fakeStore;
  @override
  KeyCacheService get keyCache => fakeKeys;

  @override
  void dispose() {
    final fixtureSettings = fakeLibrary.settings;
    super.library.dispose();
    super.store.dispose();
    super.keyCache.dispose();
    super.dispose();
    fixtureSettings.dispose();
    fakeKeys.settings.dispose();
  }
}

void main() {
  late Directory temp;
  late _Services services;
  const game = GameEntry(
    appId: 440,
    name: 'Fixture Adventure',
    luaPath: 'C:/FixtureSteam/config/lua/440.lua',
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flsteamlua-detail-test-');
    services = _Services(AppPaths(temp.path), _Store());
    services.fakeLibrary.entries = [game];
  });

  tearDown(() async {
    services.dispose();
    await temp.delete(recursive: true);
  });

  Widget app(Widget page, {String language = 'en'}) => TestApp(
    locale: Locale(language),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    builder: (_, child) => flapp.StatusManager(child: child!),
    home: page,
  );

  void largeView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('opening Steam details preserves the library scraping result', (
    tester,
  ) async {
    largeView(tester);
    services.fakeLibrary.replace(
      game.copyWith(
        name: '小黑盒名称',
        coverUrl: 'https://example.invalid/heybox.jpg',
        installPath: 'C:/FixtureGame',
      ),
    );
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(services.fakeLibrary.metadataWrites, 0);
    expect(services.fakeLibrary.games.single.name, '小黑盒名称');
    expect(
      services.fakeLibrary.games.single.coverUrl,
      'https://example.invalid/heybox.jpg',
    );
    expect(find.text('A real fixture description.'), findsOneWidget);
    final cover = tester.widget<ClipRRect>(
      find.byKey(const ValueKey('game-detail-cover')),
    );
    expect(
      cover.borderRadius,
      const BorderRadius.only(
        topLeft: Radius.circular(ui.AppCorner.xxl),
        bottomLeft: Radius.circular(ui.AppCorner.xxl),
      ),
    );
    expect(
      (tester.widget<Wrap>(
        find.byKey(const ValueKey('game-detail-actions')),
      )).crossAxisAlignment,
      WrapCrossAlignment.center,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('DLC add action shows feedback above the base game route', (
    tester,
  ) async {
    largeView(tester);
    const dlc = GameEntry(appId: 441, name: 'Fixture Expansion');
    const baseGame = StoreGame(
      appId: 440,
      name: 'Fixture Adventure',
      headerImage: 'https://example.invalid/base-game.jpg',
    );
    services.fakeStore.detailsById[dlc.appId] = const StoreGameDetails(
      appId: 441,
      name: 'Fixture Expansion',
      headerImage: 'https://example.invalid/dlc.jpg',
      type: 'dlc',
      parentGame: baseGame,
    );
    final openedApps = <int>[];
    const redirectMessage =
        'Add this DLC through its base game. The base game page has been opened.';
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: dlc,
          onDestination: (_, _) {},
          onOpenGame: (context, parent) {
            openedApps.add(parent.appId);
            Navigator.of(context).push(
              appui.buildAppPageRoute<void>(
                context: context,
                builder: (_) => GameDetailPage(
                  services: services,
                  game: parent,
                  onDestination: (_, _) {},
                  onOpenGame: (_, _) {},
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('game-detail-view-base-game')));
    await tester.pumpAndSettle();
    expect(openedApps, [440]);
    expect(find.text(redirectMessage), findsNothing);
    Navigator.of(tester.element(find.byType(GameDetailPage))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('game-detail-add-to-library')));
    await tester.pumpAndSettle();
    expect(openedApps, [440, 440]);
    expect(
      tester.widget<GameDetailPage>(find.byType(GameDetailPage)).game.appId,
      440,
    );
    expect(find.text(redirectMessage), findsOneWidget);
    expect(find.byType(ContentImportDialog), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'playtime displays Steam minutes as hours and preserves unknown',
    (tester) async {
      largeView(tester);
      services.fakeLibrary.replace(game.copyWith(playtimeMinutes: 1247));
      await tester.pumpWidget(
        app(
          GameDetailPage(
            services: services,
            game: game,
            onDestination: (_, _) {},
            onOpenGame: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('20.8 hours'), findsOneWidget);

      services.fakeLibrary.replace(game.copyWith(playtimeMinutes: 0));
      await tester.pump();
      expect(find.text('0 minutes'), findsOneWidget);

      services.fakeLibrary.replace(game);
      await tester.pump();
      expect(find.text('0 minutes'), findsNothing);
      expect(find.text('Not recorded'), findsNWidgets(2));
    },
  );

  testWidgets(
    'ownership status stays hidden and local actions survive Store error',
    (tester) async {
      largeView(tester);
      services.fakeStore.fail = true;
      await tester.pumpWidget(
        app(
          GameDetailPage(
            services: services,
            game: game,
            onDestination: (_, _) {},
            onOpenGame: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lua configured'), findsOneWidget);
      expect(find.text('Ownership unknown'), findsNothing);
      expect(find.text('Account owns this game'), findsNothing);
      expect(find.text('Install with Steam'), findsOneWidget);
      expect(find.byType(ui.NullStatus), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ui.NullStatus),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );
      expect(
        find.text(
          'Store details are unavailable. Local game actions remain available.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Install with Steam'));
      await tester.pumpAndSettle();
      expect(services.fakeLibrary.installs, 1);
      expect(services.tasks.tasks.single.appId, 440);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('store details show an animated loading skeleton', (
    tester,
  ) async {
    largeView(tester);
    services.fakeStore.pending = Completer<StoreGameDetails>();
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('store-details-loading')), findsOneWidget);
    expect(find.byType(ui.SkeletonPill), findsNWidgets(4));
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('game-detail-add-to-library')),
          )
          .onPressed,
      isNull,
    );
    services.fakeStore.pending!.complete(
      const StoreGameDetails(
        appId: 440,
        name: 'Fixture Adventure',
        headerImage: '',
        description: 'Loaded description.',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('store-details-loading')), findsNothing);
    expect(find.text('Loaded description.'), findsOneWidget);
  });

  testWidgets('store screenshots open a zoomable side preview', (tester) async {
    largeView(tester);
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final screenshot = find.byType(StoreScreenshot).first;
    await tester.scrollUntilVisible(
      screenshot,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(screenshot);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('store-screenshot-preview')),
      findsOneWidget,
    );
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail destinations retain AppID and realtime library state', (
    tester,
  ) async {
    largeView(tester);
    final destinations = <(String, int)>[];
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (destination, selected) =>
              destinations.add((destination, selected.appId)),
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Achievements'));
    expect(destinations, [('achievements', 440)]);
    await tester.tap(find.text('Cloud saves'));
    expect(destinations.last, ('cloud', 440));
    services.fakeLibrary.replace(
      game.copyWith(isInstalled: true, isFavorite: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsOneWidget);
    expect(find.byTooltip('Unfavorite'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    await tester.tap(find.byTooltip('Unfavorite'));
    await tester.pumpAndSettle();
    expect(services.fakeLibrary.games.single.isFavorite, isFalse);
    expect(find.byTooltip('Favorite'), findsOneWidget);
  });

  testWidgets('Lua removal requires explicit confirmation', (tester) async {
    largeView(tester);
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(services.fakeLibrary.removals, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(services.fakeLibrary.removals, 0);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(services.fakeLibrary.removals, 1);
    expect(find.text('Lua record'), findsNothing);
    expect(find.text('Lua configured'), findsNothing);
  });

  testWidgets('DLC section expands metadata without selection controls', (
    tester,
  ) async {
    largeView(tester);
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final section = find.byKey(const ValueKey('game-dlc-section'));
    await tester.ensureVisible(section);
    await tester.tap(section);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: section, matching: find.text('AppID 441')),
      findsOneWidget,
    );
    expect(find.text('SteamCMD DLC 443'), findsOneWidget);
    expect(find.text('AppID 442'), findsNothing);
    expect(services.fakeKeys.requestedIds, containsAll([440, 441, 443]));
    expect(services.fakeStore.requestedIds, [440]);
    expect(
      find.descendant(of: section, matching: find.byType(ui.Switch)),
      findsNothing,
    );
    expect(find.text('Account owns this game'), findsNothing);
  });

  testWidgets('pending details completion after page removal is ignored', (
    tester,
  ) async {
    largeView(tester);
    services.fakeStore.pending = Completer<StoreGameDetails>();
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(app(const SizedBox()));
    services.fakeStore.pending!.complete(
      const StoreGameDetails(appId: 440, name: 'Late data', headerImage: ''),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard has meaningful empty state without invented games', (
    tester,
  ) async {
    largeView(tester);
    services.fakeLibrary.entries = [];
    services.fakeLibrary.connected = false;
    var settingsOpened = 0;
    await tester.pumpWidget(
      app(
        TestPage(
          child: DashboardPage(
            services: services,
            onNavigate: (_) {},
            detailBuilder: (_) => const SizedBox(),
            onSettings: () => settingsOpened++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Fixture Adventure'), findsNothing);
    expect(find.byTooltip('Choose Steam folder'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose Steam folder'));
    expect(settingsOpened, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chinese detail labels and compact layout render', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      app(
        GameDetailPage(
          services: services,
          game: game,
          onDestination: (_, _) {},
          onOpenGame: (_, _) {},
        ),
        language: 'zh',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('拥有状态未知'), findsNothing);
    expect(find.text('在 Steam 中安装'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
