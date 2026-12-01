import '../content_sources/lua_import_summary.dart';

class LuaDlcEntry {
  const LuaDlcEntry({
    required this.appId,
    this.key,
    this.depotKeys = const {},
    this.token,
  });

  final int appId;
  final String? key;
  final Map<int, String> depotKeys;
  final String? token;

  bool get hasKey => key != null || depotKeys.isNotEmpty;
}

class LuaDlcEdit {
  const LuaDlcEdit(this.source, this.changed);

  final String source;
  final int changed;
}

/// Reads and edits DLC `addappid` calls while leaving the rest of the Lua text
/// in place. DLC identity comes from the official AppID list passed by caller.
class LuaDlcDocument {
  LuaDlcDocument._({
    required this.source,
    required this.targetAppId,
    required this._knownDlcIds,
    required this._dlcDepotIds,
    required this._summary,
    required this.entries,
  });

  factory LuaDlcDocument.parse({
    required String source,
    required int targetAppId,
    required Iterable<int> knownDlcIds,
    Map<int, Set<int>> dlcDepotIds = const {},
  }) {
    if (targetAppId <= 0 || targetAppId > 0xffffffff) {
      throw ArgumentError.value(targetAppId, 'targetAppId');
    }

    final known = knownDlcIds
        .where((id) => id > 0 && id <= 0xffffffff && id != targetAppId)
        .toSet();
    final depots = <int, Set<int>>{
      for (final entry in dlcDepotIds.entries)
        if (known.contains(entry.key))
          entry.key: Set.unmodifiable(
            entry.value.where((id) => id > 0 && id <= 0xffffffff),
          ),
    };
    final summary = LuaImportSummary.parse(
      source: source,
      targetAppId: targetAppId,
      storeDlcIds: known,
    );
    final appCommands = summary.commands
        .where((command) => command.kind == LuaImportCommandKind.addAppId)
        .toList(growable: false);
    final configuredIds = <int>{};
    for (final command in appCommands) {
      if (known.contains(command.appId)) configuredIds.add(command.appId);
      for (final entry in depots.entries) {
        if (entry.value.contains(command.appId)) configuredIds.add(entry.key);
      }
    }

    final entries = <LuaDlcEntry>[
      for (final appId in configuredIds)
        _readEntry(
          appId,
          appCommands,
          summary.commands,
          depots[appId] ?? const {},
        ),
    ];
    return LuaDlcDocument._(
      source: source,
      targetAppId: targetAppId,
      knownDlcIds: Set.unmodifiable(known),
      dlcDepotIds: Map.unmodifiable(depots),
      summary: summary,
      entries: List.unmodifiable(entries),
    );
  }

  final String source;
  final int targetAppId;
  final Set<int> _knownDlcIds;
  final Map<int, Set<int>> _dlcDepotIds;
  final LuaImportSummary _summary;
  final List<LuaDlcEntry> entries;

  LuaDlcEdit merge(Iterable<LuaDlcEntry> additions, {bool manual = false}) {
    final candidates = <int, LuaDlcEntry>{};
    for (final entry in additions) {
      if (!_knownDlcIds.contains(entry.appId) || entry.appId == targetAppId) {
        continue;
      }
      final previous = candidates[entry.appId];
      candidates[entry.appId] = previous == null
          ? entry
          : LuaDlcEntry(
              appId: entry.appId,
              key: entry.key ?? previous.key,
              depotKeys: Map.unmodifiable({
                ...previous.depotKeys,
                ...entry.depotKeys,
              }),
              token: entry.token ?? previous.token,
            );
    }
    if (candidates.isEmpty) return LuaDlcEdit(source, 0);

    final appCommands = _summary.commands
        .where((command) => command.kind == LuaImportCommandKind.addAppId)
        .toList(growable: false);
    final configuredById = {for (final entry in entries) entry.appId: entry};
    final patches = <int, String>{};
    final append = <String>{};
    final changedIds = <int>{};

    void replace(LuaImportCommand command, String value, int owner) {
      final original = source.substring(command.sourceStart, command.sourceEnd);
      if (original == value) return;
      patches[command.sourceStart] = value;
      changedIds.add(owner);
    }

    void remove(LuaImportCommand command, int owner) {
      final original = source.substring(command.sourceStart, command.sourceEnd);
      if (original.isEmpty) return;
      patches[command.sourceStart] = '';
      changedIds.add(owner);
    }

    void upsert(int appId, String? key, int owner) {
      final existing = appCommands
          .where((command) => command.appId == appId)
          .toList(growable: false);
      final luaCall = _appCall(appId, key);
      if (existing.isEmpty) {
        append.add(luaCall);
        changedIds.add(owner);
        return;
      }
      replace(existing.first, luaCall, owner);
      for (final duplicate in existing.skip(1)) {
        remove(duplicate, owner);
      }
    }

    void upsertToken(int appId, String? token, int owner) {
      if (token == null) return;
      final existing = _summary.commands
          .where((command) => command.kind == LuaImportCommandKind.addToken)
          .where((command) => command.appId == appId)
          .toList(growable: false);
      final luaCall = 'addtoken($appId, "$token")';
      if (existing.isEmpty) {
        append.add(luaCall);
        changedIds.add(owner);
        return;
      }
      replace(existing.first, luaCall, owner);
      for (final duplicate in existing.skip(1)) {
        remove(duplicate, owner);
      }
    }

    for (final entry in candidates.values) {
      final current = configuredById[entry.appId];
      if (!manual && current?.hasKey == true && !entry.hasKey) continue;

      final directKey =
          entry.key ?? (manual && !entry.hasKey ? null : current?.key);
      upsert(entry.appId, directKey, entry.appId);
      upsertToken(entry.appId, entry.token, entry.appId);

      final relatedDepots = _exclusiveDepotsFor(entry.appId);
      if (manual && !entry.hasKey) {
        for (final command in appCommands) {
          if (relatedDepots.contains(command.appId) && command.hasDepotKey) {
            remove(command, entry.appId);
          }
        }
      }

      for (final depot in entry.depotKeys.entries) {
        if (!(_dlcDepotIds[entry.appId]?.contains(depot.key) ?? false) ||
            depot.key == entry.appId) {
          continue;
        }
        upsert(depot.key, depot.value, entry.appId);
      }
    }

    if (patches.isEmpty && append.isEmpty) return LuaDlcEdit(source, 0);
    final patchedSource = _applyPatches(patches);
    if (append.isEmpty) return LuaDlcEdit(patchedSource, changedIds.length);

    final newline = source.contains('\r\n') ? '\r\n' : '\n';
    final separator = patchedSource.isEmpty || patchedSource.endsWith('\n')
        ? ''
        : newline;
    return LuaDlcEdit(
      '$patchedSource$separator${append.join(newline)}$newline',
      changedIds.length,
    );
  }

