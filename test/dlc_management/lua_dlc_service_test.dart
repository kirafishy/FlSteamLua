import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/content_sources/content_resolver.dart';
import 'package:fl_steam_lua/features/content_sources/content_source_registry.dart';
import 'package:fl_steam_lua/features/dlc_management/lua_dlc_service.dart';
import 'package:fl_steam_lua/features/key_cache/key_cache_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:fl_steam_lua/features/store/store_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

String _protect(String value) => base64Encode(utf8.encode(value));
String _unprotect(String value) => utf8.decode(base64Decode(value));
String _key(String character) => List.filled(64, character).join();

class _Library extends LibraryService {
  _Library({required super.paths, required super.settings});

  final List<GameEntry> entries = [];
  String lua = '';
  String? saved;
  LuaValidationResult validation = const LuaValidationResult(
    LuaValidationStatus.requested,
  );

  @override
  List<GameEntry> get games => List.unmodifiable(entries);

  @override
  Future<String> readLua(int appId) async => lua;

  @override
  Future<LuaValidationResult> saveLua(int appId, String content) async {
    saved = content;
    lua = content;
    return validation;
  }
}

class _Store extends StoreService {
  StoreGameDetails? fixture;
  Object? failure;
  final Map<int, StoreGameDetails> detailsById = {};
  final Map<int, String> typesById = {};
  final Set<int> failedIds = {};
  final requestedIds = <int>[];
  final requestedTypeIds = <List<int>>[];

  @override
  Future<StoreGameDetails> details(int appId, {Future<void>? cancelled}) async {
    requestedIds.add(appId);
    final error = failure;
    if (error != null) throw error;
    if (failedIds.contains(appId)) {
      throw StoreException('Steam details are unavailable for $appId');
    }
    return detailsById[appId] ?? fixture!;
  }

  @override
  Future<Map<int, String>> typesForIds(
    Iterable<int> appIds, {
    Future<void>? cancelled,
  }) async {
    final ids = appIds.toList(growable: false);
    requestedTypeIds.add(ids);
    return {for (final id in ids) id: ?typesById[id]};
  }
}

class _Registry implements ContentSourceRegistry {
  _Registry(this.keyCache);

  @override
  final KeyCacheService keyCache;
  final Map<String, ContentSourceDefinition> definitions = {};
  final Map<String, ContentSourcePayload> payloads = {};
  final requestedDlcIds = <Set<int>>[];

  @override
  ContentSourceDefinition source(String id) => definitions[id]!;

  @override
  Future<ContentSourcePayload> fetch(
    String sourceId,
    int appId, {
    required Set<ContentCapability> requestedCapabilities,
    ({int depotId, String manifestId})? manifestRequest,
    List<ManifestPin> manifestPins = const [],
    Set<int> dlcIds = const {},
    bool pinManifests = false,
    bool refreshMetadata = true,
    TaskContext? task,
  }) async {
    requestedDlcIds.add(Set.of(dlcIds));
    return payloads[sourceId]!;
  }

  @override
  Future<KeyCacheData> readKeyCache(String sourceId) =>
      keyCache.readCache(sourceId.substring(sourceId.indexOf(':') + 1));

