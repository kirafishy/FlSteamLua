import 'package:fl_steam_lua/ui/localization.dart';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/content_sources/content_source_registry.dart';
import 'package:fl_steam_lua/features/dlc_analysis/dlc_analysis_page.dart';
import 'package:fl_steam_lua/features/dlc_analysis/dlc_analysis_service.dart';
import 'package:fl_steam_lua/features/key_cache/key_cache_service.dart';
import 'package:fl_steam_lua/features/library/local_game_picker.dart';
import 'package:fl_steam_lua/features/manifests/manifest_source_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Sources extends KeyCacheService {
  _Sources(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  @override
  List<KeyCacheSubscription> get subscriptions => const [
    KeyCacheSubscription(
      id: 'fixture-source',
      name: 'Fixture source',
      depotKeysUrl: 'https://example.invalid/depots.json',
      tokenKeysUrl: 'https://example.invalid/tokens.json',
    ),
  ];

  @override
  Future<void> load() async {}
}

class _Analysis extends DlcAnalysisService {
  _Analysis(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  final sourceIds = <String?>[];
  final requestedGames = <(int, String?)>[];

  @override
  Future<DlcAnalysisResult> analyze(
    int appId, {
    String? luaPath,
    String? sourceId,
    TaskContext? task,
  }) async {
    sourceIds.add(sourceId);
    requestedGames.add((appId, luaPath));
    return DlcAnalysisResult(
      appId: appId,
      name: 'Fixture',
      mainDepotCount: 0,
      items: const [],
      warnings: const [],
    );
  }
}

void main() {
  testWidgets('local game selection updates both AppID and Lua target', (
    tester,
  ) async {
    late Directory directory;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('fl-dlc-picker-');
    });
    final paths = AppPaths(directory.path);
    final settings = SettingsStore(paths);
    final tasks = TaskCenter();
    final sources = _Sources(paths, settings);
    final manifests = ManifestSourceService(paths: paths, settings: settings);
    final contentSources = ContentSourceRegistry(
      manifests: manifests,
      keyCache: sources,
      settings: settings,
    );
    final service = _Analysis(paths, settings);
    addTearDown(() async {
      service.dispose();
      contentSources.dispose();
      manifests.dispose();
      sources.dispose();
      settings.dispose();
      tasks.dispose();
      await directory.delete(recursive: true);
    });
    tester.view.physicalSize = const Size(1100, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      LocalGameCatalog(
        games: const [
          GameEntry(appId: 550, name: 'Lua game', luaPath: r'C:\lua\550.lua'),
          GameEntry(appId: 620, name: 'Installed game', isInstalled: true),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: DlcAnalysisPage(
            paths: paths,
            settings: settings,
            tasks: tasks,
            contentSources: contentSources,
            service: service,
            game: const GameEntry(
              appId: 440,
              name: 'Original game',
              luaPath: r'C:\lua\440.lua',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final id in [550, 620]) {
      await tester.tap(find.byTooltip('Choose a local game'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('game-picker-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dlc-analysis-start')));
      await tester.pumpAndSettle();
    }
    expect(service.requestedGames, [(550, r'C:\lua\550.lua'), (620, '')]);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('dlc-analysis-app-id')),
        matching: find.byType(TextFormField),
      ),
      '730',
    );
    await tester.tap(find.byKey(const ValueKey('dlc-analysis-start')));
    await tester.pumpAndSettle();
    expect(service.requestedGames.last, (730, ''));
    expect(find.text('Installed game'), findsNothing);
    await tester.tap(find.byTooltip('Choose a local game'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('game-picker-550')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('dlc-analysis-app-id')),
        matching: find.byType(TextFormField),
      ),
      '730',
    );
    await tester.tap(find.byKey(const ValueKey('dlc-analysis-start')));
    await tester.pumpAndSettle();
    expect(service.requestedGames.last, (730, ''));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('content source choice belongs to this analysis only', (
    tester,
  ) async {
    late Directory directory;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('fl-dlc-source-');
    });
    final paths = AppPaths(directory.path);
    final settings = SettingsStore(paths);
    final tasks = TaskCenter();
    final sources = _Sources(paths, settings);
    final manifests = ManifestSourceService(paths: paths, settings: settings);
    final contentSources = ContentSourceRegistry(
      manifests: manifests,
      keyCache: sources,
      settings: settings,
    );
    final service = _Analysis(paths, settings);
    addTearDown(() async {
      service.dispose();
      contentSources.dispose();
      manifests.dispose();
      sources.dispose();
      settings.dispose();
      tasks.dispose();
      await directory.delete(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: DlcAnalysisPage(
          paths: paths,
          settings: settings,
          tasks: tasks,
          contentSources: contentSources,
          service: service,
          game: const GameEntry(appId: 440, name: 'Fixture'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('dlc-analysis-empty-refresh')),
      findsOneWidget,
    );
    final emptyRefresh = find.byKey(
      const ValueKey('dlc-analysis-empty-refresh'),
    );
    await tester.ensureVisible(emptyRefresh);
    await tester.pumpAndSettle();
    await tester.tap(emptyRefresh);
    await tester.pumpAndSettle();
    expect(service.sourceIds, [null]);
    service.sourceIds.clear();
    final selector = find.byKey(const ValueKey('dlc-analysis-content-source'));
    expect(
      find.text(localizationsFor('zh').doNotUseASubscriptionCache),
      findsOneWidget,
    );
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixture source').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dlc-analysis-start')));
    await tester.pumpAndSettle();
    expect(service.sourceIds, ['subscription:fixture-source']);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'starts with game context and validates AppID before network work',
    (tester) async {
      late Directory directory;
      late AppPaths paths;
      late SettingsStore settings;
      late TaskCenter tasks;
      late _Sources sources;
      late ManifestSourceService manifests;
      late ContentSourceRegistry contentSources;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('fl-dlc-page-');
        paths = AppPaths(directory.path);
        settings = SettingsStore(paths);
        tasks = TaskCenter();
        sources = _Sources(paths, settings);
        manifests = ManifestSourceService(paths: paths, settings: settings);
        contentSources = ContentSourceRegistry(
          manifests: manifests,
          keyCache: sources,
          settings: settings,
        );
      });
      try {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: DlcAnalysisPage(
              paths: paths,
              settings: settings,
              tasks: tasks,
              contentSources: contentSources,
              game: const GameEntry(
                appId: 440,
                name: 'TF2',
                luaPath: r'C:\fixture\440.lua',
              ),
            ),
          ),
        );
        expect(find.text('DLC 管理'), findsWidgets);
        expect(find.text('440'), findsOneWidget);
        expect(find.text(r'C:\fixture\440.lua'), findsOneWidget);
        expect(find.textContaining('不等于账号拥有'), findsNothing);
        expect(
          find.text('对照 Steam 仓库信息、当前 Lua 和本次选择的内容源。先预览，再决定追加哪些 DLC 配置。'),
          findsNothing,
        );
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('dlc-analysis-app-id')),
            matching: find.byType(TextFormField),
          ),
          '0',
        );
        await tester.tap(find.byKey(const ValueKey('dlc-analysis-start')));
        await tester.pump();
        expect(tasks.tasks, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          contentSources.dispose();
          manifests.dispose();
          sources.dispose();
          settings.dispose();
          tasks.dispose();
          await directory.delete(recursive: true);
        });
      }
    },
  );
}
