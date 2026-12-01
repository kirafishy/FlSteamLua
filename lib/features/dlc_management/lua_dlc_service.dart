import 'dart:convert';

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../content_sources/lua_import_summary.dart';
import '../content_sources/content_resolver.dart';
import '../content_sources/content_source_registry.dart';
import '../library/library_service.dart';
import '../steam_protocol/steam_dlc_catalog.dart';
import '../store/store_service.dart';
import 'lua_dlc_document.dart';

export 'lua_dlc_document.dart';
export '../steam_protocol/steam_dlc_catalog.dart';

enum LuaDlcSaveException implements Exception { missingLua, sourceChanged }

class LuaDlcCandidate {
  const LuaDlcCandidate({
    required this.luaEntry,
    this.name = '',
    this.headerImage = '',
    this.canAdd = true,
  });

  final LuaDlcEntry luaEntry;
  final String name;
  final String headerImage;
  final bool canAdd;

  int get appId => luaEntry.appId;
  String? get key => luaEntry.key;
  Map<int, String> get depotKeys => luaEntry.depotKeys;
  bool get hasKey => luaEntry.hasKey;
}

class LuaDlcSnapshot {
  LuaDlcSnapshot({
    required this.game,
    required this.source,
    required List<int> officialDlcIds,
    required this.document,
    required this.canEdit,
    Map<int, Set<int>> dlcDepotIds = const {},
    Iterable<int> knownDlcIds = const [],
    this.catalog,
  }) : officialDlcIds = List.unmodifiable(officialDlcIds),
       dlcDepotIds = {
         for (final entry in dlcDepotIds.entries)
           entry.key: Set<int>.of(entry.value),
       },
       _knownDlcIds = {...officialDlcIds, ...knownDlcIds};

  final GameEntry game;
  final String source;
  final List<int> officialDlcIds;
  final bool canEdit;
  final Map<int, Set<int>> dlcDepotIds;
  final Set<int> _knownDlcIds;
  SteamDlcCatalog? catalog;
  LuaDlcDocument document;

  int get appId => game.appId;

  bool get isDirty => document.source != source;

  SteamDlcInfo infoFor(int appId) =>
      catalog?.dlcs[appId] ?? SteamDlcInfo(appId: appId);

  Set<int> missingDepotKeys(LuaDlcEntry entry) => {
    for (final id in dlcDepotIds[entry.appId] ?? const <int>{})
      if (!entry.depotKeys.containsKey(id) &&
          !(id == entry.appId && entry.key != null))
        id,
  };

  List<LuaDlcCandidate> get officialDlc => [
    for (final id in officialDlcIds)
      LuaDlcCandidate(
        luaEntry: LuaDlcEntry(appId: id),
        name: infoFor(id).name,
        headerImage: infoFor(id).imageUrl,
        canAdd: infoFor(id).depotKind == DlcDepotKind.shared,
      ),
  ];
}

class LuaDlcSaveResult {
  const LuaDlcSaveResult({
    required this.snapshot,
    required this.changed,
    required this.validation,
  });

  final LuaDlcSnapshot snapshot;
  final int changed;
  final LuaValidationResult validation;
}

class LuaDlcService {
  LuaDlcService({
    required this.library,
    required this.store,
    required this.sources,
    required this.resolver,
  });

  final LibraryService library;
  final StoreService store;
  final ContentSourceRegistry sources;
  final ContentResolver resolver;
  late final SteamDlcCatalogService _catalogs = SteamDlcCatalogService(
    keyCache: sources.keyCache,
  );

  Future<LuaDlcSnapshot> load(
    GameEntry game, {
    Future<void>? cancelled,
    bool forceRefresh = false,
  }) async {
    final current = library.games
        .where((item) => item.appId == game.appId)
        .firstOrNull;
    final canEdit = current?.hasLua == true;
    final source = canEdit ? await library.readLua(game.appId) : '';
    var catalog = await _catalogs.load(game.appId, forceRefresh: forceRefresh);
    catalog = await _classifyLuaDlcIds(catalog, source);
    final ids = catalog.dlcIds;
    return LuaDlcSnapshot(
      game: current ?? game,
      source: source,
      officialDlcIds: ids,
      document: LuaDlcDocument.parse(
        source: source,
        targetAppId: game.appId,
        knownDlcIds: ids,
        dlcDepotIds: catalog.dlcDepotIds,
      ),
      canEdit: canEdit,
      knownDlcIds: ids,
      dlcDepotIds: catalog.dlcDepotIds,
      catalog: catalog,
    );
  }