  LuaDlcEdit remove(int appId) {
    if (!_knownDlcIds.contains(appId) || appId == targetAppId) {
      return LuaDlcEdit(source, 0);
    }
    final related = _exclusiveDepotsFor(appId);
    final patches = <int, String>{};
    for (final command in _summary.commands) {
      if (command.kind == LuaImportCommandKind.addToken) {
        if (command.appId == appId) patches[command.sourceStart] = '';
        continue;
      }
      if (command.kind == LuaImportCommandKind.addAppId &&
          (command.appId == appId || related.contains(command.appId))) {
        patches[command.sourceStart] = '';
      }
    }
    if (patches.isEmpty) return LuaDlcEdit(source, 0);
    return LuaDlcEdit(_applyPatches(patches), 1);
  }

  Set<int> _exclusiveDepotsFor(int appId) {
    final candidateDepots = _dlcDepotIds[appId] ?? const <int>{};
    return {
      for (final depotId in candidateDepots)
        if (depotId != appId &&
            !_dlcDepotIds.entries.any(
              (entry) => entry.key != appId && entry.value.contains(depotId),
            ))
          depotId,
    };
  }

  String _applyPatches(Map<int, String> patches) {
    if (patches.isEmpty) return source;
    final commandsByStart = {
      for (final command in _summary.commands) command.sourceStart: command,
    };
    final ordered = patches.entries.toList()
      ..sort((left, right) => left.key.compareTo(right.key));
    final output = StringBuffer();
    var cursor = 0;
    for (final patch in ordered) {
      final command = commandsByStart[patch.key]!;
      output
        ..write(source.substring(cursor, command.sourceStart))
        ..write(patch.value);
      cursor = command.sourceEnd;
    }
    output.write(source.substring(cursor));
    return output.toString();
  }

  static LuaDlcEntry _readEntry(
    int appId,
    List<LuaImportCommand> appCommands,
    List<LuaImportCommand> allCommands,
    Set<int> relatedDepots,
  ) {
    final direct = appCommands.where((command) => command.appId == appId);
    final directKeys = direct.where((command) => command.hasDepotKey).toList();
    final depotKeys = <int, String>{};
    for (final depotId in relatedDepots) {
      final depotKeyEntries = appCommands
          .where((command) => command.appId == depotId)
          .where((command) => command.hasDepotKey)
          .map((command) => command.value!)
          .toList(growable: false);
      final depotKey = depotKeyEntries.isEmpty ? null : depotKeyEntries.first;
      if (depotKey != null) depotKeys[depotId] = depotKey;
    }
    String? token;
    for (final command in allCommands) {
      if (command.kind == LuaImportCommandKind.addToken &&
          command.appId == appId &&
          command.value != null) {
        token = command.value;
        break;
      }
    }
    return LuaDlcEntry(
      appId: appId,
      key: directKeys.isEmpty ? null : directKeys.first.value,
      depotKeys: Map.unmodifiable(depotKeys),
      token: token,
    );
  }

  static String _appCall(int appId, String? key) =>
      key == null ? 'addappid($appId)' : 'addappid($appId, 1, "$key")';
}
