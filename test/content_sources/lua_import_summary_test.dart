import 'package:fl_steam_lua/features/content_sources/lua_import_summary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('recognizes depot keys for both documented addappid flag forms', () {
    final key = 'a' * 64;
    final summary = LuaImportSummary.parse(
      source:
          'addappid(100)\naddappid(101, 0, "$key")\naddappid(102, 1, "$key")\n',
      targetAppId: 100,
      storeDlcIds: const [],
    );
    expect(
      summary.commands
          .where((command) => command.hasDepotKey)
          .map((command) => command.appId),
      [101, 102],
    );
  });
  test(
    'parses literal records and classifies DLCs only by supplied metadata',
    () {
      final lua =
          '''
addappid(581320)
addappid(581322, 1, "${List.filled(64, 'a').join()}")
addtoken(581320, "token-value")
setManifestid(581322, "18446744073709551615", 42)
addappid(1575020) -- DLC title is intentionally ignored
addappid(228988) -- shared depot comments are not classification data
''';

      final summary = LuaImportSummary.parse(
        source: lua,
        targetAppId: 581320,
        storeDlcIds: const [1575020],
      );

      expect(summary.apps.map((app) => (app.appId, app.role)).toList(), [
        (228988, LuaImportAppRole.other),
        (581320, LuaImportAppRole.target),
        (581322, LuaImportAppRole.other),
        (1575020, LuaImportAppRole.dlc),
      ]);
      expect(summary.dlcIds, [1575020]);
      expect(summary.otherAppIds, [228988, 581322]);
      expect(summary.tokenRecords.single.value, 'token-value');
      expect(summary.manifestPins.single.appId, 581322);
      expect(summary.manifestPins.single.value, '18446744073709551615');
      expect(summary.commands.first.value, isNull);
      expect(summary.commands[1].flag, 1);
      expect(summary.commands[1].value, 'a' * 64);
    },
  );

  test('metadata separates depots from DLCs and can reclassify a preview', () {
    final summary = LuaImportSummary.parse(
      source: 'addappid(100)\naddappid(200)\naddappid(201)\naddappid(300)\n',
      targetAppId: 100,
      storeDlcIds: const [],
    );
    final classified = summary.classify(
      knownDlcIds: const [200],
      knownDepotIds: const [100, 200, 201],
    );

    expect(classified.apps.map((app) => (app.appId, app.role)), [
      (100, LuaImportAppRole.target),
      (200, LuaImportAppRole.dlc),
      (201, LuaImportAppRole.depot),
      (300, LuaImportAppRole.other),
    ]);
    expect(classified.otherAppIds, [300]);
    expect(classified.commands, same(summary.commands));
    expect(
      LuaImportSummary.parse(
        source: 'addappid(100)\naddappid(201)',
        targetAppId: 100,
        storeDlcIds: const [],
        knownDepotIds: const [201],
      ).apps.last.role,
      LuaImportAppRole.depot,
    );
  });

  test(
    'ignores comments, strings, nested blocks, and nonliteral expressions',
    () {
      const lua = '''
addappid(100)
-- addappid(101)
local note = "addappid(102)"
local long = [=[ addappid(103) ]=]
if enabled then
  addappid(104)
end
function configure()
  addappid(105)
end
for i = 1, 2 do
  addappid(106)
end
addappid(variable)
''';

      final summary = LuaImportSummary.parse(
        source: lua,
        targetAppId: 100,
        storeDlcIds: const [101, 102, 103, 104, 105, 106],
      );

      expect(summary.apps.map((app) => app.appId), [100]);
      expect(summary.dlcIds, isEmpty);
    },
  );

  test('strips a leading UTF-8 BOM before parsing Lua declarations', () {
    final summary = LuaImportSummary.parse(
      source: '\uFEFFaddappid(100)\naddappid(101)\n',
      targetAppId: 100,
      storeDlcIds: const [101],
    );

    expect(summary.apps.map((app) => (app.appId, app.role)).toList(), [
      (100, LuaImportAppRole.target),
      (101, LuaImportAppRole.dlc),
    ]);
  });

  test(
    'parses indented top-level declarations and ignores indentation in strings',
    () {
      final summary = LuaImportSummary.parse(
        source: '''
  addappid(100)
\taddappid(101, 1, "key")
  addtoken(101, "123456")
  setManifestid(201, "123456789", 42)
  local note = [=[
    addappid(102)
  ]=]
''',
        targetAppId: 100,
        storeDlcIds: const [101, 102],
      );

      expect(summary.apps.map((app) => (app.appId, app.role)).toList(), [
        (100, LuaImportAppRole.target),
        (101, LuaImportAppRole.dlc),
      ]);
      expect(summary.tokenRecords.single.appId, 101);
      expect(summary.manifestPins.single.appId, 201);
      expect(summary.manifestPins.single.value, '123456789');
    },
  );

  test('masks long-bracket strings at matching delimiter levels', () {
    const lua = '''
addappid(100)
local example = [=[
addappid(101)
setManifestid(201, "12345")
]==] -- a mismatched close must not end the level-one string
]=]
local nestedLevel = [==[
addappid(102)
]==]
--[=[ a long comment also ignores addappid(104) ]=]
addappid(103)
''';

    final summary = LuaImportSummary.parse(
      source: lua,
      targetAppId: 100,
      storeDlcIds: const [101, 102, 103, 104],
    );

    expect(summary.apps.map((app) => app.appId), [100, 103]);
    expect(summary.dlcIds, [103]);
    expect(summary.manifestPins, isEmpty);
  });

  test(
    'comparison reports known DLC IDs absent from Lua without claiming ownership',
    () {
      final summary = LuaImportSummary.parse(
        source: 'addappid(1)\naddappid(10)\naddappid(11)\n',
        targetAppId: 1,
        storeDlcIds: const [10, 11, 12],
      );

      final comparison = compareLuaStoreDlc(
        summary: summary,
        knownDlcIds: const [10, 11, 12, 12, -1],
      );

      expect(comparison.luaDlcIds, [10, 11]);
      expect(comparison.missingStoreDlcIds, [12]);
    },
  );

  test('addtoken remains metadata and does not activate an AppID', () {
    final summary = LuaImportSummary.parse(
      source: 'addappid(1)\naddtoken(10, "123456")\n',
      targetAppId: 1,
      storeDlcIds: const [10, 11],
    );

    expect(summary.tokenRecords.single.appId, 10);
    expect(summary.dlcIds, isEmpty);
    final comparison = compareLuaStoreDlc(
      summary: summary,
      knownDlcIds: const [10, 11],
    );
    expect(comparison.luaDlcIds, isEmpty);
    expect(comparison.missingStoreDlcIds, [10, 11]);
  });

  test('ignores comments and section headings as summary metadata', () {
    final summary = LuaImportSummary.parse(
      source: '''
-- Total DLCs: 68
-- MAIN APPLICATION
addappid(1)
-- MAIN APP DEPOTS
addappid(2)
-- SHARED DEPOTS
addappid(3)
-- DLCS WITH DEDICATED DEPOTS
addappid(4)
''',
      targetAppId: 1,
      storeDlcIds: const [4],
    );

    expect(summary.apps.map((app) => app.role), [
      LuaImportAppRole.target,
      LuaImportAppRole.other,
      LuaImportAppRole.other,
      LuaImportAppRole.dlc,
    ]);
    expect(summary.dlcIds, [4]);
  });

  test(
    'deduplicates AppIDs and ignores invalid or overflowing manifest IDs',
    () {
      final summary = LuaImportSummary.parse(
        source: '''
addappid(1)
addappid(1)
setManifestid(20, "18446744073709551616", 5)
setManifestid(21, "0", 5)
setManifestid(22, "9007199254740993", 5)
''',
        targetAppId: 1,
        storeDlcIds: const [],
      );

      expect(summary.apps.map((app) => (app.appId, app.role)).toList(), [
        (1, LuaImportAppRole.target),
      ]);
      expect(summary.manifestPins, hasLength(1));
      expect(summary.manifestPins.single.value, '9007199254740993');
    },
  );
}