  @override
  Future<void> update(String sourceId, {TaskContext? task}) => keyCache.update(
    sourceId.substring(sourceId.indexOf(':') + 1),
    task: task,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory directory;
  late AppPaths paths;
  late SettingsStore settings;
  late _Library library;
  late _Store store;
  late KeyCacheService keyCache;
  late _Registry registry;
  late ContentResolver resolver;
  late LuaDlcService service;
  late Map<int, Map<String, dynamic>> metadataById;
  late Map<String, Map<String, String>> depotKeysByHost;
  late Map<String, Map<String, String>> tokensByHost;
  late List<(int, String?)> metadataCalls;
  late List<Uri> httpCalls;

  const game = GameEntry(
    appId: 100,
    name: 'Fixture game',
    luaPath: 'C:/FixtureSteam/config/lua/100.lua',
  );
  const lua = 'addappid(100)\naddappid(200)\n';
  final key = _key('a');
  final otherKey = _key('b');
  final sameIdKey = _key('c');

  void officialDlcIds(List<int> ids) {
    store.fixture = StoreGameDetails(
      appId: game.appId,
      name: game.name,
      headerImage: '',
      dlcIds: ids,
    );
  }

  Future<void> selectSource(String id, ContentSourceKind kind) async {
    registry.definitions[id] = ContentSourceDefinition(
      id: id,
      name: 'Fixture source',
      kind: kind,
      capabilities: const {ContentCapability.lua},
    );
    if (kind == ContentSourceKind.subscription) return;
    registry.payloads[id] = ContentSourcePayload(
      artifacts: [
        ContentArtifact(
          filename: '100.lua',
          bytes: utf8.encode(
            'addappid(100)\n'
            'addappid(200)\n'
            'addappid(201)\n'
            'addappid(2101, 1, "$key")\n'
            'addappid(2202, 1, "$key")\n',
          ),
          capability: ContentCapability.lua,
          sourceId: id,
        ),
      ],
    );
  }

  Future<void> addSubscription(
    String id, {
    required Map<String, String> depotKeys,
    required Map<String, String> tokens,
    bool update = true,
  }) async {
    final host = '$id.invalid';
    depotKeysByHost[host] = depotKeys;
    tokensByHost[host] = tokens;
    await keyCache.upsert(
      KeyCacheSubscription(
        id: id,
        name: '$id source',
        depotKeysUrl: 'https://$host/depotkeys.json',
        tokenKeysUrl: 'https://$host/tokens.json',
      ),
    );
    await selectSource('subscription:$id', ContentSourceKind.subscription);
    if (update) await keyCache.update(id);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('fl-lua-dlc-service-');
    paths = AppPaths(p.join(directory.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    library = _Library(paths: paths, settings: settings)
      ..entries.add(game)
      ..lua = lua;
    store = _Store()
      ..fixture = const StoreGameDetails(
        appId: 100,
        name: 'Fixture game',
        headerImage: '',
        dlcIds: [200, 200],
      );
    metadataCalls = [];
    httpCalls = [];
    metadataById = {
      100: {
        'common': {'name': 'Fixture game'},
        'extended': {'listofdlc': '200,201'},
        'depots': {
          '2101': {'dlcappid': '200'},
        },
      },
      200: {
        'common': {'name': 'Fixture DLC'},
        'depots': {'2202': <String, dynamic>{}},
      },
      201: {
        'common': {'name': 'Second fixture DLC'},
        'depots': <String, dynamic>{},
      },
    };
    depotKeysByHost = {
      'fixture.invalid': {'200': sameIdKey, '2101': key, '2202': key},
    };
    tokensByHost = {
      'fixture.invalid': {'100': '123', '200': '456'},
    };
    keyCache = KeyCacheService(
      paths: paths,
      settings: settings,
      protect: _protect,
      unprotect: _unprotect,
      metadataLoader: (id, token) async {
        metadataCalls.add((id, token));
        return SteamAppInfo.fromData(id, metadataById[id]!);
      },
      httpClient: MockClient((request) async {
        httpCalls.add(request.url);
        return http.Response(
          request.url.path.endsWith('depotkeys.json')
              ? jsonEncode(depotKeysByHost[request.url.host]!)
              : jsonEncode(tokensByHost[request.url.host]!),
          200,
        );
      }),
    );
    await keyCache.upsert(
      const KeyCacheSubscription(
        id: 'fixture',
        name: 'Fixture source',
        depotKeysUrl: 'https://fixture.invalid/depotkeys.json',
        tokenKeysUrl: 'https://fixture.invalid/tokens.json',
      ),
    );
    await keyCache.update('fixture');
    registry = _Registry(keyCache);
    resolver = ContentResolver(registry);
    service = LuaDlcService(
      library: library,
      store: store,
      sources: registry,
      resolver: resolver,
    );
    httpCalls.clear();
  });

  tearDown(() async {
    keyCache.dispose();
    library.dispose();
    store.dispose();
    settings.dispose();
    await directory.delete(recursive: true);
  });

  test('loads the official DLC list and classifies the current Lua', () async {
    final snapshot = await service.load(game);

    expect(snapshot.officialDlcIds, [200]);
    expect(snapshot.canEdit, isTrue);
    expect(snapshot.source, lua);
    expect(snapshot.document.entries.map((entry) => entry.appId), [200]);
    expect(snapshot.officialDlc.first.appId, 200);
  });

  test(
    'does not convert an official lookup failure into an empty list',
    () async {
      store.failure = const StoreException('Steam is offline');

      await expectLater(service.load(game), throwsA(isA<StoreException>()));
    },
  );

  test(
    'script content sources supply DLC candidates without depot metadata',
    () async {
      await selectSource('script:fixture', ContentSourceKind.script);
      registry.payloads['script:fixture'] = ContentSourcePayload(
        artifacts: [
          ContentArtifact(
            filename: '100.lua',
            bytes: utf8.encode('addappid(100)\naddappid(200, 1, "$key")\n'),
            capability: ContentCapability.lua,
            sourceId: 'script:fixture',
          ),
        ],
      );
      final snapshot = await service.load(game);

      final candidates = await service.candidates(
        snapshot,
        sourceId: 'script:fixture',
      );

      expect(registry.requestedDlcIds, [
        <int>{200},
      ]);
      expect(candidates.map((candidate) => candidate.appId), [200]);
      expect(candidates.single.hasKey, isTrue);
    },
  );

  test(
    'adds related off-list DLC and remembers its identity after reloading',
    () async {
      store.detailsById[300] = const StoreGameDetails(
        appId: 300,
        name: 'Unlisted DLC',
        headerImage: '',
        type: 'dlc',
        parentGame: StoreGame(
          appId: 100,
          name: 'Fixture game',
          headerImage: '',
        ),
      );
      store.typesById[300] = 'dlc';
      store.detailsById[301] = const StoreGameDetails(
        appId: 301,
        name: 'Another game DLC',
        headerImage: '',
        type: 'dlc',
        parentGame: StoreGame(
          appId: 999,
          name: 'Unrelated game',
          headerImage: '',
        ),
      );
      store.typesById[301] = 'dlc';
      store.detailsById[302] = const StoreGameDetails(
        appId: 302,
        name: 'Ordinary app',
        headerImage: '',
        type: 'game',
        parentGame: StoreGame(
          appId: 100,
          name: 'Fixture game',
          headerImage: '',
        ),
      );
      store.typesById[302] = 'game';
      store.typesById[303] = 'dlc';
      store.failedIds.add(303);
      await selectSource('script:fixture', ContentSourceKind.script);
      registry.payloads['script:fixture'] = ContentSourcePayload(
        artifacts: [
          ContentArtifact(
            filename: '100.lua',
            bytes: utf8.encode(
              'addappid(100)\n'
              'addappid(300)\n'
              'addappid(301)\n'
              'addappid(302)\n'
              // This depot-like ID passes the type lookup but its details are
              // unavailable, so it must not become a DLC candidate.
              'addappid(303)\n',
            ),
            capability: ContentCapability.lua,
            sourceId: 'script:fixture',
          ),
        ],
      );
      final snapshot = await service.load(game);

      final candidates = await service.candidates(
        snapshot,
        sourceId: 'script:fixture',
      );

      expect(candidates.map((candidate) => candidate.appId), [300]);
      expect(store.requestedTypeIds.first, [300, 301, 302, 303]);
      expect(store.requestedIds, containsAll([100, 300, 301, 303]));
      final added = await service.add(
        snapshot,
        candidates.map((candidate) => candidate.luaEntry),
      );
      expect(added.changed, 1);
      expect(library.lua, contains('addappid(300)'));

      final refreshed = await service.load(game);
      expect(refreshed.document.entries.map((entry) => entry.appId), [
        200,
        300,
      ]);
    },
  );

  test(
    'subscription candidates use official IDs and cached public associations only',
    () async {
      await selectSource(
        'subscription:fixture',
        ContentSourceKind.subscription,
      );
      final snapshot = await service.load(game);
      final storeRequests = List<int>.of(store.requestedIds);

      final initial = await service.candidates(
        snapshot,
        sourceId: 'subscription:fixture',
      );

      expect(initial.map((candidate) => candidate.appId), [200]);
      expect(initial.single.key, isNull);
      expect(initial.single.depotKeys, isEmpty);
      expect(initial.single.hasKey, isFalse);
      expect(initial.single.luaEntry.token, '456');
      expect(metadataCalls, isEmpty);
      expect(httpCalls, isEmpty);
      expect(registry.requestedDlcIds, isEmpty);
      expect(store.requestedIds, storeRequests);
      expect(store.requestedTypeIds, isEmpty);

      await service.supplementKeys(snapshot);
      expect(metadataCalls, unorderedEquals([(100, null), (200, null)]));
      metadataCalls.clear();
      final cached = await service.candidates(
        snapshot,
        sourceId: 'subscription:fixture',
      );

      expect(cached.map((candidate) => candidate.appId), [200]);
      expect(cached.single.key, isNull);
      expect(cached.single.depotKeys, {2101: key, 2202: key});
      expect(cached.single.luaEntry.token, '456');
      expect(snapshot.dlcDepotIds[200], {2101, 2202});
      expect(snapshot.document.entries.single.depotKeys, isEmpty);
      expect(snapshot.document.entries.single.hasKey, isFalse);
      expect(metadataCalls, isEmpty);
      expect(httpCalls, isEmpty);
      expect(registry.requestedDlcIds, isEmpty);
      expect(store.requestedIds, storeRequests);
      expect(library.lua, lua);
      expect(library.saved, isNull);
    },
  );

  test(
    'an uncached subscription downloads once and uses the updated cache',
    () async {
      await addSubscription(
        'fresh',
        depotKeys: {'200': sameIdKey},
        tokens: {'100': '700', '200': '789'},
        update: false,
      );
      final snapshot = await service.load(game);

      final initial = await service.candidates(
        snapshot,
        sourceId: 'subscription:fresh',
      );
      final repeated = await service.candidates(
        snapshot,
        sourceId: 'subscription:fresh',
      );

      expect(initial.single.luaEntry.token, '789');
      expect(repeated.single.luaEntry.token, '789');
      expect(initial.single.hasKey, isFalse);
      expect(httpCalls, hasLength(2));
      expect(httpCalls.map((uri) => uri.host).toSet(), {'fresh.invalid'});
      expect(httpCalls.map((uri) => uri.path).toList()..sort(), [
        '/depotkeys.json',
        '/tokens.json',
      ]);
      expect(metadataCalls, isEmpty);
      expect(registry.requestedDlcIds, isEmpty);
      expect(store.requestedIds, [100]);
      expect(store.requestedTypeIds, isEmpty);
      expect(library.saved, isNull);
    },
  );

  test(
    'public associations are reused across sources and fresh snapshots',
    () async {
      officialDlcIds([200, 201]);
      await selectSource(
        'subscription:fixture',
        ContentSourceKind.subscription,
      );
      await addSubscription(
        'other',
        depotKeys: {'2101': otherKey, '2202': otherKey},
        tokens: {'100': '900', '200': '987', '201': '654'},
      );
      httpCalls.clear();
      final snapshot = await service.load(game);

      await service.supplementKeys(snapshot);
      final first = await service.candidates(
        snapshot,
        sourceId: 'subscription:fixture',
      );
      final second = await service.candidates(
        snapshot,
        sourceId: 'subscription:other',
      );
      final official = await service.candidates(snapshot);

      expect(
        metadataCalls,
        unorderedEquals([(100, null), (200, null), (201, null)]),
      );
      expect(first.map((candidate) => candidate.appId), [200, 201]);
      expect(first.first.depotKeys, {2101: key, 2202: key});
      expect(first.first.luaEntry.token, '456');
      expect(second.first.depotKeys, {2101: otherKey, 2202: otherKey});
      expect(second.first.luaEntry.token, '987');
      expect(second.last.hasKey, isFalse);
      expect(second.last.luaEntry.token, '654');
      expect(official.map((candidate) => candidate.appId), [200, 201]);
      expect(official.every((candidate) => !candidate.hasKey), isTrue);
      expect(
        official.every((candidate) => candidate.luaEntry.token == null),
        isTrue,
      );
      expect(snapshot.dlcDepotIds[200], {2101, 2202});
      expect((await keyCache.cachedPublicAppMetadata(201))!.depots, isEmpty);

      final refreshed = await service.load(game);
      await service.supplementKeys(refreshed);
      final reused = await service.candidates(
        refreshed,
        sourceId: 'subscription:other',
      );

      expect(reused.first.depotKeys, {2101: otherKey, 2202: otherKey});
      expect(refreshed.dlcDepotIds[200], {2101, 2202});
      expect(
        metadataCalls,
        unorderedEquals([(100, null), (200, null), (201, null)]),
      );
      expect(httpCalls, isEmpty);
      expect(registry.requestedDlcIds, isEmpty);
      expect(store.requestedIds, [100, 100]);
      expect(store.requestedTypeIds, isEmpty);
      expect(library.lua, lua);
      expect(library.saved, isNull);
    },
  );

  test('only a verified same-ID depot becomes a direct DLC key', () async {
    metadataById[200] = {
      'common': {'name': 'Fixture DLC'},
      'depots': {'200': <String, dynamic>{}, '2202': <String, dynamic>{}},
    };
    await selectSource('subscription:fixture', ContentSourceKind.subscription);
    final snapshot = await service.load(game);
    await service.supplementKeys(snapshot);

    final candidates = await service.candidates(
      snapshot,
      sourceId: 'subscription:fixture',
    );
    final candidate = candidates.single;
    expect(candidate.key, sameIdKey);
    expect(candidate.depotKeys[2101], key);
    expect(candidate.depotKeys[2202], key);

    final added = await service.add(snapshot, [candidate.luaEntry]);
    expect(added.changed, 1);
    expect(library.lua, contains('addappid(200, 1, "$sameIdKey")'));
    expect(library.lua, contains('addappid(2101, 1, "$key")'));
    expect(library.lua, contains('addappid(2202, 1, "$key")'));
    expect(added.snapshot.document.entries.single.key, sameIdKey);
  });

  test(
    'batch protects depot keys and manual AppID-only application clears them',
    () async {
      await selectSource(
        'subscription:fixture',
        ContentSourceKind.subscription,
      );
      final snapshot = await service.load(game);
      await service.supplementKeys(snapshot);
      final keyed = await service.candidates(
        snapshot,
        sourceId: 'subscription:fixture',
      );
      final added = await service.add(
        snapshot,
        keyed.map((candidate) => candidate.luaEntry),
      );

      expect(added.changed, 1);
      expect(added.validation.status, LuaValidationStatus.requested);
      expect(library.lua, contains('addappid(200)'));
      expect(library.lua, isNot(contains('addappid(200, 1')));
      expect(library.lua, contains('addappid(2101, 1, "$key")'));
      expect(library.lua, contains('addappid(2202, 1, "$key")'));
      expect(library.lua, contains('addtoken(200, "456")'));
      final keyedLua = library.lua;
      final official = await service.candidates(added.snapshot);
      final protected = await service.add(
        added.snapshot,
        official.map((candidate) => candidate.luaEntry),
      );

      expect(protected.changed, 0);
      expect(library.lua, keyedLua);
      final manual = await service.add(
        protected.snapshot,
        official.map((candidate) => candidate.luaEntry),
        manual: true,
      );

      expect(manual.changed, 1);
      expect(library.lua, contains('addappid(200)'));
      expect(library.lua, isNot(contains('addappid(2101')));
      expect(library.lua, isNot(contains('addappid(2202')));
      expect(library.lua, contains('addtoken(200, "456")'));
      expect(manual.snapshot.document.entries.single.hasKey, isFalse);
    },
  );

  test('a missing DLC cache token preserves the existing Lua token', () async {
    tokensByHost['fixture.invalid']!.remove('200');
    await keyCache.update('fixture');
    await selectSource('subscription:fixture', ContentSourceKind.subscription);
    library.lua = '${lua}addtoken(200, "789")\n';
    final snapshot = await service.load(game);
    await service.supplementKeys(snapshot);

    final candidates = await service.candidates(
      snapshot,
      sourceId: 'subscription:fixture',
    );
    expect(candidates.single.luaEntry.token, isNull);
    final added = await service.add(
      snapshot,
      candidates.map((candidate) => candidate.luaEntry),
      manual: true,
    );

    expect(added.changed, 1);
    expect(library.lua, contains('addtoken(200, "789")'));
    expect(library.lua, isNot(contains('addtoken(200, "123")')));
    expect(RegExp(r'addtoken\(200').allMatches(library.lua), hasLength(1));
  });

  test(
    'add and remove save through library validation and refresh the snapshot',
    () async {
      officialDlcIds([200, 201]);
      final snapshot = await service.load(game);
      await selectSource(
        'subscription:fixture',
        ContentSourceKind.subscription,
      );
      await service.candidates(snapshot, sourceId: 'subscription:fixture');
      final added = await service.add(snapshot, const [
        LuaDlcEntry(appId: 201),
      ]);

      expect(added.changed, 1);
      expect(library.saved, contains('addappid(201)'));
      expect(added.validation.status, LuaValidationStatus.requested);
      expect(added.snapshot.source, library.saved);

      final removed = await service.remove(added.snapshot, 200);
      expect(removed.changed, 1);
      expect(library.saved, isNot(contains('addappid(200)')));
    },
  );

  test('stale Lua is rejected before a write', () async {
    final snapshot = await service.load(game);
    library.lua = '$lua-- changed externally\n';

    await expectLater(
      service.add(snapshot, const [LuaDlcEntry(appId: 200)]),
      throwsA(equals(LuaDlcSaveException.sourceChanged)),
    );
    expect(library.saved, isNull);
  });

  test('games without a Lua file are readable but cannot be edited', () async {
    library.entries.clear();
    final snapshot = await service.load(game);

    expect(snapshot.canEdit, isFalse);
    expect(snapshot.source, isEmpty);
    expect(snapshot.officialDlcIds, [200]);
    await expectLater(
      service.add(snapshot, const [LuaDlcEntry(appId: 200)]),
      throwsA(equals(LuaDlcSaveException.missingLua)),
    );
  });
}
