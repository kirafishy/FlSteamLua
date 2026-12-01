import 'package:fl_steam_lua/features/dlc_management/lua_dlc_document.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final directKey = List.filled(64, 'a').join();
  final replacementKey = List.filled(64, 'b').join();
  final depotKey = List.filled(64, 'c').join();
  final sharedKey = List.filled(64, 'd').join();

  LuaDlcDocument parse(String source, {Map<int, Set<int>> depots = const {}}) =>
      LuaDlcDocument.parse(
        source: source,
        targetAppId: 1,
        knownDlcIds: const [10, 20],
        dlcDepotIds: depots,
      );

  test('reads top-level DLC AppIDs, linked depot keys, and tokens only', () {
    final document = parse(
      '\uFEFF-- heading\r\n'
      'addappid(1); addappid(10, 1, "$directKey"); '
      'addappid(110, 1, "$depotKey")\r\n'
      'addtoken(10, "12345")\r\n'
      'addappid(20) -- no key\r\n'
      'addappid(999, 1, "$sharedKey")\r\n',
      depots: const {
        10: {110},
      },
    );

    expect(document.entries.map((entry) => entry.appId), [10, 20]);
    expect(document.entries.first.key, directKey);
    expect(document.entries.first.depotKeys, {110: depotKey});
    expect(document.entries.first.token, '12345');
    expect(document.entries.first.hasKey, isTrue);
    expect(document.entries.last.hasKey, isFalse);
  });

  test('ignores commented, string, and nested DLC calls when editing', () {
    const source = '''-- addappid(10)
local sample = "addappid(10)"
function nested()
  addappid(10)
end
addappid(1)
''';
    final result = parse(
      source,
    ).merge([const LuaDlcEntry(appId: 10)], manual: true);

    expect(result.changed, 1);
    expect(result.source, '${source}addappid(10)\n');
  });

  test('batch merge updates existing same-ID calls without duplicates', () {
    final source =
        '\uFEFF-- keep this comment\r\n'
        'addappid(1)\r\n'
        'addappid(10)\r\n'
        'addappid(110, 1, "$directKey")\r\n'
        'addappid(999, 1, "$sharedKey")\r\n';
    final result =
        parse(
          source,
          depots: const {
            10: {110},
          },
        ).merge([
          LuaDlcEntry(
            appId: 10,
            key: replacementKey,
            depotKeys: {110: depotKey},
          ),
        ]);

    expect(result.changed, 1);
    expect(result.source, contains('addappid(10, 1, "$replacementKey")'));
    expect(result.source, contains('addappid(110, 1, "$depotKey")'));
    expect(result.source, contains('addappid(999, 1, "$sharedKey")'));
    expect(RegExp(r'addappid\(10').allMatches(result.source), hasLength(1));
    expect(RegExp(r'addappid\(110').allMatches(result.source), hasLength(1));
    expect(result.source, contains('\r\n'));
    expect(result.source, startsWith('\uFEFF'));
  });

  test('batch AppID-only candidate preserves current DLC and depot keys', () {
    final source =
        'addappid(1)\r\n'
        'addappid(10, 1, "$directKey")\r\n'
        'addappid(110, 1, "$depotKey")\r\n'
        'addappid(999, 1, "$sharedKey")\r\n';
    final result = parse(
      source,
      depots: const {
        10: {110},
      },
    ).merge([const LuaDlcEntry(appId: 10)]);

    expect(result.changed, 0);
    expect(result.source, source);
  });

  test('merge appends a DLC token when the current Lua has none', () {
    final result = parse(
      'addappid(1)\n',
    ).merge([const LuaDlcEntry(appId: 10, token: '12345')]);

    expect(result.changed, 1);
    expect(result.source, 'addappid(1)\naddappid(10)\naddtoken(10, "12345")\n');
  });

  test('merge updates the DLC token and removes duplicate token records', () {
    const source =
        'addappid(1)\n'
        'addappid(10)\n'
        'addtoken(10, "old")\n'
        'addtoken(10, "duplicate")\n'
        'addtoken(20, "keep")\n';
    final result = parse(
      source,
    ).merge([const LuaDlcEntry(appId: 10, token: '12345')]);

    expect(result.changed, 1);
    expect(result.source, contains('addtoken(10, "12345")'));
    expect(RegExp(r'addtoken\(10').allMatches(result.source), hasLength(1));
    expect(result.source, isNot(contains('addtoken(10, "old")')));
    expect(result.source, isNot(contains('addtoken(10, "duplicate")')));
    expect(result.source, contains('addtoken(20, "keep")'));

    final repeated = parse(
      result.source,
    ).merge([const LuaDlcEntry(appId: 10, token: '12345')]);
    expect(repeated.changed, 0);
    expect(repeated.source, result.source);
  });

  test('keyed batch upgrades an AppID-only DLC and its mapped depot', () {
    final source =
        'addappid(1)\r\n'
        'addappid(10)\r\n'
        'addappid(110)\r\n'
        'addappid(999, 1, "$sharedKey")\r\n';
    final result =
        parse(
          source,
          depots: const {
            10: {110},
          },
        ).merge([
          LuaDlcEntry(appId: 10, key: directKey, depotKeys: {110: depotKey}),
        ]);

    expect(result.changed, 1);
    expect(result.source, contains('addappid(10, 1, "$directKey")'));
    expect(result.source, contains('addappid(110, 1, "$depotKey")'));
    expect(result.source, contains('addappid(999, 1, "$sharedKey")'));
    expect(RegExp(r'addappid\(10').allMatches(result.source), hasLength(1));
    expect(RegExp(r'addappid\(110').allMatches(result.source), hasLength(1));
  });

  test('manual AppID-only edit clears only the DLC own keyed records', () {
    final source =
        '\uFEFFaddappid(1)\r\n'
        'addappid(10, 1, "$directKey")\r\n'
        'addappid(110, 1, "$depotKey")\r\n'
        'addappid(999, 1, "$sharedKey")\r\n';
    final result = parse(
      source,
      depots: const {
        10: {110},
      },
    ).merge([const LuaDlcEntry(appId: 10)], manual: true);

    expect(result.changed, 1);
    expect(result.source, contains('addappid(10)'));
    expect(result.source, isNot(contains('addappid(10, 1, "$directKey")')));
    expect(result.source, isNot(contains('addappid(110')));
    expect(result.source, contains('addappid(999, 1, "$sharedKey")'));
    expect(result.source, startsWith('\uFEFF'));
    expect(result.source, contains('\r\n'));
  });

  test(
    'remove deletes DLC calls and token while retaining other app records',
    () {
      final source =
          'addappid(1)\r\n'
          'addappid(10, 1, "$directKey")\r\n'
          'addappid(110, 1, "$depotKey")\r\n'
          'addappid(999, 1, "$sharedKey")\r\n'
          'addappid(20)\r\n'
          'addtoken(10, "12345")\r\n'
          'addtoken(20, "keep")\r\n';
      final result = parse(
        source,
        depots: const {
          10: {110},
        },
      ).remove(10);

      expect(result.changed, 1);
      expect(result.source, isNot(contains('addappid(10')));
      expect(result.source, isNot(contains('addappid(110')));
      expect(result.source, contains('addappid(999, 1, "$sharedKey")'));
      expect(result.source, contains('addappid(20)'));
      expect(result.source, isNot(contains('addtoken(10, "12345")')));
      expect(result.source, contains('addtoken(20, "keep")'));
      expect(result.source, contains('\r\n'));
    },
  );

  test('same-line semicolon calls retain separators and other AppIDs', () {
    final source = 'addappid(1); addappid(10); addappid(20)';
    final result = parse(source).remove(10);

    expect(result.source, 'addappid(1); ; addappid(20)');
    expect(result.changed, 1);
  });

  test(
    'DLCs sharing an independent depot write its key once and retain it on removal',
    () {
      const depots = {
        10: {110},
        20: {110},
      };
      final result = parse('addappid(1)\n', depots: depots).merge([
        LuaDlcEntry(appId: 10, depotKeys: {110: depotKey}),
        LuaDlcEntry(appId: 20, depotKeys: {110: depotKey}),
      ]);

      expect(result.changed, 2);
      expect(result.source, contains('addappid(110, 1, "$depotKey")'));
      expect(RegExp(r'addappid\(110').allMatches(result.source), hasLength(1));
      final configured = parse(result.source, depots: depots);
      expect(
        configured.entries.every((entry) => entry.depotKeys[110] == depotKey),
        isTrue,
      );
      final removed = configured.remove(10);
      expect(removed.source, contains('addappid(110, 1, "$depotKey")'));
      expect(removed.source, contains('addappid(20)'));
      final manual = configured.merge([
        const LuaDlcEntry(appId: 10),
      ], manual: true);
      expect(manual.source, contains('addappid(110, 1, "$depotKey")'));
    },
  );
}
