import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/content_sources/content_resolver.dart';
import 'package:fl_steam_lua/features/content_sources/content_source_registry.dart';
import 'package:fl_steam_lua/features/dlc_management/lua_dlc_page.dart';
import 'package:fl_steam_lua/features/dlc_management/lua_dlc_service.dart';
import 'package:fl_steam_lua/features/key_cache/key_cache_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/manifests/manifest_source_service.dart';
import 'package:fl_steam_lua/features/store/store_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Library extends LibraryService {
  _Library(AppPaths paths, SettingsStore settings)
    : super(paths: paths, settings: settings);

  final List<GameEntry> entries = [];
  String lua = '';
  @override
  List<GameEntry> get games => List.unmodifiable(entries);
  @override
  Future<String> readLua(int appId) async => lua;
  @override
  Future<LuaValidationResult> saveLua(int appId, String content) async {
    lua = content;
    return const LuaValidationResult(LuaValidationStatus.notNeeded);
  }
}

class _Store extends StoreService {
  final detailRequests = <int>[];

  @override
  Future<StoreGameDetails> details(int appId, {Future<void>? cancelled}) async {
    detailRequests.add(appId);
    return switch (appId) {
      100 => const StoreGameDetails(
        appId: 100,
        name: 'Fixture game',
        headerImage: '',
        dlcIds: [200, 201, 202, 203],
      ),
      200 => const StoreGameDetails(
        appId: 200,
        name: 'Fixture DLC A',
        headerImage: '',
        type: 'dlc',
      ),
      201 => const StoreGameDetails(
        appId: 201,
        name: 'Fixture DLC B',
        headerImage: '',
        type: 'dlc',
      ),
      202 => const StoreGameDetails(
        appId: 202,
        name: 'Fixture DLC C',
        headerImage: '',
        type: 'dlc',
      ),
      203 => const StoreGameDetails(
        appId: 203,
        name: 'Fixture DLC D',
        headerImage: '',
        type: 'dlc',
      ),
      _ => throw StoreException('Unknown fixture AppID $appId'),
    };
  }
}

class _DlcService extends LuaDlcService {
  _DlcService({
    required super.library,
    required super.store,
    required super.sources,
    required super.resolver,
  });

  final requestedSources = <String?>[];
  final candidateSnapshots = <LuaDlcSnapshot>[];
  final additions = <(List<LuaDlcEntry>, bool)>[];
  var supplementCalls = 0;
  Completer<void>? supplementGate;

  @override
  Future<List<LuaDlcCandidate>> candidates(
    LuaDlcSnapshot snapshot, {
    String? sourceId,
    TaskContext? task,
  }) async {
    requestedSources.add(sourceId);
    candidateSnapshots.add(snapshot);
    return [
      LuaDlcCandidate(
        luaEntry: LuaDlcEntry(appId: 201, key: List.filled(64, 'a').join()),
      ),
    ];
  }

  @override
  Future<void> supplementKeys(
    LuaDlcSnapshot snapshot, {
    TaskContext? task,
  }) async {
    supplementCalls++;
    await supplementGate?.future;
  }

  @override
  Future<LuaDlcSaveResult> add(
    LuaDlcSnapshot snapshot,
    Iterable<LuaDlcEntry> additions, {
    bool manual = false,
  }) async {
    this.additions.add((additions.toList(), manual));
    return super.add(snapshot, this.additions.last.$1, manual: manual);
  }
}