  Future<List<LuaDlcCandidate>> candidates(
    LuaDlcSnapshot snapshot, {
    String? sourceId,
    TaskContext? task,
  }) async {
    task?.checkCancelled();
    if (sourceId == null) return snapshot.officialDlc;

    final source = sources.source(sourceId);
    if (source.kind == ContentSourceKind.subscription) {
      return _subscriptionCandidates(snapshot, sourceId, task: task);
    }

    final bundle = await resolver.resolve(
      snapshot.appId,
      ContentPlan(
        luaSourceId: sourceId,
        dlcIds: snapshot.officialDlcIds.toSet(),
      ),
      task: task,
    );
    task?.checkCancelled();
    final sourceLua = utf8.decode(bundle.lua!.bytes);
    final catalog = await _classifyLuaDlcIds(
      snapshot.catalog!,
      sourceLua,
      task: task,
    );
    _applyCatalog(snapshot, catalog);
    final knownDlcIds = catalog.dlcIds;
    final sourceDocument = LuaDlcDocument.parse(
      source: sourceLua,
      targetAppId: snapshot.appId,
      knownDlcIds: knownDlcIds,
      dlcDepotIds: snapshot.dlcDepotIds,
    );

    _registerDlcIds(snapshot, knownDlcIds);
    return [
      for (final entry in sourceDocument.entries)
        LuaDlcCandidate(
          luaEntry: entry,
          name: snapshot.infoFor(entry.appId).name,
          headerImage: snapshot.infoFor(entry.appId).imageUrl,
        ),
    ];
  }

  Future<List<LuaDlcCandidate>> _subscriptionCandidates(
    LuaDlcSnapshot snapshot,
    String sourceId, {
    TaskContext? task,
  }) async {
    var cache = await sources.readKeyCache(sourceId);
    if (cache.depotKeys.isEmpty && cache.appTokens.isEmpty) {
      await sources.update(sourceId, task: task);
      cache = await sources.readKeyCache(sourceId);
    }
    task?.checkCancelled();

    final candidates = <LuaDlcCandidate>[];
    for (final dlcId in snapshot.officialDlcIds) {
      final info = snapshot.infoFor(dlcId);
      final keys = <int, String>{
        for (final depotId in snapshot.dlcDepotIds[dlcId] ?? const <int>{})
          depotId: ?cache.depotKeys[depotId],
      };
      candidates.add(
        LuaDlcCandidate(
          name: info.name,
          headerImage: info.imageUrl,
          canAdd: switch (info.depotKind) {
            DlcDepotKind.shared => true,
            DlcDepotKind.separate => info.depotIds.every(keys.containsKey),
            DlcDepotKind.unknown => false,
          },
          luaEntry: LuaDlcEntry(
            appId: dlcId,
            // An AppID is a key target only when public metadata identifies
            // a depot with that exact ID. Tokens always belong to AppIDs.
            key: keys[dlcId],
            depotKeys: Map.unmodifiable(keys),
            token: cache.appTokens[dlcId],
          ),
        ),
      );
    }
    return candidates;
  }

  Future<void> supplementKeys(
    LuaDlcSnapshot snapshot, {
    TaskContext? task,
  }) async {
    await resolveMetadata(snapshot, task: task);
  }

  Future<void> resolveMetadata(
    LuaDlcSnapshot snapshot, {
    Iterable<int>? ids,
    TaskContext? task,
    bool forceRefresh = false,
  }) async {
    final catalog = await _catalogs.resolve(
      snapshot.catalog!,
      ids: ids,
      task: task,
      forceRefresh: forceRefresh,
    );
    _applyCatalog(snapshot, catalog);
  }

