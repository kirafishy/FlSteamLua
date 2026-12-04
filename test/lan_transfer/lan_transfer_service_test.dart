import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_engine_client.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_models.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'startup does not start the engine when receiving is disabled',
    () async {
      await _withService((service, settings, engine) async {
        await service.initializeIfReceiving();
        expect(service.initialized, isFalse);
        expect(engine.startCount, 0);
        expect(engine.requests, isEmpty);
        await service.shutdown();
        expect(engine.startCount, 0);
      });
    },
  );

  test('startup starts the engine when receiving is enabled', () async {
    await _withService((service, settings, engine) async {
      await settings.set('lanTransferEnabled', true);
      await service.initializeIfReceiving();
      expect(service.initialized, isTrue);
      expect(service.receiveEnabled, isTrue);
      expect(service.isDiscovering, isTrue);
      expect(engine.startCount, 1);
      expect(
        engine.requests.where((value) => value.$1 == 'configure'),
        hasLength(1),
      );
      expect(
        engine.requests.where((value) => value.$1 == 'discovery.start'),
        hasLength(1),
      );
    });
  });

  for (final clear in [false, true]) {
    test(
      'first cache ${clear ? 'clear' : 'stats'} request starts the engine',
      () async {
        await _withService((service, settings, engine) async {
          if (clear) {
            await service.clearChunkCache();
          } else {
            expect(await service.chunkCacheStats(), (bytes: 0, files: 0));
          }
          expect(engine.startCount, 1);
          expect(engine.requests.map((value) => value.$1), [
            'configure',
            'session.list',
            clear ? 'cache.clear' : 'cache.stats',
          ]);
        });
      },
    );
  }

  test('concurrent first use shares one initialization', () async {
    await _withService((service, settings, engine) async {
      final first = service.initialize();
      final second = service.initialize();
      expect(identical(first, second), isTrue);
      await Future.wait([first, second]);
      expect(engine.startCount, 1);
      expect(engine.requests.map((value) => value.$1), [
        'configure',
        'session.list',
      ]);
      await service.ensureStarted();
      expect(engine.startCount, 1);
      expect(engine.requests.last.$1, 'discovery.start');
    });
  });

  test('shutdown settles a receive task waiting for Steam exit', () async {
    await _withService((service, settings, engine) async {
      await service.initialize();
      engine.emit('session.updated', {
        ..._sessionJson('receive:waiting'),
        'direction': 'receive',
        'status': 'waitingForSteamExit',
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.tasks.runningCount, 1);
      await service.shutdown();
      expect(service.tasks.runningCount, 0);
      await service.tasks.cancelAndWait().timeout(const Duration(seconds: 1));
    });
  });

  test('cancel clears a stale receive task after the engine stopped', () async {
    await _withService((service, settings, engine) async {
      await service.initialize();
      engine.emit('session.updated', {
        ..._sessionJson('receive:stale'),
        'direction': 'receive',
        'status': 'waitingForSteamExit',
      });
      await Future<void>.delayed(Duration.zero);
      engine.running = false;
      await service.cancel('receive:stale');
      expect(service.sessions.single.status, TransferSessionStatus.cancelled);
      expect(service.activeSessions, isEmpty);
      expect(service.tasks.runningCount, 0);
    });
  });

  test(
    'transfer chart history freezes while paused and in non-transfer states',
    () async {
      await _withService((service, settings, engine) async {
        await service.initialize();
        const sessionId = 'send:chart';

        Future<void> emitSample({
          String id = sessionId,
          String status = 'transferring',
          double speed = 0,
          double diskSpeed = 0,
        }) async {
          engine.emit('session.updated', {
            ..._sessionJson(id),
            'status': status,
            'speed': speed,
            'diskSpeed': diskSpeed,
          });
          await Future<void>.delayed(Duration.zero);
        }

        TransferSession current() =>
            service.sessions.singleWhere((session) => session.id == sessionId);

        await emitSample(speed: 10, diskSpeed: 6);
        await emitSample(speed: 20, diskSpeed: 12);
        expect(current().speedSamples, [10, 20]);
        expect(current().diskSpeedSamples, [6, 12]);
        expect(current().sampleRevision, 2);

        final networkHistory = List<double>.of(current().speedSamples);
        final diskHistory = List<double>.of(current().diskSpeedSamples);
        final revision = current().sampleRevision;
        void expectFrozenHistory(String reason) {
          expect(current().speedSamples, networkHistory, reason: reason);
          expect(current().diskSpeedSamples, diskHistory, reason: reason);
          expect(current().sampleRevision, revision, reason: reason);
        }

        await emitSample(status: 'paused');
        expect(current().status, TransferSessionStatus.paused);
        expectFrozenHistory('entering pause must keep the current chart');

        await emitSample(status: 'paused');
        expectFrozenHistory('repeated paused telemetry must keep the chart');

        await emitSample(id: 'send:other', speed: 40, diskSpeed: 32);
        expect(current().status, TransferSessionStatus.paused);
        expectFrozenHistory('another session must not advance a paused chart');

        await emitSample(speed: 30, diskSpeed: 18);
        expect(current().status, TransferSessionStatus.transferring);
        expect(current().speedSamples, [...networkHistory, 30]);
        expect(current().diskSpeedSamples, [...diskHistory, 18]);
        expect(current().sampleRevision, revision + 1);

        for (final status in [
          'verifying',
          'waitingForSteamExit',
          'committing',
          'completed',
        ]) {
          await emitSample(status: status);
          expect(current().speedSamples, [
            ...networkHistory,
            30,
          ], reason: '$status must not append zero samples');
          expect(
            current().diskSpeedSamples,
            [...diskHistory, 18],
            reason: '$status must not append zero samples',
          );
          expect(current().sampleRevision, revision + 1, reason: status);
        }
      });
    },
  );

  test(
    'completed send task stays successful while the receive task waits and fails',
    () async {
      await _withService((service, settings, engine) async {
        await service.initialize();
        engine.emit('session.updated', {
          ..._sessionJson('send:bundle'),
          'status': 'transferring',
        });
        engine.emit('session.updated', {
          ..._sessionJson('receive:bundle'),
          'direction': 'receive',
          'status': 'waitingForSteamExit',
          'transferredBytes': 100,
          'completedChunks': 3,
        });
        await Future<void>.delayed(Duration.zero);

        final sendTask = service.tasks.tasks.singleWhere(
          (task) => task.actionId == 'send:bundle',
        );
        final receiveTask = service.tasks.tasks.singleWhere(
          (task) => task.actionId == 'receive:bundle',
        );
        expect(service.tasks.tasks, hasLength(2));
        expect(sendTask.status, TaskStatus.running);
        expect(receiveTask.status, TaskStatus.running);
        expect(service.tasks.runningCount, 2);

        engine.emit('session.updated', {
          ..._sessionJson('send:bundle'),
          'status': 'completed',
          'transferredBytes': 100,
          'completedChunks': 3,
        });
        await Future<void>.delayed(Duration.zero);

        expect(sendTask.status, TaskStatus.succeeded);
        expect(sendTask.progress, 1);
        expect(sendTask.error, isNull);
        expect(receiveTask.status, TaskStatus.running);
        expect(service.tasks.runningCount, 1);
        expect(service.activeSessions.single.id, 'receive:bundle');
        expect(
          service.activeSessions.single.status,
          TransferSessionStatus.waitingForSteamExit,
        );

        engine.emit('session.updated', {
          ..._sessionJson('receive:bundle'),
          'direction': 'receive',
          'status': 'failed',
          'transferredBytes': 100,
          'completedChunks': 3,
          'error': 'fixture installation failed',
        });
        await Future<void>.delayed(Duration.zero);

        expect(receiveTask.status, TaskStatus.failed);
        expect(
          receiveTask.error.toString(),
          contains('fixture installation failed'),
        );
        expect(sendTask.status, TaskStatus.succeeded);
        expect(sendTask.progress, 1);
        expect(sendTask.error, isNull);
        expect(
          service.sessions
              .singleWhere((session) => session.id == 'send:bundle')
              .status,
          TransferSessionStatus.completed,
        );
        expect(service.activeSessions, isEmpty);
        expect(service.tasks.runningCount, 0);
        expect(service.tasks.tasks, hasLength(2));
      });
    },
  );

  test(
    'registered libraries remain selectable for trusted transfers',
    () async {
      await _withService((service, settings, engine) async {
        final second = Directory(p.join(service.paths.root, 'second-library'));
        await Directory(
          p.join(second.path, 'steamapps'),
        ).create(recursive: true);
        await File(
          p.join(settings.steamPath, 'steamapps', 'libraryfolders.vdf'),
        ).writeAsString(
          Kv1.stringify({
            'libraryfolders': {
              '0': {'path': settings.steamPath.toUpperCase()},
              '1': {'path': second.path},
            },
          }),
        );
        expect(await service.libraryTargets(), [
          settings.steamPath,
          second.path,
        ]);
        await service.initialize();
        final configure = engine.requests.singleWhere(
          (r) => r.$1 == 'configure',
        );
        expect(configure.$2['libraryRoots'], [settings.steamPath, second.path]);
        expect(configure.$2['autoAcceptTrusted'], isFalse);
      });
    },
  );

  test('service maps native engine events and commands', () async {
    final root = await Directory.systemTemp.createTemp('fl-lan-service-');
    final steam = Directory(p.join(root.path, 'steam'));
    final lua = Directory(p.join(steam.path, 'config', 'lua'));
    await Directory(p.join(steam.path, 'steamapps')).create(recursive: true);
    await lua.create(recursive: true);
    final paths = AppPaths(root.path);
    await paths.initialize();
    final settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    final tasks = TaskCenter();
    final engine = _FakeEngine();
    engine.restoredSessions = [_sessionJson('send:initial')];
    final library = LibraryService(paths: paths, settings: settings);
    final service = LanTransferService(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
      engine: engine,
    );
    try {
      await service.initialize();
      expect(engine.requests.map((value) => value.$1), contains('configure'));
      expect(
        engine.requests.map((value) => value.$1),
        contains('session.list'),
      );
      expect(service.sessions.single.id, 'send:initial');

      final summary = await service.prepare(
        const GameEntry(
          appId: 42,
          name: 'Fixture',
          luaPath: 'disabled/42.lua',
          luaEnabled: false,
        ),
      );
      expect(summary.luaAvailable, isTrue);
      expect(summary.luaEnabled, isFalse);
      final prepare = engine.requests.lastWhere(
        (value) => value.$1 == 'plan.prepare',
      );
      expect(prepare.$2['luaEnabled'], isFalse);

      engine.emit('peers.changed', {
        'value': [
          {
            'id': 'peer',
            'alias': 'Peer',
            'address': '127.0.0.1',
            'port': 47821,
            'fingerprint': 'PEER',
            'trusted': false,
            'lastSeen': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.peers.single.alias, 'Peer');

      final offerJson = {
        'sessionId': 'receive:bundle',
        'bundleId': 'bundle',
        'appId': 42,
        'gameName': 'Fixture',
        'installDir': 'Fixture',
        'totalBytes': 100,
        'selectedBytes': 100,
        'fileCount': 2,
        'chunkCount': 3,
        'luaEnabled': true,
        'manifestAvailable': true,
        'warnings': <String>[],
        'trusted': false,
        'receivedAt': DateTime.now().millisecondsSinceEpoch,
        'peer': {
          'id': 'peer',
          'alias': 'Peer',
          'address': '127.0.0.1',
          'port': 47821,
          'fingerprint': 'PEER',
          'trusted': false,
          'lastSeen': DateTime.now().millisecondsSinceEpoch,
        },
      };
      engine.emit('offer.received', offerJson);
      await Future<void>.delayed(Duration.zero);
      expect(service.offers.single.gameName, 'Fixture');

      engine.emit('session.updated', {
        'id': 'send:bundle',
        'bundleId': 'bundle',
        'appId': 42,
        'gameName': 'Fixture',
        'direction': 'send',
        'peerId': 'peer',
        'peerAlias': 'Peer',
        'peerAddress': '127.0.0.1',
        'peerFingerprint': 'PEER',
        'status': 'transferring',
        'totalBytes': 100,
        'transferredBytes': 50,
        'networkBytes': 30,
        'diskBytes': 30,
        'diskSpeed': 6,
        'installedBytes': 20,
        'installedFiles': 1,
        'totalFiles': 2,
        'speed': 10,
        'peakSpeed': 12,
        'message': '',
        'canPause': true,
        'totalChunks': 3,
        'completedChunks': 1,
        'cachedChunks': 0,
        'createdAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      await Future<void>.delayed(Duration.zero);
      expect(
        service.sessions
            .firstWhere((session) => session.id == 'send:bundle')
            .status,
        TransferSessionStatus.transferring,
      );
      expect(tasks.tasks.first.actionId, 'send:bundle');
      final transfer = service.sessions.firstWhere(
        (session) => session.id == 'send:bundle',
      );
      expect(transfer.networkBytes, 30);
      expect(transfer.diskBytes, 30);
      expect(transfer.diskSpeed, 6);
      expect(transfer.installProgress, .2);
      expect(transfer.diskSpeedSamples, [6]);

      engine.emit('session.updated', {
        ..._sessionJson('receive:bundle'),
        'direction': 'receive',
        'status': 'transferring',
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.offers, isEmpty);

      engine.emit('offer.received', offerJson);
      await Future<void>.delayed(Duration.zero);
      expect(service.offers, hasLength(1));
      engine.emit('session.updated', {
        ..._sessionJson('receive:bundle'),
        'direction': 'receive',
        'status': 'cancelled',
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.offers, isEmpty);

      engine.restoredSessions = [_sessionJson('send:restored')];
      engine.emit('engine.exit', {'message': 'fixture exit'});
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(engine.startCount, 2);
      expect(
        service.sessions.any((session) => session.id == 'send:restored'),
        isTrue,
      );
    } finally {
      service.dispose();
      tasks.dispose();
      library.dispose();
      settings.dispose();
      await root.delete(recursive: true);
    }
  });
}

Future<void> _withService(
  Future<void> Function(
    LanTransferService service,
    SettingsStore settings,
    _FakeEngine engine,
  )
  action,
) async {
  final root = await Directory.systemTemp.createTemp('fl-lan-startup-');
  final steam = Directory(p.join(root.path, 'steam'));
  await Directory(p.join(steam.path, 'steamapps')).create(recursive: true);
  final paths = AppPaths(root.path);
  await paths.initialize();
  final settings = SettingsStore(paths);
  await settings.set('steamPath', steam.path);
  final tasks = TaskCenter();
  final engine = _FakeEngine();
  final library = LibraryService(paths: paths, settings: settings);
  final service = LanTransferService(
    paths: paths,
    settings: settings,
    library: library,
    tasks: tasks,
    engine: engine,
  );
  try {
    await action(service, settings, engine);
  } finally {
    service.dispose();
    tasks.dispose();
    library.dispose();
    settings.dispose();
    await root.delete(recursive: true);
  }
}

class _FakeEngine implements LanTransferEngineTransport {
  final StreamController<LanTransferEngineEvent> _events =
      StreamController<LanTransferEngineEvent>.broadcast();
  final List<(String, Map<String, dynamic>)> requests = [];
  List<Map<String, dynamic>> restoredSessions = [];
  int startCount = 0;
  bool running = true;

  @override
  Stream<LanTransferEngineEvent> get events => _events.stream;

  @override
  bool get isRunning => running;

  @override
  Future<void> start(String dataDir) async {
    startCount++;
  }

  @override
  Future<dynamic> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    if (!running) throw StateError('LAN transfer engine is not running');
    requests.add((method, params));
    return switch (method) {
      'configure' => {'fingerprint': 'SELF', 'receiving': false},
      'session.list' => {'sessions': restoredSessions},
      'plan.prepare' => {
        'id': 'plan',
        'appId': 42,
        'gameName': 'Fixture',
        'installDir': 'Fixture',
        'selectedBytes': 100,
        'officialBytes': 100,
        'manifestBytes': 0,
        'optionalBytes': 0,
        'officialFiles': 2,
        'manifestFiles': 0,
        'chunkCount': 3,
        'luaAvailable': true,
        'luaEnabled': false,
        'manifestAvailable': true,
        'warnings': <String>[],
        'optionalFiles': <Map<String, dynamic>>[],
      },
      'cache.stats' => {'bytes': 0, 'files': 0},
      _ => {'ok': true},
    };
  }

  void emit(String name, Map<String, dynamic> data) {
    _events.add(LanTransferEngineEvent(name, data));
  }

  @override
  Future<void> close() => _events.close();
}

Map<String, dynamic> _sessionJson(String id) => {
  'id': id,
  'bundleId': id.split(':').last,
  'appId': 42,
  'gameName': 'Fixture',
  'direction': 'send',
  'peerId': 'peer',
  'peerAlias': 'Peer',
  'peerAddress': '127.0.0.1',
  'peerFingerprint': 'PEER',
  'status': 'failed',
  'totalBytes': 100,
  'transferredBytes': 50,
  'speed': 0,
  'peakSpeed': 12,
  'message': '',
  'canPause': true,
  'totalChunks': 3,
  'completedChunks': 1,
  'cachedChunks': 0,
  'createdAt': DateTime.now().millisecondsSinceEpoch ~/ 1000,
};