void main() {
  late Directory directory;
  late AppPaths paths;
  late SettingsStore settings;
  late _Library library;
  late _Store store;
  late KeyCacheService keyCache;
  late ManifestSourceService manifests;
  late ContentSourceRegistry sources;
  late ContentResolver resolver;
  late _DlcService service;
  late TaskCenter tasks;

  const game = GameEntry(
    appId: 100,
    name: 'Fixture game',
    luaPath: 'fixture/100.lua',
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('fl-lua-dlc-page-');
    paths = AppPaths(directory.path);
    await paths.initialize();
    settings = SettingsStore(paths);
    library = _Library(paths, settings)
      ..entries.add(game)
      ..lua = 'addappid(100)\n';
    store = _Store();
    keyCache = KeyCacheService(paths: paths, settings: settings);
    await keyCache.upsert(
      const KeyCacheSubscription(
        id: 'fixture',
        name: 'Fixture source',
        depotKeysUrl: 'https://fixture.invalid/depotkeys.json',
        tokenKeysUrl: 'https://fixture.invalid/tokens.json',
      ),
    );
    manifests = ManifestSourceService(paths: paths, settings: settings);
    sources = ContentSourceRegistry(
      manifests: manifests,
      keyCache: keyCache,
      settings: settings,
    );
    resolver = ContentResolver(sources);
    tasks = TaskCenter();
    service = _DlcService(
      library: library,
      store: store,
      sources: sources,
      resolver: resolver,
    );
  });

  tearDown(() async {
    tasks.dispose();
    sources.dispose();
    manifests.dispose();
    keyCache.dispose();
    store.dispose();
    library.dispose();
    settings.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LuaDlcPage(
          game: game,
          library: library,
          store: store,
          sources: sources,
          resolver: resolver,
          tasks: tasks,
          service: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder candidate(int appId) =>
      find.byKey(ValueKey('lua-dlc-candidate-$appId'));

  ui.DashboardIconButton candidateAction(WidgetTester tester, int appId) =>
      tester.widget<ui.DashboardIconButton>(
        find.byKey(ValueKey('lua-dlc-add-$appId')),
      );

  void expectCandidateOrder(WidgetTester tester, List<int> appIds) {
    for (var index = 1; index < appIds.length; index++) {
      expect(
        tester.getTopLeft(candidate(appIds[index - 1])).dy,
        lessThan(tester.getTopLeft(candidate(appIds[index])).dy),
        reason: 'DLC ${appIds[index - 1]} should precede ${appIds[index]}',
      );
    }
  }

  testWidgets(
    'shows official DLC beside current Lua and source switching adds manually',
    (tester) async {
      await mount(tester);

      expect(service.requestedSources, isEmpty);
      expect(find.text('Current Lua'), findsOneWidget);
      final sourceButton = find.descendant(
        of: find.byKey(const ValueKey('lua-dlc-source')),
        matching: find.byType(ui.TonalButton),
      );
      expect(sourceButton, findsOneWidget);
      expect(find.text('Steam store'), findsNWidgets(2));
      expect(find.text('Fixture DLC A'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('lua-dlc-current-count')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('lua-dlc-source-count')),
        findsOneWidget,
      );

      await tester.tap(sourceButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixture source').last);
      await tester.pumpAndSettle();
      expect(service.requestedSources, ['subscription:fixture']);
      expect(find.text('Fixture DLC B'), findsOneWidget);
      expect(find.text('Key included'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lua-dlc-add-all')));
      await tester.pumpAndSettle();
      expect(service.additions.last.$1.single.appId, 201);
      expect(service.additions.last.$2, isFalse);
      expect(find.byKey(const ValueKey('lua-dlc-current-201')), findsOneWidget);
      expect(candidateAction(tester, 201).selected, isTrue);

      await tester.tap(find.byKey(const ValueKey('lua-dlc-add-201')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(service.additions.last.$1.single.appId, 201);
      expect(service.additions.last.$2, isTrue);

      final card = candidate(201);
      final additionsBeforeDoubleTap = service.additions.length;
      await tester.tap(card);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(service.additions, hasLength(additionsBeforeDoubleTap + 1));
      expect(service.additions.last.$1.single.appId, 201);
      expect(service.additions.last.$2, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'explicit key supplementation keeps actions available and reloads current Lua',
    (tester) async {
      await mount(tester);
      final supplementButton = find.byKey(
        const ValueKey('lua-dlc-supplement-keys'),
      );
      expect(supplementButton, findsNothing);
      final initialDetails = List<int>.of(store.detailRequests);
      expect(initialDetails, containsAll([100, 200, 201, 202, 203]));
      final sourceButton = find.descendant(
        of: find.byKey(const ValueKey('lua-dlc-source')),
        matching: find.byType(ui.TonalButton),
      );

      await tester.tap(sourceButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixture source').last);
      await tester.pumpAndSettle();

      expect(supplementButton, findsOneWidget);
      expect(
        tester.widget<ui.DashboardIconButton>(supplementButton).tooltip,
        'Find DLC keys',
      );
      expect(service.supplementCalls, 0);
      expect(service.requestedSources, ['subscription:fixture']);
      expect(store.detailRequests, initialDetails);
      final supplement = Completer<void>();
      service.supplementGate = supplement;
      addTearDown(() {
        if (!supplement.isCompleted) supplement.complete();
      });

      await tester.tap(supplementButton);
      await tester.pump(const Duration(milliseconds: 350));

      expect(service.supplementCalls, 1);
      expect(candidate(201), findsOneWidget);
      expect(find.text('Fixture DLC B'), findsOneWidget);
      expect(
        tester.widget<ui.DashboardIconButton>(supplementButton).onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ui.DashboardIconButton>(
              find.byKey(const ValueKey('lua-dlc-refresh')),
            )
            .onPressed,
        isNull,
      );
      expect(tester.widget<ui.TonalButton>(sourceButton).onPressed, isNotNull);
      expect(
        tester
            .widget<ui.TonalButton>(
              find.byKey(const ValueKey('lua-dlc-add-all')),
            )
            .onPressed,
        isNotNull,
      );
      expect(candidateAction(tester, 201).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('lua-dlc-add-201')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      expect(find.byKey(const ValueKey('lua-dlc-current-201')), findsOneWidget);
      expect(service.additions.last.$2, isTrue);
      expect(candidateAction(tester, 201).selected, isTrue);
      expect(service.requestedSources, ['subscription:fixture']);

      supplement.complete();
      await tester.pumpAndSettle();

      expect(service.requestedSources, [
        'subscription:fixture',
        'subscription:fixture',
      ]);
      expect(
        service.candidateSnapshots.last.document.entries.map(
          (entry) => entry.appId,
        ),
        contains(201),
      );
      expect(
        tester.widget<ui.DashboardIconButton>(supplementButton).onPressed,
        isNotNull,
      );
      expect(store.detailRequests, initialDetails);
      expect(candidateAction(tester, 201).selected, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'finishing key supplementation after a source switch preserves official DLC',
    (tester) async {
      await mount(tester);
      final sourceButton = find.descendant(
        of: find.byKey(const ValueKey('lua-dlc-source')),
        matching: find.byType(ui.TonalButton),
      );
      await tester.tap(sourceButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixture source').last);
      await tester.pumpAndSettle();
      final supplement = Completer<void>();
      service.supplementGate = supplement;
      addTearDown(() {
        if (!supplement.isCompleted) supplement.complete();
      });

      await tester.tap(find.byKey(const ValueKey('lua-dlc-supplement-keys')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(service.supplementCalls, 1);

      await tester.tap(sourceButton);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Steam store').last);
      // Popup actions run once the shared return animation has completed.
      // The lookup's progress bar keeps pumpAndSettle from becoming idle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.byKey(const ValueKey('lua-dlc-supplement-keys')),
        findsNothing,
      );
      expectCandidateOrder(tester, [200, 201, 202, 203]);
      supplement.complete();
      await tester.pumpAndSettle();

      expectCandidateOrder(tester, [200, 201, 202, 203]);
      expect(find.text('Steam store'), findsNWidgets(2));
      expect(service.requestedSources, ['subscription:fixture']);
      expect(
        tester
            .widget<ui.MetaChip>(
              find.byKey(const ValueKey('lua-dlc-source-count')),
            )
            .label,
        '4',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('keeps existing DLC last in stable source order', (tester) async {
    library.lua = 'addappid(100)\naddappid(203)\naddappid(201)\n';
    await mount(tester);

    expectCandidateOrder(tester, [200, 202, 201, 203]);
    for (final appId in [201, 203]) {
      final button = candidateAction(tester, appId);
      expect(button.glyph, ui.AppGlyphs.check);
      expect(button.selected, isTrue);
      expect(button.onPressed, isNotNull);
      expect(button.tooltip, 'Already in Lua. Apply this source again');
      expect(
        find.descendant(
          of: candidate(appId),
          matching: find.byType(ui.MetaChip),
        ),
        findsOneWidget,
      );
    }
    for (final appId in [200, 202]) {
      final button = candidateAction(tester, appId);
      expect(button.glyph, ui.AppGlyphs.add);
      expect(button.selected, isFalse);
    }
    expect(find.text('Already in Lua'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('adding and removing DLC reorders compact source cards', (
    tester,
  ) async {
    library.lua = 'addappid(100)\naddappid(201)\naddappid(203)\n';
    await mount(tester);
    expectCandidateOrder(tester, [200, 202, 201, 203]);
    final heightBeforeAdding = tester.getSize(candidate(200)).height;

    await tester.tap(find.byKey(const ValueKey('lua-dlc-add-200')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expectCandidateOrder(tester, [202, 200, 201, 203]);
    expect(library.lua, contains('addappid(200)'));
    expect(
      tester.getSize(candidate(200)).height,
      closeTo(heightBeforeAdding, .01),
    );
    expect(candidateAction(tester, 200).glyph, ui.AppGlyphs.check);
    expect(candidateAction(tester, 200).selected, isTrue);
    final keyStatus = find.descendant(
      of: candidate(200),
      matching: find.byType(ui.MetaChip),
    );
    expect(keyStatus, findsOneWidget);
    final appIdLabel = find.descendant(
      of: candidate(200),
      matching: find.text('AppID 200'),
    );
    expect(
      tester.getCenter(keyStatus).dy,
      closeTo(tester.getCenter(appIdLabel).dy, 1),
    );
    expect(
      tester.getTopLeft(keyStatus).dx,
      greaterThan(tester.getTopRight(appIdLabel).dx),
    );
    expect(
      tester
          .widget<ui.MetaChip>(
            find.byKey(const ValueKey('lua-dlc-current-count')),
          )
          .label,
      '3',
    );

    await tester.tap(find.byKey(const ValueKey('lua-dlc-remove-201')));
    await tester.pumpAndSettle();

    expectCandidateOrder(tester, [201, 202, 200, 203]);
    expect(library.lua, isNot(contains('addappid(201)')));
    expect(find.byKey(const ValueKey('lua-dlc-current-201')), findsNothing);
    expect(candidateAction(tester, 201).glyph, ui.AppGlyphs.add);
    expect(candidateAction(tester, 201).selected, isFalse);
    expect(
      tester
          .widget<ui.MetaChip>(
            find.byKey(const ValueKey('lua-dlc-current-count')),
          )
          .label,
      '2',
    );
    expect(
      tester
          .widget<ui.MetaChip>(
            find.byKey(const ValueKey('lua-dlc-source-count')),
          )
          .label,
      '4',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'aligns independently scrolling panes with fades and outer bars',
    (tester) async {
      library.lua =
          'addappid(100)\naddappid(200)\naddappid(201)\n'
          'addappid(202)\naddappid(203)\n';
      await mount(tester, size: const Size(1280, 430));

      final currentHeader = find.byKey(
        const ValueKey('lua-dlc-current-header'),
      );
      final sourceHeader = find.byKey(const ValueKey('lua-dlc-source-header'));
      final currentList = find.byKey(const ValueKey('lua-dlc-current-list'));
      final sourceList = find.byKey(const ValueKey('lua-dlc-source-list'));
      final currentHeaderRect = tester.getRect(currentHeader);
      final sourceHeaderRect = tester.getRect(sourceHeader);
      final currentViewport = tester.getRect(currentList);
      final sourceViewport = tester.getRect(sourceList);

      expect(currentHeaderRect.top, closeTo(sourceHeaderRect.top, .01));
      expect(currentHeaderRect.bottom, closeTo(sourceHeaderRect.bottom, .01));
      expect(
        currentHeaderRect.height,
        greaterThanOrEqualTo(ui.TonalButtonSize.bar.button),
      );
      expect(
        tester
            .getCenter(
              find.descendant(
                of: currentHeader,
                matching: find.text('Current Lua'),
              ),
            )
            .dy,
        closeTo(
          tester
              .getCenter(
                find.descendant(
                  of: sourceHeader,
                  matching: find.text('Steam store'),
                ),
              )
              .dy,
          .01,
        ),
      );
      expect(currentViewport.top, closeTo(sourceViewport.top, .01));
      expect(currentViewport.bottom, closeTo(sourceViewport.bottom, .01));
      expect(
        currentViewport.top,
        greaterThanOrEqualTo(currentHeaderRect.bottom),
      );

      for (final pane in ['current', 'source']) {
        final fade = tester.widget<ui.FadeEdge>(
          find.byKey(ValueKey('lua-dlc-$pane-fade')),
        );
        expect(fade.side, ui.FadeEdgeSide.both);
        expect(fade.extent, 24);
        final scrollBarRect = tester.getRect(
          find.byKey(ValueKey('lua-dlc-$pane-scrollbar')),
        );
        final firstCard = tester.getRect(
          find.byKey(
            ValueKey(
              'lua-dlc-${pane == 'current' ? 'current' : 'candidate'}-200',
            ),
          ),
        );
        expect(scrollBarRect.right - firstCard.right, greaterThanOrEqualTo(24));
        expect(firstCard.top - currentViewport.top, closeTo(24, .01));
      }

      final currentController = tester
          .widget<ui.KeyedAnimatedList<LuaDlcEntry>>(currentList)
          .controller!;
      final sourceController = tester
          .widget<ui.KeyedAnimatedList<LuaDlcEntry>>(sourceList)
          .controller!;
      expect(currentController.position.maxScrollExtent, greaterThan(0));
      expect(sourceController.position.maxScrollExtent, greaterThan(0));

      sourceController.jumpTo(sourceController.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(currentController.offset, 0);
      expect(sourceController.offset, greaterThan(0));
      final sourceLastCard = tester.getRect(candidate(203));
      expect(sourceViewport.bottom - sourceLastCard.bottom, closeTo(24, .01));
      expect(sourceLastCard.top, greaterThanOrEqualTo(sourceViewport.top + 24));
      expect(tester.getRect(sourceHeader), sourceHeaderRect);
      expect(tester.getRect(currentHeader), currentHeaderRect);
      expect(tester.getRect(sourceList), sourceViewport);
      expect(tester.getRect(currentList), currentViewport);

      currentController.jumpTo(currentController.position.maxScrollExtent);
      await tester.pumpAndSettle();

      final currentLastCard = tester.getRect(
        find.byKey(const ValueKey('lua-dlc-current-203')),
      );
      expect(currentViewport.bottom - currentLastCard.bottom, closeTo(24, .01));
      expect(
        currentLastCard.top,
        greaterThanOrEqualTo(currentViewport.top + 24),
      );
      expect(
        sourceController.offset,
        sourceController.position.maxScrollExtent,
      );
      expect(tester.getRect(sourceHeader), sourceHeaderRect);
      expect(tester.getRect(currentHeader), currentHeaderRect);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