  void _applyCatalog(LuaDlcSnapshot snapshot, SteamDlcCatalog catalog) {
    final merged = _catalogs.merge(snapshot.catalog!, catalog);
    snapshot.catalog = merged;
    snapshot.dlcDepotIds.clear();
    _registerDlcIds(snapshot, merged.dlcIds, dlcDepotIds: merged.dlcDepotIds);
  }

  static void _registerDlcIds(
    LuaDlcSnapshot snapshot,
    Iterable<int> knownDlcIds, {
    Map<int, Set<int>> dlcDepotIds = const {},
  }) {
    snapshot._knownDlcIds.addAll(knownDlcIds);
    for (final entry in dlcDepotIds.entries) {
      snapshot.dlcDepotIds.putIfAbsent(entry.key, () => {}).addAll(entry.value);
    }
    snapshot.document = LuaDlcDocument.parse(
      source: snapshot.document.source,
      targetAppId: snapshot.appId,
      knownDlcIds: snapshot._knownDlcIds,
      dlcDepotIds: snapshot.dlcDepotIds,
    );
  }

  int stageAdd(
    LuaDlcSnapshot snapshot,
    Iterable<LuaDlcEntry> additions, {
    bool manual = false,
  }) => _stage(snapshot, snapshot.document.merge(additions, manual: manual));

  int stageAddCandidates(
    LuaDlcSnapshot snapshot,
    Iterable<LuaDlcCandidate> candidates, {
    bool manual = false,
  }) => stageAdd(
    snapshot,
    candidates
        .where((candidate) => candidate.canAdd)
        .map((candidate) => candidate.luaEntry),
    manual: manual,
  );

  int stageRemove(LuaDlcSnapshot snapshot, int appId) =>
      _stage(snapshot, snapshot.document.remove(appId));

  int _stage(LuaDlcSnapshot snapshot, LuaDlcEdit edit) {
    if (!snapshot.canEdit) throw LuaDlcSaveException.missingLua;
    if (edit.changed == 0) return 0;
    snapshot.document = LuaDlcDocument.parse(
      source: edit.source,
      targetAppId: snapshot.appId,
      knownDlcIds: snapshot._knownDlcIds,
      dlcDepotIds: snapshot.dlcDepotIds,
    );
    return edit.changed;
  }

  Future<LuaDlcSaveResult> saveDraft(LuaDlcSnapshot snapshot) async {
    final game = library.games
        .where((item) => item.appId == snapshot.appId)
        .firstOrNull;
    if (!snapshot.canEdit || game?.hasLua != true) {
      throw LuaDlcSaveException.missingLua;
    }
    if (await library.readLua(snapshot.appId) != snapshot.source) {
      throw LuaDlcSaveException.sourceChanged;
    }
    if (!snapshot.isDirty) {
      return LuaDlcSaveResult(
        snapshot: snapshot,
        changed: 0,
        validation: const LuaValidationResult(LuaValidationStatus.notNeeded),
      );
    }
    final draft = snapshot.document.source;
    final validation = await library.saveLua(snapshot.appId, draft);
    return LuaDlcSaveResult(
      snapshot: LuaDlcSnapshot(
        game: game!,
        source: draft,
        officialDlcIds: snapshot.officialDlcIds,
        document: LuaDlcDocument.parse(
          source: draft,
          targetAppId: snapshot.appId,
          knownDlcIds: snapshot._knownDlcIds,
          dlcDepotIds: snapshot.dlcDepotIds,
        ),
        canEdit: true,
        dlcDepotIds: snapshot.dlcDepotIds,
        knownDlcIds: snapshot._knownDlcIds,
        catalog: snapshot.catalog,
      ),
      changed: 1,
      validation: validation,
    );
  }

  Future<SteamDlcCatalog> _classifyLuaDlcIds(
    SteamDlcCatalog catalog,
    String source, {
    TaskContext? task,
  }) async {
    final summary = LuaImportSummary.parse(
      source: source,
      targetAppId: catalog.appId,
      storeDlcIds: catalog.dlcIds,
    );
    return _catalogs.classify(catalog, summary.otherAppIds, task: task);
  }
}
