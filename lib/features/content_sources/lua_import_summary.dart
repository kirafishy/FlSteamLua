/// Literal records recognized in a Lua import source.
///
/// This parser is intentionally not a Lua interpreter. It reads supported
/// declarations at line/statement starts after masking comments. It does not
/// infer roles from Lua comments or evaluate variables, functions, or branches.
enum LuaImportCommandKind { addAppId, addToken, setManifestId }

class LuaImportCommand {
  const LuaImportCommand({
    required this.kind,
    required this.appId,
    required this.sourceStart,
    required this.sourceEnd,
    this.flag,
    this.value,
    this.buildId,
  });

  final LuaImportCommandKind kind;

  /// UTF-16 source offsets for this literal call, excluding indentation and
  /// surrounding separators. They allow DLC edits to leave the rest of a Lua
  /// script byte-for-byte intact.
  final int sourceStart;
  final int sourceEnd;

  /// AppID for addappid/addtoken, DepotID for setManifestid.
  final int appId;

  /// Literal second integer argument for addappid.
  final int? flag;

  /// Literal key, token, or decimal-string Manifest GID.
  final String? value;

  /// Literal third integer argument for setManifestid.
  final int? buildId;

  bool get hasDepotKey =>
      kind == LuaImportCommandKind.addAppId &&
      value != null &&
      RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(value!);

  String get luaCall => switch (kind) {
    LuaImportCommandKind.addAppId =>
      hasDepotKey ? 'addappid($appId, 1, "$value")' : 'addappid($appId)',
    LuaImportCommandKind.addToken =>
      value == null ? 'addtoken($appId)' : 'addtoken($appId, "$value")',
    LuaImportCommandKind.setManifestId =>
      'setManifestid($appId, "$value"${buildId == null ? '' : ', $buildId'})',
  };
}

enum LuaImportAppRole { target, dlc, depot, other }

class LuaImportAppEntry {
  const LuaImportAppEntry({required this.appId, required this.role});

  final int appId;
  final LuaImportAppRole role;
}

class LuaImportSummary {
  const LuaImportSummary({
    required this.targetAppId,
    required this.commands,
    required this.apps,
  });

  final int targetAppId;
  final List<LuaImportCommand> commands;
  final List<LuaImportAppEntry> apps;

  LuaImportSummary classify({
    required Iterable<int> knownDlcIds,
    Iterable<int> knownDepotIds = const [],
  }) {
    final dlcIds = knownDlcIds.toSet();
    final depotIds = knownDepotIds.toSet();
    return LuaImportSummary(
      targetAppId: targetAppId,
      commands: commands,
      apps: List.unmodifiable([
        for (final app in apps)
          LuaImportAppEntry(
            appId: app.appId,
            role: app.appId == targetAppId
                ? LuaImportAppRole.target
                : dlcIds.contains(app.appId)
                ? LuaImportAppRole.dlc
                : depotIds.contains(app.appId)
                ? LuaImportAppRole.depot
                : LuaImportAppRole.other,
          ),
      ]),
    );
  }

  List<int> get dlcIds => [
    for (final app in apps)
      if (app.role == LuaImportAppRole.dlc) app.appId,
  ];

  List<int> get otherAppIds => [
    for (final app in apps)
      if (app.role == LuaImportAppRole.other) app.appId,
  ];

  List<LuaImportCommand> get tokenRecords => [
    for (final command in commands)
      if (command.kind == LuaImportCommandKind.addToken) command,
  ];

  List<LuaImportCommand> get manifestPins => [
    for (final command in commands)
      if (command.kind == LuaImportCommandKind.setManifestId) command,
  ];

