import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/cloud/remote/cloud_remote.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/migration_store.dart';

class _GatedStore extends FixtureStore {
  final entered = <String, Completer<void>>{};
  final gates = <String, Completer<void>>{};
  final writes = <String>[];

  Completer<void> hold(String path) {
    entered[path] = Completer<void>();
    return gates[path] = Completer<void>();
  }

  @override
  Future<void> write(String path, List<int> bytes) async {
    writes.add(path);
    final gate = gates.remove(path);
    if (gate != null) {
      entered[path]!.complete();
      await gate.future;
    }
    await super.write(path, bytes);
  }
}

void main() {
  late Directory temporary;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService service;
  late _GatedStore remote;
  late ResourceCoordinator coordinator;

  Future<CloudSave> source(
    int appId,
    String content, {
    String suffix = '',
  }) async {
    final directory = Directory(
      p.join(temporary.path, 'sources', '$appId$suffix'),
    );
    await directory.create(recursive: true);
    await File(p.join(directory.path, 'slot')).writeAsString(content);
    return CloudSave(appId: appId, accountId: '123', path: directory.path);
  }

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('cloud-coordination-');
    paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', p.join(temporary.path, 'Steam'));
    coordinator = ResourceCoordinator();
    remote = _GatedStore();
    service = CloudService(
      paths: paths,
      settings: settings,
      coordinator: coordinator,
      remoteStore: remote,
      configDirectory: p.join(temporary.path, 'config'),
      credentialCodec: CredentialCodec(
        protect: (bytes) => bytes,
        unprotect: (bytes) => bytes,
      ),
      processReader: () async => [],
      capabilityProbe: (_) async => const CloudPluginCapabilities(),
    );
    await service.configureProvider('s3', {
      'endpoint': 'https://s3.fixture.invalid',
      'bucket': 'saves',
      'region': 'fixture',
      'access_key_id': 'fixture',
      'secret_access_key': 'fixture',
    });
  });

  tearDown(() async {
    for (final gate in remote.gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await service.shutdown();
    service.dispose();
    settings.dispose();
    coordinator.dispose();
    await temporary.delete(recursive: true);
  });

  test('direct uploads for different games enter execution together', () async {
    final first = await source(440, 'first');
    final second = await source(730, 'second');
    final firstGate = remote.hold('123/440/slot');
    final secondGate = remote.hold('123/730/slot');
    final firstWork = service.upload(first);
    await remote.entered['123/440/slot']!.future.timeout(
      const Duration(seconds: 5),
    );
    final secondWork = service.upload(second);
    try {
      await remote.entered['123/730/slot']!.future.timeout(
        const Duration(seconds: 5),
      );
      expect(service.isSaveBusy(first), isTrue);
      expect(service.isSaveBusy(second), isTrue);
      expect(remote.writes, ['123/440/slot', '123/730/slot']);
    } finally {
      firstGate.complete();
      secondGate.complete();
      await Future.wait([firstWork, secondWork]);
    }
    expect(utf8.decode(remote.files['123/440/slot']!), 'first');
    expect(utf8.decode(remote.files['123/730/slot']!), 'second');
  });

  test(
    'conflicting direct uploads queue and preserve a failed operation error',
    () async {
      final first = await source(440, 'failed');
      final second = await source(440, 'confirmed', suffix: '-second');
      final gate = remote.hold('123/440/slot');
      remote.failWrite = '123/440/slot';
      final firstWork = service.upload(first);
      final failure = expectLater(
        firstWork,
        throwsA(
          isA<RemoteStoreException>().having(
            (error) => error.toString(),
            'message',
            contains('write failed after bytes'),
          ),
        ),
      );
      await remote.entered['123/440/slot']!.future.timeout(
        const Duration(seconds: 5),
      );
      final secondWork = service.upload(second);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(remote.writes, ['123/440/slot']);
      } finally {
        gate.complete();
      }
      await failure;
      await secondWork;
      expect(remote.writes, ['123/440/slot', '123/440/slot']);
      expect(utf8.decode(remote.files['123/440/slot']!), 'confirmed');
    },
  );

  test(
    'pending preference targets remain independent while config commit waits',
    () async {
      final gate = Completer<void>();
      final configPath = p.join(service.configDirectory, 'config.json');
      final blocker = coordinator.run([
        ResourceAccess.write(ResourceScope.file(configPath)),
      ], () => gate.future);
      final first = service.syncAchievements.set(true);
      final second = service.syncPlaytime.set(true);
      expect(service.syncAchievements.value, isTrue);
      expect(service.syncPlaytime.value, isTrue);
      expect(service.status.syncAchievements, isFalse);
      expect(service.status.syncPlaytime, isFalse);
      expect(service.syncAchievements.phase, OperationPhase.waiting);
      gate.complete();
      await blocker;
      await Future.wait([first, second]);
      final config = jsonDecode(await File(configPath).readAsString()) as Map;
      expect(config['sync_achievements'], isTrue);
      expect(config['sync_playtime'], isTrue);
      expect(service.syncAchievements.confirmed, isTrue);
      expect(service.syncPlaytime.confirmed, isTrue);
    },
  );

  test(
    'two quick redirection choices register before I/O and commit in order',
    () async {
      final dll = File(p.join(settings.steamPath, 'cloud_redirect.dll'));
      await dll.parent.create(recursive: true);
      await dll.writeAsBytes([77, 90]);
      await service.refresh(includeRemote: false);
      final gate = Completer<void>();
      final blocker = coordinator.run([
        ResourceAccess.write(
          ResourceScope.file(p.join(service.configDirectory, 'config.json')),
        ),
      ], () => gate.future);
      final first = service.redirectEnabled.set(true);
      expect(service.redirectEnabled.value, isTrue);
      expect(service.redirectEnabled.confirmed, isFalse);
      expect(service.redirectEnabled.phase, OperationPhase.waiting);
      final second = service.redirectEnabled.set(false);
      expect(service.redirectEnabled.value, isFalse);
      expect(service.redirectEnabled.phase, OperationPhase.waiting);
      gate.complete();
      await blocker;
      expect(await Future.wait([first, second]), [true, false]);
      expect(service.redirectEnabled.confirmed, isFalse);
      expect(service.status.enabled, isFalse);
      final toml = KernelConfig(settings.steamPath).readSync();
      expect(toml['cloud'], containsPair('enabled', false));
    },
  );

  test(
    'folder aliases share actual directory claims while other games proceed',
    () async {
      final root = p.join(temporary.path, 'alias-storage');
      final first = await service.saveStorage(
        name: 'First',
        kind: 'folder',
        values: {'folder': root},
      );
      final aliasPath = Platform.isWindows ? root.toUpperCase() : root;
      final second = await service.saveStorage(
        name: 'Second',
        kind: 'folder',
        values: {'folder': aliasPath},
      );
      for (final appId in [440, 730]) {
        final file = File(p.join(root, '123', '$appId', 'slot'));
        await file.parent.create(recursive: true);
        await file.writeAsString('$appId');
      }
      final save = CloudSave(
        appId: 440,
        accountId: '123',
        path: p.join(aliasPath, '123', '440'),
        storageId: second.id,
      );
      final other = CloudSave(
        appId: 730,
        accountId: '123',
        path: p.join(root, '123', '730'),
        storageId: first.id,
      );
      final gate = Completer<void>();
      final blocker = coordinator.run([
        ResourceAccess.write(ResourceScope.file(p.join(root, '123', '440'))),
      ], () => gate.future);
      final destination = p.join(temporary.path, 'alias-export');
      final pending = service.download(save, destination);
      try {
        await service.download(other, p.join(temporary.path, 'other-export'));
        expect(await Directory(destination).exists(), isFalse);
        expect(service.isSaveBusy(save), isTrue);
      } finally {
        gate.complete();
        await blocker;
        await pending;
      }
      expect(await File(p.join(destination, 'slot')).readAsString(), '440');
    },
  );

  test(
    'queued plugin work rejects a relocated application data root',
    () async {
      final dll = File(p.join(settings.steamPath, 'cloud_redirect.dll'));
      await dll.parent.create(recursive: true);
      await dll.writeAsBytes([77, 90]);
      await service.refresh(includeRemote: false);
      final gate = Completer<void>();
      final blocker = coordinator.run([
        ResourceAccess.write(
          ResourceScope.file(p.join(service.configDirectory, 'config.json')),
        ),
      ], () => gate.future);
      final pending = service.redirectEnabled.set(true);
      final failed = expectLater(pending, throwsStateError);
      paths.configureBasePath(p.join(temporary.path, 'moved-data'));
      gate.complete();
      await blocker;
      await failed;
      expect(service.redirectEnabled.value, isFalse);
      expect(await KernelConfig(settings.steamPath).file.exists(), isFalse);
      expect(await Directory(paths.root).exists(), isFalse);
    },
  );
}
