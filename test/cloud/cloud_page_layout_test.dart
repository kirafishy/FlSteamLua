import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_redirect_plugin_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/library/game_card.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/network/network_cover_image.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

const _listedGame = GameEntry(
  appId: 440,
  name: 'Listed game',
  coverUrl: 'https://fixture.invalid/listed-cloud-cover.png',
);
const _libraryGame = GameEntry(
  appId: 440,
  name: 'Library game',
  coverUrl: 'https://fixture.invalid/library-cloud-cover.png',
);
const _contextGame = GameEntry(
  appId: 440,
  name: 'Context game',
  coverUrl: 'https://fixture.invalid/context-cloud-cover.png',
);

class _LayoutLibrary extends LibraryService {
  _LayoutLibrary({required super.paths, required super.settings});

  @override
  List<GameEntry> get games => const [_libraryGame];
}

class _LayoutCloudService extends CloudService {
  _LayoutCloudService({
    required super.paths,
    required super.settings,
    required super.configDirectory,
  }) : super(
         processReader: () async => [],
         client: MockClient((_) async => http.Response('fixture offline', 503)),
       ) {
    status = const CloudStatus(
      enabled: true,
      syncPath: '',
      provider: 'folder',
      configured: true,
      pluginInstalled: true,
      coreReady: true,
    );
    checkedAt = DateTime(2026, 11, 27, 8, 9, 10);
  }

  @override
  List<CloudSave> get saves => const [
    CloudSave(
      appId: 440,
      accountId: '123',
      path: '123/440',
      location: CloudSaveLocation.remote,
    ),
  ];

  @override
  Future<void> refreshIfNeeded({int? appId, TaskContext? context}) =>
      refresh(appId: appId, context: context);

  @override
  Future<void> refresh({
    int? appId,
    TaskContext? context,
    bool includeRemote = true,
  }) async {}

  @override
  Future<CloudPluginStatus> inspectPlugin() async => CloudPluginStatus(
    installed: true,
    enabled: true,
    path: p.join(settings.steamPath, 'cloud_redirect.dll'),
  );
}

Future<void> _flush(WidgetTester tester) async {
  for (var index = 0; index < 12; index++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late _LayoutCloudService service;
  late _LayoutLibrary library;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-page-layout-');
    paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'en');
    await settings.set('steamPath', p.join(temp.path, 'Steam'));
    final configuration = File(p.join(temp.path, 'config', 'config.json'));
    await configuration.parent.create(recursive: true);
    await configuration.writeAsString('{"provider":"folder"}');
    for (final game in [_listedGame, _libraryGame, _contextGame]) {
      final digest = sha256.convert(utf8.encode(game.imageUrl));
      final cover = File(paths.file('cache/covers/network-$digest.img'));
      await cover.parent.create(recursive: true);
      await File('assets/branding/app.png').copy(cover.path);
    }
    service = _LayoutCloudService(
      paths: paths,
      settings: settings,
      configDirectory: configuration.parent.path,
    );
    library = _LayoutLibrary(paths: paths, settings: settings);
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    library.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    GameEntry? game,
    List<GameEntry> games = const [_listedGame],
    bool useLibrary = false,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: appui.buildAppTheme(),
        home: CloudPage(
          service: service,
          game: game,
          games: games,
          library: useLibrary ? library : null,
        ),
      ),
    );
    await _flush(tester);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'cloud header groups actions, owns check time and shows a landscape cover',
    (tester) async {
      await mount(tester);
      final status = find.byKey(const ValueKey('cloud-storage-status'));
      final checked = find.textContaining('Last checked · 2026-11-27 08:09:10');
      expect(find.descendant(of: status, matching: checked), findsOneWidget);
      expect(checked, findsOneWidget);
      expect(
        find.ancestor(of: checked, matching: find.byType(ui.ListFooter)),
        findsNothing,
      );

      final groups = [
        for (var index = 0; index < 3; index++)
          find.byKey(ValueKey('scaffold-action-group-$index')),
      ];
      for (final group in groups) {
        expect(group, findsOneWidget);
        expect(
          find.descendant(
            of: group,
            matching: find.byType(ui.TonalButtonGroup),
          ),
          findsOneWidget,
        );
      }
      expect(find.byType(ui.TonalButtonGroup), findsNWidgets(3));
      expect(
        tester.getTopRight(groups[0]).dx,
        lessThan(tester.getTopLeft(groups[1]).dx),
      );
      expect(
        tester.getTopRight(groups[1]).dx,
        lessThan(tester.getTopLeft(groups[2]).dx),
      );
      final plugin = find.byKey(const ValueKey('cloud-plugin-management'));
      expect(tester.widget(plugin), isA<flapp.DashboardIconButton>());
      expect(find.descendant(of: groups[2], matching: plugin), findsOneWidget);
      expect(find.byTooltip('CloudRedirect save plugin'), findsOneWidget);
      expect(find.text('CloudRedirect save plugin'), findsNothing);

      final row = find.byWidgetPredicate(
        (widget) =>
            widget is ui.DecorationListItem &&
            widget.key == const ValueKey('cloud-game-440-123'),
      );
      final cover = find.byKey(const ValueKey('cloud-game-cover-440-123'));
      expect(find.descendant(of: row, matching: cover), findsOneWidget);
      expect(tester.getSize(cover), const Size(72, 48));
      expect(
        tester.widget<ClipRRect>(cover).borderRadius,
        BorderRadius.circular(10),
      );
      final gameCover = find.descendant(
        of: cover,
        matching: find.byType(GameCoverImage),
      );
      expect(tester.widget<GameCoverImage>(gameCover).game, same(_listedGame));
      final networkCover = tester.widget<NetworkCoverImage>(
        find.descendant(of: cover, matching: find.byType(NetworkCoverImage)),
      );
      expect(networkCover.appId, 440);
      expect(networkCover.url, _listedGame.imageUrl);
      expect(networkCover.fit, BoxFit.cover);
      expect(
        tester.getBottomLeft(status).dy,
        lessThan(tester.getTopLeft(row).dy),
      );

      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'missing game');
      await tester.pumpAndSettle();
      expect(find.text('No matching results'), findsOneWidget);
      expect(find.byType(GameCoverImage), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.byType(GameCoverImage), findsOneWidget);
      expect(find.byType(ui.TonalButtonGroup), findsNWidgets(3));

      await tester.runAsync(() async {
        await tester.tap(plugin);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await _flush(tester);
      expect(find.byType(CloudRedirectPluginPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final scenario in ['context', 'library']) {
    testWidgets('cloud cover resolves the $scenario game entry', (
      tester,
    ) async {
      final expected = scenario == 'context' ? _contextGame : _libraryGame;
      await mount(
        tester,
        game: scenario == 'context' ? _contextGame : null,
        games: scenario == 'context' ? const [_listedGame] : const [],
        useLibrary: true,
      );
      final cover = tester.widget<GameCoverImage>(find.byType(GameCoverImage));
      expect(cover.game, same(expected));
      expect(cover.game.imageUrl, expected.imageUrl);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
