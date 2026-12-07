import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/ticket_authorization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import '../support/recording_library.dart';

class _Registry implements TicketRegistry {
  final values = <int, Map<String, Object>>{};
  final writes = <(int, String)>[];
  String? failAfter;

  @override
  Map<String, Uint8List?> read(int appId) => {
    'AppTicket': values[appId]?['AppTicket'] as Uint8List?,
    'ETicket': values[appId]?['ETicket'] as Uint8List?,
  };

  @override
  String? readSteamId(int appId) => values[appId]?['SteamID'] as String?;

  void _write(int appId, String name, Object? value) {
    writes.add((appId, name));
    if (value == null) {
      values[appId]?.remove(name);
    } else {
      (values[appId] ??= {})[name] = value;
    }
    if (failAfter == name) {
      failAfter = null;
      throw StateError('Fixture failed after changing $name');
    }
  }

  @override
  void write(int appId, String name, Uint8List? bytes) =>
      _write(appId, name, bytes == null ? null : Uint8List.fromList(bytes));

  @override
  void writeSteamId(int appId, String? value) =>
      _write(appId, 'SteamID', value);
}

void main() {
  late Directory root;
  late AppPaths paths;
  late _Registry registry;
  late TicketAuthorizationStore store;
  late RecordingLibrary library;

  TicketAuthorizationStore createStore({
    Future<void> Function(File, List<int>)? writer,
    TicketCodec? protect,
  }) => TicketAuthorizationStore(
    paths: paths,
    library: library,
    registry: registry,
    protect: protect ?? (value) => base64Encode(utf8.encode(value)),
    unprotect: (value) => utf8.decode(base64Decode(value)),
    fileWriter: writer,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ticket-clear-');
    paths = AppPaths(root.path);
    library = RecordingLibrary(paths: paths, settings: SettingsStore(paths));
    registry = _Registry();
    store = createStore();
  });

  tearDown(() async {
    library.dispose();
    library.settings.dispose();
    await root.delete(recursive: true);
  });

  test('empty clear makes no registry writes and creates no backup', () async {
    final plan = await store.prepareClear(480);
    expect(plan.hasChanges, isFalse);
    expect(await store.clear(plan), isNull);
    expect(registry.writes, isEmpty);
    expect(await paths.directory('backups/tickets').exists(), isFalse);
  });

  test(
    'clear preserves other games and unrelated values; restore recovers all',
    () async {
      final original = utf8.encode(
        'addappid(480)\r\n'
        'setAppTicket(480,"first")\r\n'
        'setETicket(480,"second")\r\n'
        'setETicket(481,"other game")\r\n',
      );
      final file = File(p.join(root.path, '480.lua'));
      await file.writeAsBytes(original);
      registry.values[480] = {
        'AppTicket': Uint8List.fromList([1, 2, 3]),
        'ETicket': Uint8List.fromList([4, 5]),
        'SteamID': '76561197960265770',
        'Installed': 1,
        'Name': 'Fixture',
      };
      registry.values[481] = {
        'AppTicket': Uint8List.fromList([9]),
        'SteamID': '76561197960265771',
      };
      final otherBefore = Map.of(registry.values[481]!);
      final before = store.credentials(480);
      final plan = await store.prepareClear(
        480,
        luaPaths: [file.path, file.path],
      );
      expect(plan.registryValues, ['AppTicket', 'ETicket', 'SteamID']);
      expect(plan.lua, hasLength(1));
      expect(plan.hasChanges, isTrue);
      expect(registry.writes, isEmpty);
      expect(await file.readAsBytes(), original);

      final backup = (await store.clear(plan))!;
      expect(store.credentials(480).matches(const TicketCredentials()), isTrue);
      expect(registry.values[480], {'Installed': 1, 'Name': 'Fixture'});
      expect(registry.values[481], otherBefore);
      final cleaned = await file.readAsString();
      expect(cleaned, contains('addappid(480)'));
      expect(cleaned, contains('setETicket(481,"other game")'));
      expect(cleaned, isNot(contains('setAppTicket(480')));
      expect(cleaned, isNot(contains('setETicket(480')));
      final saved = jsonDecode(await File(backup.path).readAsString()) as Map;
      expect(saved['operation'], 'clear');
      expect(saved['payload'], isNot(contains('76561197960265770')));

      final reloaded = createStore();
      final listed = await reloaded.credentialBackups(appId: 480);
      expect(listed.single.path, backup.path);
      await reloaded.restoreCredentials(
        await reloaded.prepareRestore(listed.single),
      );
      expect(store.credentials(480).matches(before), isTrue);
      expect(await file.readAsBytes(), original);
      expect(registry.values[480]?['Installed'], 1);
      expect(registry.values[481], otherBefore);
    },
  );

  test(
    'Lua-only clear avoids creating a registry key and retains comments',
    () async {
      final file = File(p.join(root.path, '480.lua'));
      await file.writeAsString(
        '-- setAppTicket(480,"comment")\n'
        'setETicket(480,"old")\n'
        'setETicket(481,"other")\n',
      );
      final plan = await store.prepareClear(480, luaPaths: [file.path]);
      expect(plan.registryValues, isEmpty);
      final backup = await store.clear(plan);
      expect(backup, isNotNull);
      expect(registry.writes, isEmpty);
      expect(registry.values, isEmpty);
      expect(
        await file.readAsString(),
        contains('-- setAppTicket(480,"comment")'),
      );
      expect(await file.readAsString(), contains('setETicket(481,"other")'));
      expect(
        await file.readAsString(),
        isNot(contains('setETicket(480,"old")')),
      );
    },
  );

  test(
    'stale registry preview blocks deletion without making a backup',
    () async {
      registry.values[480] = {'SteamID': '111'};
      final plan = await store.prepareClear(480);
      registry.values[480]!['SteamID'] = '222';
      await expectLater(
        store.clear(plan),
        throwsA(
          isA<TicketOperationException>().having(
            (error) => error.failure,
            'failure',
            TicketOperationFailure.stalePreview,
          ),
        ),
      );
      expect(registry.readSteamId(480), '222');
      expect(registry.writes, isEmpty);
      expect(await store.credentialBackups(), isEmpty);
    },
  );

  test(
    'changed Lua preview blocks credential removal and preserves user edits',
    () async {
      registry.values[480] = {'SteamID': '111'};
      final file = File(p.join(root.path, '480.lua'));
      await file.writeAsString('setETicket(480,"old")');
      final plan = await store.prepareClear(480, luaPaths: [file.path]);
      await file.writeAsString('setETicket(480,"new user edit")');
      await expectLater(
        store.clear(plan),
        throwsA(
          isA<TicketOperationException>().having(
            (error) => error.failure,
            'failure',
            TicketOperationFailure.luaChanged,
          ),
        ),
      );
      expect(await file.readAsString(), 'setETicket(480,"new user edit")');
      expect(registry.readSteamId(480), '111');
      expect(registry.writes, isEmpty);
      expect(await store.credentialBackups(), isEmpty);
    },
  );

  for (final failedValue in ['AppTicket', 'ETicket', 'SteamID']) {
    test(
      'clear rolls back Lua and credentials after $failedValue fails',
      () async {
        final file = File(p.join(root.path, '480.lua'));
        const source = 'addappid(480)\nsetETicket(480,"old")';
        await file.writeAsString(source);
        registry.values[480] = {
          'AppTicket': Uint8List.fromList([1]),
          'ETicket': Uint8List.fromList([2]),
          'SteamID': '111',
        };
        final before = store.credentials(480);
        final plan = await store.prepareClear(480, luaPaths: [file.path]);
        registry.failAfter = failedValue;
        await expectLater(store.clear(plan), throwsStateError);
        expect(store.credentials(480).matches(before), isTrue);
        expect(await file.readAsString(), source);
        expect(await store.credentialBackups(appId: 480), hasLength(1));
      },
    );
  }

  test(
    'failed Lua replacement restores bytes before touching credentials',
    () async {
      final file = File(p.join(root.path, '480.lua'));
      const source = 'setETicket(480,"old")';
      await file.writeAsString(source);
      registry.values[480] = {'SteamID': '111'};
      final failing = createStore(
        writer: (target, bytes) async {
          await target.writeAsBytes(bytes);
          throw StateError('Fixture disk failure');
        },
      );
      final plan = await failing.prepareClear(480, luaPaths: [file.path]);
      await expectLater(failing.clear(plan), throwsStateError);
      expect(await file.readAsString(), source);
      expect(registry.readSteamId(480), '111');
      expect(registry.writes, isEmpty);
    },
  );

  test('backup failure stops clear before any change', () async {
    registry.values[480] = {'SteamID': '111'};
    final failing = createStore(
      protect: (_) => throw StateError('Fixture encryption'),
    );
    await expectLater(
      failing.clear(await failing.prepareClear(480)),
      throwsStateError,
    );
    expect(registry.readSteamId(480), '111');
    expect(registry.writes, isEmpty);
  });
}