  static LuaImportSummary parse({
    required String source,
    required int targetAppId,
    required Iterable<int> storeDlcIds,
    Iterable<int> knownDepotIds = const [],
  }) {
    if (targetAppId <= 0) throw ArgumentError.value(targetAppId, 'targetAppId');
    final knownDlcIds = storeDlcIds.where((id) => id > 0).toSet();
    final sourceOffset = source.startsWith('\ufeff') ? 1 : 0;
    final lexical = _maskLuaComments(source.replaceFirst('\ufeff', ''));
    final commands = <LuaImportCommand>[];
    final addAppId = RegExp(
      r'''(?:^|;)\s*addappid\s*\(\s*(\d+)\s*(?:,\s*(\d+)\s*(?:,\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')\s*)?)?\)''',
      caseSensitive: false,
    );
    final addToken = RegExp(
      r'''(?:^|;)\s*addtoken\s*\(\s*(\d+)\s*(?:,\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')\s*)?\)''',
      caseSensitive: false,
    );
    final setManifestId = RegExp(
      r'''(?:^|;)\s*setmanifestid\s*\(\s*(\d+)\s*,\s*("\d+"|'\d+'|\d+)\s*(?:,\s*(\d+)\s*)?\)''',
      caseSensitive: false,
    );

    var blockDepth = 0;
    var pendingLoopDo = false;
    final codeLines = lexical.code.split('\n');
    final syntaxLines = _maskLuaStrings(lexical.code).split('\n');
    var sourceLineOffset = sourceOffset;
    for (var lineIndex = 0; lineIndex < codeLines.length; lineIndex++) {
      final line = codeLines[lineIndex];
      final syntax = syntaxLines[lineIndex];
      final candidates = <_Candidate>[
        for (final match in addAppId.allMatches(line))
          if (_startsWithCode(syntax, line, match))
            _Candidate(LuaImportCommandKind.addAppId, match),
        for (final match in addToken.allMatches(line))
          if (_startsWithCode(syntax, line, match))
            _Candidate(LuaImportCommandKind.addToken, match),
        for (final match in setManifestId.allMatches(line))
          if (_startsWithCode(syntax, line, match))
            _Candidate(LuaImportCommandKind.setManifestId, match),
      ]..sort((left, right) => left.match.start.compareTo(right.match.start));
      final blockTokens = RegExp(
        r'\b(if|function|for|while|do|repeat|end|until)\b',
        caseSensitive: false,
      ).allMatches(syntax).toList();
      var tokenIndex = 0;
      var loopHeader = pendingLoopDo;
      var pending = pendingLoopDo;

      void advanceBlocks(int before) {
        while (tokenIndex < blockTokens.length &&
            blockTokens[tokenIndex].start < before) {
          final keyword = blockTokens[tokenIndex++][1]!.toLowerCase();
          switch (keyword) {
            case 'if' || 'function' || 'repeat':
              blockDepth++;
            case 'for' || 'while':
              loopHeader = true;
              pending = true;
            case 'do':
              blockDepth++;
              if (pending) {
                pending = false;
                loopHeader = false;
              }
            case 'end' || 'until':
              if (blockDepth > 0) blockDepth--;
          }
        }
        if (!pending) loopHeader = false;
      }

      for (final candidate in candidates) {
        advanceBlocks(candidate.match.start);
        if (blockDepth != 0 || loopHeader) continue;
        final match = candidate.match;
        final firstId = int.tryParse(match[1]!);
        if (firstId == null || firstId <= 0) continue;
        switch (candidate.kind) {
          case LuaImportCommandKind.addAppId:
            final match = candidate.match;
            commands.add(
              LuaImportCommand(
                kind: candidate.kind,
                appId: firstId,
                flag: int.tryParse(match[2] ?? ''),
                value: _unquote(match[3]),
                sourceStart: sourceLineOffset + _callStart(match),
                sourceEnd: sourceLineOffset + _callEnd(match),
              ),
            );
          case LuaImportCommandKind.addToken:
            final match = candidate.match;
            commands.add(
              LuaImportCommand(
                kind: candidate.kind,
                appId: firstId,
                value: _unquote(match[2]),
                sourceStart: sourceLineOffset + _callStart(match),
                sourceEnd: sourceLineOffset + _callEnd(match),
              ),
            );
          case LuaImportCommandKind.setManifestId:
            final manifestId = _unquote(match[2]);
            if (manifestId == null || !_validManifestId(manifestId)) continue;
            commands.add(
              LuaImportCommand(
                kind: candidate.kind,
                appId: firstId,
                value: manifestId,
                buildId: int.tryParse(match[3] ?? ''),
                sourceStart: sourceLineOffset + _callStart(match),
                sourceEnd: sourceLineOffset + _callEnd(match),
              ),
            );
        }
      }
      advanceBlocks(line.length + 1);
      pendingLoopDo = pending;
      sourceLineOffset += line.length + 1;
    }

    final appIds = commands
        .where((command) => command.kind == LuaImportCommandKind.addAppId)
        .map((command) => command.appId)
        .toSet();
    final apps = appIds.toList()..sort();
    return LuaImportSummary(
      targetAppId: targetAppId,
      commands: List.unmodifiable(commands),
      apps: List.unmodifiable([
        for (final appId in apps)
          LuaImportAppEntry(appId: appId, role: LuaImportAppRole.other),
      ]),
    ).classify(knownDlcIds: knownDlcIds, knownDepotIds: knownDepotIds);
  }
}

class LuaStoreDlcComparison {
  const LuaStoreDlcComparison({
    required this.luaDlcIds,
    required this.missingStoreDlcIds,
  });

  /// Known DLC IDs also present as literal addappid records in the Lua.
  final List<int> luaDlcIds;

  /// Known DLC IDs absent from those Lua records. This describes configuration
  /// presence only, not account ownership or entitlement.
  final List<int> missingStoreDlcIds;
}

