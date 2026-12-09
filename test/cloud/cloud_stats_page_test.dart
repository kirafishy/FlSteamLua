import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_stats_page.dart';
import 'package:fl_steam_lua/features/library/game_card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

class _StatsService extends CloudService {
  _StatsService({
    required super.paths,
    required super.settings,
    required super.configDirectory,
  }) : super(
         processReader: () async => [],
         credentialCodec: CredentialCodec(
           protect: (bytes) => bytes,
           unprotect: (bytes) => bytes,
         ),
       );

  late Future<String> Function() response;
  final calls = <List<String>>[];
  TaskContext? context;

  @override
  Future<String> runNativeCloudCommand(
    List<String> arguments, {
    TaskContext? context,
  }) {
    calls.add(arguments);
    this.context = context;
    return response();
  }
}

String _result({bool empty = false}) => jsonEncode({
  'success': true,
  'apps': [
    if (!empty)
      for (final pair in [('123', '440'), ('123', '570'), ('456', '440')])
        {
          'account_id': pair.$1,
          'app_id': pair.$2,
          'content': jsonEncode({
            'playtime': {
              'minutes_forever': 125,
              'minutes_2weeks': 25,
              'last_played': 1700000000,
            },
            'achievements': [
              {
                'stat_id': 8,
                'bits': 1,
                'unlock_times': [1700000000, 0],
                'names': ['First steps', 'Hidden path'],
              },
            ],
            'stats': [
              {'id': 8, 'value': 1},
              {'id': 99, 'value': 12},
            ],
          }),
        },
  ],
});

const _games = [
  GameEntry(
    appId: 440,
    name: 'Fixture Alpha',
    coverUrl: 'https://fixture.invalid/440.png',
  ),
  GameEntry(
    appId: 570,
    name: 'Fixture Beta',
    coverUrl: 'https://fixture.invalid/570.png',
  ),
];

