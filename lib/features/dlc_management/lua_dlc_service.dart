import 'dart:convert';

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../content_sources/lua_import_summary.dart';
import '../content_sources/content_resolver.dart';
import '../content_sources/content_source_registry.dart';
import '../library/library_service.dart';
import '../steam_protocol/app_info.dart';
import '../store/store_service.dart';
import 'lua_dlc_document.dart';

export 'lua_dlc_document.dart';

enum LuaDlcSaveException implements Exception { missingLua, sourceChanged }

class LuaDlcCandidate {
  const LuaDlcCandidate({
    required this.luaEntry,
    this.name = '',
    this.headerImage = '',
  });

  final LuaDlcEntry luaEntry;
  final String name;
  final String headerImage;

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
  LuaDlcDocument document;

  int get appId => game.appId;

  List<LuaDlcCandidate> get officialDlc => [
    for (final id in officialDlcIds)
      LuaDlcCandidate(luaEntry: LuaDlcEntry(appId: id)),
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

  Future<LuaDlcSnapshot> load(GameEntry game, {Future<void>? cancelled}) async {
    final current = library.games
        .where((item) => item.appId == game.appId)
        .firstOrNull;
    final canEdit = current?.hasLua == true;
    final source = canEdit ? await library.readLua(game.appId) : '';
    final details = await store.details(game.appId, cancelled: cancelled);
    final ids = details.dlcIds.toSet().toList(growable: false);
    final knownDlcIds = await _classifyLuaDlcIds(
      targetAppId: game.appId,
      source: source,
      knownDlcIds: ids,
      cancelled: cancelled,
    );
    return LuaDlcSnapshot(
      game: current ?? game,
      source: source,
      officialDlcIds: ids,
      document: LuaDlcDocument.parse(
        source: source,
        targetAppId: game.appId,
        knownDlcIds: knownDlcIds,
      ),
      canEdit: canEdit,
      knownDlcIds: knownDlcIds,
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
    final knownDlcIds = await _classifyLuaDlcIds(
      targetAppId: snapshot.appId,
      source: sourceLua,
      knownDlcIds: snapshot.officialDlcIds,
      task: task,
    );
    final sourceDocument = LuaDlcDocument.parse(
      source: sourceLua,
      targetAppId: snapshot.appId,
      knownDlcIds: knownDlcIds,
    );

    _registerDlcIds(snapshot, knownDlcIds);
    return [
      for (final entry in sourceDocument.entries)
        LuaDlcCandidate(luaEntry: entry),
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

    final depotIds = <int, Set<int>>{};
    final officialIds = snapshot.officialDlcIds.toSet();
    final main = await sources.keyCache.cachedPublicAppMetadata(snapshot.appId);
    if (main != null) {
      for (final depot in main.depots) {
        final dlcId = depot.dlcAppId;
        if (dlcId != null && officialIds.contains(dlcId)) {
          depotIds.putIfAbsent(dlcId, () => {}).add(depot.depotId);
        }
      }
    }
    for (final dlcId in snapshot.officialDlcIds) {
      task?.checkCancelled();
      final detail = await sources.keyCache.cachedPublicAppMetadata(dlcId);
      if (detail != null) _addDlcDepots(depotIds, detail);
    }
    task?.checkCancelled();
    _registerDlcIds(snapshot, officialIds, dlcDepotIds: depotIds);

    final candidates = <LuaDlcCandidate>[];
    for (final dlcId in snapshot.officialDlcIds) {
      final keys = <int, String>{
        for (final depotId in snapshot.dlcDepotIds[dlcId] ?? const <int>{})
          depotId: ?cache.depotKeys[depotId],
      };
      candidates.add(
        LuaDlcCandidate(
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
    await sources.keyCache.loadPublicAppMetadata(snapshot.appId, task: task);
    for (final dlcId in snapshot.officialDlcIds) {
      task?.checkCancelled();
      await sources.keyCache.loadPublicAppMetadata(dlcId, task: task);
    }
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
      source: snapshot.source,
      targetAppId: snapshot.appId,
      knownDlcIds: snapshot._knownDlcIds,
      dlcDepotIds: snapshot.dlcDepotIds,
    );
  }

  Future<LuaDlcSaveResult> add(
    LuaDlcSnapshot snapshot,
    Iterable<LuaDlcEntry> additions, {
    bool manual = false,
  }) => _save(snapshot, snapshot.document.merge(additions, manual: manual));

  Future<LuaDlcSaveResult> remove(LuaDlcSnapshot snapshot, int appId) =>
      _save(snapshot, snapshot.document.remove(appId));

  Future<LuaDlcSaveResult> _save(
    LuaDlcSnapshot snapshot,
    LuaDlcEdit edit,
  ) async {
    final game = library.games
        .where((item) => item.appId == snapshot.appId)
        .firstOrNull;
    if (!snapshot.canEdit || game?.hasLua != true) {
      throw LuaDlcSaveException.missingLua;
    }
    if (await library.readLua(snapshot.appId) != snapshot.source) {
      throw LuaDlcSaveException.sourceChanged;
    }
    if (edit.changed == 0) {
      return LuaDlcSaveResult(
        snapshot: snapshot,
        changed: 0,
        validation: const LuaValidationResult(LuaValidationStatus.notNeeded),
      );
    }
    final validation = await library.saveLua(snapshot.appId, edit.source);
    return LuaDlcSaveResult(
      snapshot: LuaDlcSnapshot(
        game: game!,
        source: edit.source,
        officialDlcIds: snapshot.officialDlcIds,
        document: LuaDlcDocument.parse(
          source: edit.source,
          targetAppId: snapshot.appId,
          knownDlcIds: snapshot._knownDlcIds,
          dlcDepotIds: snapshot.dlcDepotIds,
        ),
        canEdit: true,
        dlcDepotIds: snapshot.dlcDepotIds,
        knownDlcIds: snapshot._knownDlcIds,
      ),
      changed: edit.changed,
      validation: validation,
    );
  }

  static void _addDlcDepots(Map<int, Set<int>> mappings, SteamAppInfo detail) =>
      mappings
          .putIfAbsent(detail.appId, () => {})
          .addAll(detail.depots.map((depot) => depot.depotId));

  Future<Set<int>> _classifyLuaDlcIds({
    required int targetAppId,
    required String source,
    required Iterable<int> knownDlcIds,
    Future<void>? cancelled,
    TaskContext? task,
  }) async {
    final known = knownDlcIds.toSet();
    final summary = LuaImportSummary.parse(
      source: source,
      targetAppId: targetAppId,
      storeDlcIds: known,
    );
    final candidates = summary.otherAppIds.toList(growable: false);
    for (var offset = 0; offset < candidates.length; offset += 50) {
      task?.checkCancelled();
      final batch = candidates.skip(offset).take(50).toList(growable: false);
      final Map<int, String> types;
      try {
        types = await store.typesForIds(batch, cancelled: cancelled);
      } on StoreException {
        continue;
      }
      for (final appId in batch) {
        task?.checkCancelled();
        if (types[appId]?.toLowerCase() != 'dlc') continue;
        try {
          final details = await store.details(appId, cancelled: cancelled);
          if (details.isDlc && details.parentGame?.appId == targetAppId) {
            known.add(appId);
          }
        } on StoreException {
          continue;
        }
      }
    }
    return known;
  }
}