LuaStoreDlcComparison compareLuaStoreDlc({
  required LuaImportSummary summary,
  required Iterable<int> knownDlcIds,
}) {
  final known = knownDlcIds.where((id) => id > 0).toSet();
  final luaAppIds = summary.apps.map((app) => app.appId).toSet();
  final present = known.intersection(luaAppIds).toList()..sort();
  final missing = known.difference(luaAppIds).toList()..sort();
  return LuaStoreDlcComparison(
    luaDlcIds: List.unmodifiable(present),
    missingStoreDlcIds: List.unmodifiable(missing),
  );
}

String? _unquote(String? value) {
  if (value == null) return null;
  if (value.length < 2) return value;
  if ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))) {
    return value.substring(1, value.length - 1);
  }
  return value;
}

bool _validManifestId(String value) =>
    RegExp(r'^[1-9]\d*$').hasMatch(value) &&
    (value.length < 20 ||
        (value.length == 20 && value.compareTo('18446744073709551615') <= 0));

class _LexedLua {
  const _LexedLua(this.code);

  final String code;
}

_LexedLua _maskLuaComments(String source) {
  final units = source.codeUnits;
  final masked = List<int>.of(units);
  var cursor = 0;

  while (cursor < units.length) {
    final current = units[cursor];
    if (current == 0x22 || current == 0x27) {
      final quote = current;
      cursor++;
      while (cursor < units.length) {
        final next = units[cursor++];
        if (next == 0x5c && cursor < units.length) {
          cursor++;
        } else if (next == quote) {
          break;
        }
      }
      continue;
    }
    if (current == 0x5b) {
      final longString = _longBracketStart(source, cursor);
      if (longString != null) {
        final end = source.indexOf(
          longString.endToken,
          cursor + longString.length,
        );
        final next = end < 0 ? units.length : end + longString.endToken.length;
        for (var index = cursor; index < next; index++) {
          if (units[index] != 0x0a && units[index] != 0x0d) {
            masked[index] = 0x20;
          }
        }
        cursor = next;
        continue;
      }
    }
    if (current != 0x2d ||
        cursor + 1 >= units.length ||
        units[cursor + 1] != 0x2d) {
      cursor++;
      continue;
    }

    final start = cursor;
    final longComment = _longBracketStart(source, cursor + 2);
    late final int end;
    if (longComment != null) {
      final bodyStart = cursor + 2 + longComment.length;
      final close = source.indexOf(longComment.endToken, bodyStart);
      end = close < 0 ? units.length : close + longComment.endToken.length;
    } else {
      final newline = source.indexOf('\n', cursor);
      end = newline < 0 ? units.length : newline;
    }
    for (var index = start; index < end; index++) {
      if (units[index] != 0x0a && units[index] != 0x0d) masked[index] = 0x20;
    }
    cursor = end;
  }

  return _LexedLua(String.fromCharCodes(masked));
}

_LongBracket? _longBracketStart(String source, int start) {
  if (start >= source.length || source.codeUnitAt(start) != 0x5b) return null;
  final match = RegExp(r'^\[(=*)\[').firstMatch(source.substring(start));
  if (match == null) return null;
  return _LongBracket(match.end, ']${match[1]}]');
}

class _LongBracket {
  const _LongBracket(this.length, this.endToken);

  final int length;
  final String endToken;
}

class _Candidate {
  const _Candidate(this.kind, this.match);

  final LuaImportCommandKind kind;
  final RegExpMatch match;
}

int _callStart(RegExpMatch match) =>
    match.start +
    RegExp(
      r'(?:addappid|addtoken|setmanifestid)\s*\(',
      caseSensitive: false,
    ).firstMatch(match[0]!)!.start;

int _callEnd(RegExpMatch match) => match.start + match[0]!.trimRight().length;

bool _startsWithCode(String syntax, String line, RegExpMatch match) {
  var cursor = match.start;
  if (line.codeUnitAt(cursor) == 0x3b) cursor++;
  while (cursor < match.end &&
      (line.codeUnitAt(cursor) == 0x20 ||
          line.codeUnitAt(cursor) == 0x09 ||
          line.codeUnitAt(cursor) == 0x0c ||
          line.codeUnitAt(cursor) == 0x0b ||
          line.codeUnitAt(cursor) == 0x0d)) {
    cursor++;
  }
  return cursor < syntax.length && syntax.codeUnitAt(cursor) != 0x20;
}

String _maskLuaStrings(String source) {
  final units = source.codeUnits;
  final masked = List<int>.of(units);
  var cursor = 0;
  while (cursor < units.length) {
    final current = units[cursor];
    if (current == 0x22 || current == 0x27) {
      final start = cursor++;
      final quote = current;
      while (cursor < units.length) {
        final next = units[cursor++];
        if (next == 0x5c && cursor < units.length) {
          cursor++;
        } else if (next == quote) {
          break;
        }
      }
      for (var index = start; index < cursor; index++) {
        if (units[index] != 0x0a && units[index] != 0x0d) masked[index] = 0x20;
      }
      continue;
    }
    cursor++;
  }
  return String.fromCharCodes(masked);
}
