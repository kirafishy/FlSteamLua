import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/cloud/remote/native_provider_store.dart';
import 'package:fl_steam_lua/features/cloud/remote/remote_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const capabilities = CloudProviderCapabilities(
    provider: 'native-fixture',
    layout: 'files',
    requiresSteamSession: true,
  );
  Map<String, dynamic> result(Map<String, dynamic> extra) => {
    'success': true,
    'provider': capabilities.provider,
    'layout': capabilities.layout,
    'requires_steam_session': capabilities.requiresSteamSession,
    ...extra,
  };
  NativeProviderRemoteStore create(NativeProviderExecutor execute) =>
      NativeProviderRemoteStore(
        provider: capabilities.provider,
        initPath: p.join(Directory.systemTemp.path, 'native config 中文'),
        capabilities: capabilities,
        execute: execute,
      );

  test(
    'capabilities are reported by the plugin, including repository layout',
    () {
      final info = CloudProviderCapabilities.fromJson({
        'success': true,
        'provider': 'custom',
        'layout': 'repository',
        'requires_steam_session': false,
      });
      expect(info.repositoryLayout, isTrue);
      expect(info.fileLayout, isFalse);
      expect(info.requiresSteamSession, isFalse);
      expect(
        () => CloudProviderCapabilities.fromJson({'success': true}),
        throwsFormatException,
      );
      expect(
        () => CloudProviderCapabilities.fromJson({
          'success': false,
          'error': 'provider unavailable',
        }),
        throwsA(isA<RemoteStoreException>()),
      );
    },
  );

  test(
    'flat logical files become shallow directories without naming changes',
    () async {
      final requests = <Map<String, dynamic>>[];
      final store = create(({
        required provider,
        required initPath,
        required request,
        required requiresSteamSession,
        context,
      }) async {
        requests.add(request);
        expect(provider, 'native-fixture');
        expect(p.isAbsolute(initPath), isTrue);
        expect(requiresSteamSession, isTrue);
        return result({
          'complete': true,
          'identity': 'session-a',
          'entries':
              [
                    {
                      'path': 'workspace/game/存档 1.bin',
                      'size': 3,
                      'modified_time': 10,
                    },
                    {
                      'path': 'workspace/game/config.bin',
                      'size': 5,
                      'modified_time': 11,
                    },
                    {
                      'path': 'workspace/settings.bin',
                      'size': 1,
                      'modified_time': 12,
                    },
                  ]
                  .where(
                    (entry) =>
                        request['path'] == '' ||
                        (entry['path'] as String).startsWith(
                          '${request['path']}/',
                        ),
                  )
                  .toList(),
        });
      });
      final root = await store.list('');
      expect(root.map((entry) => entry.path), ['workspace']);
      expect(root.single.isDirectory, isTrue);
      final workspace = await store.list('workspace');
      expect(workspace.map((entry) => entry.path), [
        'workspace/game',
        'workspace/settings.bin',
      ]);
      expect(workspace.first.isDirectory, isTrue);
      expect(workspace.last.size, 1);
      final game = await store.list('workspace/game');
      expect(game.map((entry) => entry.path), [
        'workspace/game/config.bin',
        'workspace/game/存档 1.bin',
      ]);
      expect(
        game.first.modifiedAt,
        DateTime.fromMillisecondsSinceEpoch(11000, isUtc: true),
      );
      expect(await store.identity(), 'session-a');
      expect(requests.last, {'operation': 'list', 'path': ''});
    },
  );

  test('every identity lookup observes the current provider session', () async {
    var session = 'first';
    final store = create(
      ({
        required provider,
        required initPath,
        required request,
        required requiresSteamSession,
        context,
      }) async => result({
        'complete': true,
        'identity': session,
        'entries': <Object?>[],
      }),
    );
    expect(await store.identity(), 'first');
    session = 'second';
    expect(await store.identity(), 'second');
  });

  test(
    'binary reads and writes use distinct temporary payload files and clean them',
    () async {
      final bytes = Uint8List.fromList([0, 255, 128, 13, 10, 0, 42]);
      final payloads = <String>[];
      final store = create(({
        required provider,
        required initPath,
        required request,
        required requiresSteamSession,
        context,
      }) async {
        final payload = request['payload_path'] as String;
        payloads.add(payload);
        expect(p.isAbsolute(payload), isTrue);
        expect(
          request.keys,
          unorderedEquals(['operation', 'path', 'payload_path']),
        );
        expect(request['path'], '游戏/slot.bin');
        if (request['operation'] == 'write') {
          expect(await File(payload).readAsBytes(), bytes);
        } else {
          expect(request['operation'], 'read');
          await File(payload).writeAsBytes(bytes);
        }
        return result({'size': bytes.length});
      });
      await store.write('游戏/slot.bin', bytes);
      expect(await store.read('游戏/slot.bin'), bytes);
      expect(payloads.toSet().length, 2);
      for (final payload in payloads) {
        expect(await Directory(p.dirname(payload)).exists(), isFalse);
      }
    },
  );

  test(
    'native failures retain the actual error and remove payload files',
    () async {
      late String payload;
      final store = create(({
        required provider,
        required initPath,
        required request,
        required requiresSteamSession,
        context,
      }) async {
        payload = request['payload_path'] as String;
        return {'success': false, 'error': 'quota exceeded'};
      });
      await expectLater(
        store.write('slot.bin', [1]),
        throwsA(
          isA<RemoteStoreException>().having(
            (error) => error.message,
            'message',
            'quota exceeded',
          ),
        ),
      );
      expect(await Directory(p.dirname(payload)).exists(), isFalse);
    },
  );

  test(
    'binary receipt size mismatches reject successful native responses',
    () async {
      final payloads = <String>[];
      final store = create(({
        required provider,
        required initPath,
        required request,
        required requiresSteamSession,
        context,
      }) async {
        final payload = request['payload_path'] as String;
        payloads.add(payload);
        if (request['operation'] == 'read') {
          await File(payload).writeAsBytes([0, 255]);
        }
        return result({'size': 1});
      });
      await expectLater(store.read('slot.bin'), throwsFormatException);
      await expectLater(
        store.write('slot.bin', [0, 255]),
        throwsFormatException,
      );
      for (final payload in payloads) {
        expect(await Directory(p.dirname(payload)).exists(), isFalse);
      }
    },
  );

  test(
    'incomplete, escaping, duplicate and conflicting listings never become files',
    () async {
      var response = result({
        'complete': false,
        'identity': 'x',
        'entries': <Object?>[],
      });
      final store = create(
        ({
          required provider,
          required initPath,
          required request,
          required requiresSteamSession,
          context,
        }) async => response,
      );
      await expectLater(store.list('game'), throwsFormatException);
      for (final names in [
        ['other/slot.bin'],
        ['game/../slot.bin'],
        ['game/slot.bin', 'game/slot.bin'],
        ['game/slot', 'game/slot/data.bin'],
        ['game/a\\b.bin'],
      ]) {
        response = result({
          'complete': true,
          'identity': 'x',
          'entries': [
            for (final name in names)
              {'path': name, 'size': 0, 'modified_time': 0},
          ],
        });
        await expectLater(store.list('game'), throwsFormatException);
      }
      response = result({
        'complete': true,
        'identity': '',
        'entries': <Object?>[],
      });
      await expectLater(store.list(''), throwsFormatException);
    },
  );

  test(
    'deletion requires acceptance and changed native contracts are rejected',
    () async {
      var response = result({'accepted': false});
      final requests = <Map<String, dynamic>>[];
      final store = create(({
        required provider,
        required initPath,
        required request,
        required requiresSteamSession,
        context,
      }) async {
        requests.add(request);
        return response;
      });
      await expectLater(store.delete('game/slot.bin'), throwsFormatException);
      response = result({'accepted': true});
      await store.delete('game/slot.bin');
      expect(requests.last, {'operation': 'delete', 'path': 'game/slot.bin'});
      response = result({'layout': 'repository'});
      await expectLater(store.testConnection(), throwsFormatException);
    },
  );

  test('cancelled task never starts provider access', () async {
    var calls = 0;
    final task = TaskProgress('fixture', 'fixture')
      ..cancellationRequested = true;
    final store = NativeProviderRemoteStore(
      provider: capabilities.provider,
      initPath: Directory.systemTemp.path,
      capabilities: capabilities,
      context: TaskContext(task, () {}),
      execute:
          ({
            required provider,
            required initPath,
            required request,
            required requiresSteamSession,
            context,
          }) async {
            ++calls;
            return result({});
          },
    );
    await expectLater(store.list(''), throwsA(isA<TaskCancelled>()));
    expect(calls, 0);
  });

  test(
    'session invalidation cancels a provider command before process start',
    () async {
      final worker = CloudWorker(
        executable: 'must-not-start-native-provider.exe',
      );
      final operation = worker.providerFiles(
        library: 'unused.dll',
        provider: capabilities.provider,
        initPath: Directory.systemTemp.path,
        request: {'operation': 'list', 'path': ''},
        requiresSteamSession: true,
      );
      final cancelled = expectLater(operation, throwsA(isA<TaskCancelled>()));
      worker.cancelPluginSession();
      await cancelled;
      await worker.close();
    },
  );
}