void main() {
  late Directory root;
  late SettingsStore settings;
  late _StatsService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('cloud-stats-page-');
    final paths = AppPaths(p.join(root.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'en');
    await settings.set('steamPath', p.join(root.path, 'Steam'));
    service = _StatsService(
      paths: paths,
      settings: settings,
      configDirectory: p.join(root.path, 'config'),
    );
    service.response = () async => _result();
    for (final game in _games) {
      final digest = sha256.convert(utf8.encode(game.imageUrl));
      final file = File(paths.file('cache/covers/network-$digest.img'));
      await file.parent.create(recursive: true);
      await File('assets/branding/app.png').copy(file.path);
    }
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    settings.dispose();
    await root.delete(recursive: true);
  });

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> mount(WidgetTester tester, {bool overview = false}) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: overview
            ? CloudPage(service: service, games: _games)
            : CloudStatsPage(service: service, games: _games),
      ),
    );
  }

  testWidgets(
    'automatically loads game cards grouped by account with search and layout controls',
    (tester) async {
      final pending = Completer<String>();
      service.response = () => pending.future;
      await mount(tester);
      await tester.pump();
      expect(service.calls, [
        ['list-all-stats', service.provider],
      ]);
      expect(find.text('No cloud statistics found'), findsNothing);
      expect(find.byType(ui.ActivityIndicator), findsOneWidget);
      pending.complete(_result());
      await flush(tester);
      expect(find.byType(GameCard), findsNWidgets(3));
      expect(find.text('Account 123'), findsOneWidget);
      expect(find.text('Account 456'), findsOneWidget);
      expect(find.text('Sync target'), findsNothing);
      expect(find.byKey(const ValueKey('scaffold-title-menu')), findsNothing);
      final scaffold = tester.widget<flapp.AppScaffold>(
        find.byType(flapp.AppScaffold),
      );
      scaffold.searchState!.onSearch('Beta');
      await flush(tester);
      expect(find.byType(GameCard), findsOneWidget);
      expect(find.text('Fixture Beta'), findsOneWidget);
      scaffold.searchState!.onSearch('');
      await flush(tester);
      await tester.tap(
        find.byKey(const ValueKey('cloud-stats-account-filter')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('456'));
      await tester.pumpAndSettle();
      expect(find.byType(GameCard), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cloud-stats-game-456/440')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('cloud-stats-layout')));
      await flush(tester);
      expect(find.byType(GameCard), findsNothing);
      expect(find.text('Fixture Alpha'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('statistics scroll beneath the shared app bar gradient', (
    tester,
  ) async {
    final result = jsonDecode(_result()) as Map<String, dynamic>;
    final apps = result['apps'] as List<dynamic>;
    final first = apps.first as Map<String, dynamic>;
    apps.addAll([
      for (var account = 700; account < 710; account++)
        {...first, 'account_id': '$account'},
    ]);
    service.response = () async => jsonEncode(result);
    await mount(tester);
    await flush(tester);

    final browser = find.byKey(const ValueKey('cloud-stats-browser'));
    final scaffold = find.byType(flapp.AppScaffold);
    final scrim = find.byKey(const ValueKey('common-scaffold-header-scrim'));
    expect(browser, findsOneWidget);
    expect(scrim, findsOneWidget);
    final pageTop = tester.getTopLeft(scaffold).dy;
    expect(tester.getTopLeft(browser).dy, pageTop);
    final decoration = tester.widget<DecoratedBox>(
      find.descendant(of: scrim, matching: find.byType(DecoratedBox)),
    );
    expect(
      (decoration.decoration as BoxDecoration).gradient,
      isA<LinearGradient>(),
    );

    final firstAccount = find.text('Account 123');
    expect(
      tester.getTopLeft(firstAccount).dy,
      greaterThanOrEqualTo(pageTop + flapp.pageContentTopInset),
    );
    final initialTop = tester.getTopLeft(firstAccount).dy;
    await tester.drag(browser, const Offset(0, -70));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(browser).dy, pageTop);
    expect(tester.getTopLeft(firstAccount).dy, lessThan(initialTop));
    expect(
      tester.getRect(firstAccount).overlaps(tester.getRect(scrim)),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('game cards open read-only achievement and statistic details', (
    tester,
  ) async {
    await mount(tester);
    await flush(tester);
    await tester.tap(find.byKey(const ValueKey('cloud-stats-game-123/440')));
    await tester.pumpAndSettle();
    await flush(tester);
    final browser = find.byKey(const ValueKey('cloud-stats-details-browser'));
    expect(browser, findsOneWidget);
    final scaffold = find
        .ancestor(of: browser, matching: find.byType(flapp.AppScaffold))
        .first;
    final pageTop = tester.getTopLeft(scaffold).dy;
    expect(tester.getTopLeft(browser).dy, pageTop);
    final summary = find
        .ancestor(
          of: find.text('AppID 440 · 123'),
          matching: find.byType(ui.Card),
        )
        .first;
    expect(
      tester.getTopLeft(summary).dy,
      greaterThanOrEqualTo(pageTop + flapp.pageContentTopInset),
    );
    expect(
      find.descendant(of: browser, matching: find.text('First steps')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: browser, matching: find.text('Hidden path')),
      findsOneWidget,
    );
    expect(find.textContaining('Last two weeks: 25 minutes'), findsOneWidget);
    expect(find.byType(ui.Switch), findsNothing);
    expect(find.byType(flapp.FormPage), findsNothing);
    expect(find.byTooltip('Save changes'), findsNothing);
    await tester.tap(find.text('Statistics (1)'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: browser, matching: find.text('99')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: browser, matching: find.text('12')),
      findsOneWidget,
    );
    expect(find.text('8'), findsNothing);
    expect(service.calls, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'query failures show retry and only a successful empty response shows no data',
    (tester) async {
      service.response = () async =>
          throw StateError('Fixture statistics unavailable');
      await mount(tester);
      await flush(tester);
      expect(find.text('Could not load cloud statistics'), findsOneWidget);
      expect(
        find.textContaining('Fixture statistics unavailable'),
        findsOneWidget,
      );
      expect(find.text('No cloud statistics found'), findsNothing);
      service.response = () async => _result(empty: true);
      await tester.tap(find.text('Retry'));
      await flush(tester);
      expect(find.text('No cloud statistics found'), findsOneWidget);
      expect(
        find.textContaining('This storage has no playtime'),
        findsOneWidget,
      );
      expect(find.text('Could not load cloud statistics'), findsNothing);
      expect(service.calls, hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'cloud overview app bar opens the independent statistics browser',
    (tester) async {
      service.response = () async => _result(empty: true);
      await mount(tester, overview: true);
      await flush(tester);
      expect(find.byKey(const ValueKey('cloud-stats-entry')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cloud-stats-entry')));
      await tester.pumpAndSettle();
      await flush(tester);
      expect(find.byType(CloudStatsPage), findsOneWidget);
      expect(service.calls, hasLength(1));
      expect(find.byKey(const ValueKey('scaffold-title-menu')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
