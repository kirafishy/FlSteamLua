import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/remote/cloud_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _CountingStore extends RemoteStore {
  final requests = <String>[];
  Completer<void>? gate;
  final entered = Completer<void>();
  bool fail = false;

  @override
  Future<List<RemoteEntry>> list(String path) async {
    requests.add(path);
    if (path.isEmpty) {
      if (!entered.isCompleted) entered.complete();
      await gate?.future;
      if (fail) throw const RemoteStoreException('offline fixture');
      return const [RemoteEntry(path: '123', isDirectory: true)];
    }
    return const [
      RemoteEntry(path: '123/440', isDirectory: true),
      RemoteEntry(path: '123/730', isDirectory: true),
    ];
  }

  @override
  Future<void> delete(String path) async {}
  @override
  Future<Uint8List> read(String path) async => Uint8List(0);
  @override
  Future<void> testConnection() async {}
  @override
  Future<void> write(String path, List<int> bytes) async {}
}

void main() {
  late Directory temp;
  late SettingsStore settings;
  late CloudService service;
  late _CountingStore remote;
  Completer<void>? observedCredentialRead;
  const configuration = {
    'endpoint': 'https://example.test',
    'bucket': 'saves',
    'region': 'test-1',
    'access_key_id': 'test',
    'secret_access_key': 'secret',
  };

  setUp(() async {
    observedCredentialRead = null;
    temp = await Directory.systemTemp.createTemp('cloud-refresh-cache-');
    final paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', p.join(temp.path, 'Steam'));
    remote = _CountingStore();
    service = CloudService(
      paths: paths,
      settings: settings,
      remoteStore: remote,
      configDirectory: p.join(temp.path, 'config'),
      credentialCodec: CredentialCodec(
        protect: (bytes) => bytes,
        unprotect: (bytes) {
          final observed = observedCredentialRead;
          if (observed != null && !observed.isCompleted) observed.complete();
          return bytes;
        },
      ),
      processReader: () async => [],
    );
    await service.configureProvider('s3', configuration);
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'passive entry reuses inventory while manual refresh checks again',
    () async {
      await service.refreshIfNeeded();
      final checkedAt = service.checkedAt;
      expect(remote.requests, ['', '123', '123/440', '123/730']);
      await service.refreshIfNeeded();
      await service.refreshIfNeeded(appId: 440);
      expect(remote.requests, ['', '123', '123/440', '123/730']);
      expect(service.checkedAt, checkedAt);
      await service.refresh();
      expect(remote.requests, [
        '',
        '123',
        '123/440',
        '123/730',
        '',
        '123',
        '123/440',
        '123/730',
      ]);
    },
  );

  test('single-game inventory does not satisfy an all-games request', () async {
    await service.refreshIfNeeded(appId: 440);
    expect(service.saves.single.appId, 440);
    await service.refreshIfNeeded(appId: 440);
    expect(remote.requests, ['', '123', '123/440']);
    await service.refreshIfNeeded();
    expect(
      service.saves.map((save) => save.appId),
      unorderedEquals([440, 730]),
    );
    expect(remote.requests, [
      '',
      '123',
      '123/440',
      '',
      '123',
      '123/440',
      '123/730',
    ]);
  });

  for (final browseOtherStorage in [false, true]) {
    test(
      'single-game refresh preserves other cache games while browsing ${browseOtherStorage ? 'another' : 'active'} storage',
      () async {
        final cacheRoot = p.join(
          settings.steamPath,
          'cloud_redirect',
          'storage',
          '123',
        );
        for (final appId in [440, 730]) {
          final file = File(p.join(cacheRoot, '$appId', 'slot'));
          await file.parent.create(recursive: true);
          await file.writeAsString('save');
        }
        if (browseOtherStorage) {
          final other = await service.saveStorage(
            name: 'Other',
            kind: 's3',
            values: {...configuration, 'bucket': 'other'},
          );
          await service.browseStorage(other.id);
          expect(service.browsingStorageId, isNot(service.activeStorageId));
        } else {
          await service.refresh();
        }
        expect(
          service.saves.where(
            (save) => save.location == CloudSaveLocation.cache,
          ),
          hasLength(2),
        );

        final removed = Directory(p.join(cacheRoot, '440'));
        await removed.delete(recursive: true);
        await service.refresh(appId: 440);
        final requests = remote.requests.length;
        await service.refreshIfNeeded();

        expect(remote.requests, hasLength(requests));
        final cache = service.saves
            .where((save) => save.location == CloudSaveLocation.cache)
            .toList();
        expect(cache.map((save) => save.appId), [730]);
        expect(cache.single.storageId, service.activeStorageId);
        expect(
          service.saves
              .where((save) => save.isRemote)
              .map((save) => save.appId),
          unorderedEquals([440, 730]),
        );
      },
    );
  }

  test('concurrent refreshes share one pending inventory request', () async {
    remote.gate = Completer<void>();
    final first = service.refreshIfNeeded();
    await remote.entered.future;
    final second = service.refresh();
    // Let the second caller finish its local configuration reads while the
    // shared remote request is held at the provider boundary.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    remote.gate!.complete();
    await Future.wait([first, second]);
    expect(remote.requests, ['', '123', '123/440', '123/730']);
  });

  test('returning to an in-flight storage preserves its inventory and clears loading', () async {
    final other = await service.saveStorage(
      name: 'Other',
      kind: 's3',
      values: {...configuration, 'bucket': 'other'},
    );
    remote.gate = Completer<void>();
    final first = service.refreshIfNeeded();
    await remote.entered.future.timeout(const Duration(seconds: 5));
    final requests = <Future<void>>[first];
    try {
      final otherIdentityRead = Completer<void>();
      observedCredentialRead = otherIdentityRead;
      requests.add(service.browseStorage(other.id));
      await otherIdentityRead.future.timeout(const Duration(seconds: 5));
      // Identity lookup has read its last file. Finish its continuation while
      // the original provider request remains held.
      await Future<void>.delayed(Duration.zero);

      final currentIdentityRead = Completer<void>();
      observedCredentialRead = currentIdentityRead;
      requests.add(service.browseStorage('current'));
      await currentIdentityRead.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      expect(service.browsingStorageId, 'current');
      expect(service.loading, isTrue);
      expect(remote.requests, ['']);
    } finally {
      observedCredentialRead = null;
      remote.gate!.complete();
      await Future.wait(requests);
    }
    expect(service.loading, isFalse);
    expect(service.lastError, isNull);
    expect(
      service.saves.map((save) => save.appId),
      unorderedEquals([440, 730]),
    );
    expect(service.saves.every((save) => save.storageId == 'current'), isTrue);
    expect(remote.requests, ['', '123', '123/440', '123/730']);
    await service.refreshIfNeeded();
    expect(remote.requests, ['', '123', '123/440', '123/730']);
  });

  test('failed listing is not retried on passive entry', () async {
    remote.fail = true;
    await expectLater(
      service.refreshIfNeeded(),
      throwsA(isA<RemoteStoreException>()),
    );
    expect(service.lastError, contains('offline fixture'));
    await service.refreshIfNeeded();
    expect(remote.requests, ['']);
    remote.fail = false;
    await service.refresh();
    expect(service.lastError, isNull);
    expect(remote.requests, ['', '', '123', '123/440', '123/730']);
  });

  test(
    'cancelled inventory is not remembered as a completed attempt',
    () async {
      remote.gate = Completer<void>();
      final context = TaskContext(TaskProgress('refresh', 'refresh'), () {});
      final first = service.refreshIfNeeded(context: context);
      final cancelled = expectLater(first, throwsA(isA<TaskCancelled>()));
      await remote.entered.future;
      context.task.cancellationRequested = true;
      remote.gate!.complete();
      await cancelled;
      await service.refreshIfNeeded();
      expect(remote.requests, ['', '', '123', '123/440', '123/730']);
    },
  );

  test('target settings changes invalidate passive inventory', () async {
    await service.refreshIfNeeded();
    await service.configureProvider('s3', {
      ...configuration,
      'bucket': 'other',
    });
    await service.refreshIfNeeded();
    expect(remote.requests, [
      '',
      '123',
      '123/440',
      '123/730',
      '',
      '123',
      '123/440',
      '123/730',
    ]);
  });

  test('OAuth token renewal retains inventory while an account change invalidates it', () async {
    await service.credentials.write('gdrive', {
      'access_token': 'first',
      'refresh_token': 'renew-first',
      'remote_account_id': 'account-a',
      'expires_at': 100,
    });
    await service.configureProvider('gdrive', {});
    await service.refreshIfNeeded();
    await service.credentials.write('gdrive', {
      'access_token': 'renewed',
      'refresh_token': 'renew-next',
      'remote_account_id': 'account-a',
      'expires_at': 200,
    });
    await service.refreshIfNeeded();
    expect(remote.requests, ['', '123', '123/440', '123/730']);
    await service.credentials.write('gdrive', {
      'access_token': 'different-account',
      'remote_account_id': 'account-b',
    });
    await service.refreshIfNeeded();
    expect(remote.requests, [
      '',
      '123',
      '123/440',
      '123/730',
      '',
      '123',
      '123/440',
      '123/730',
    ]);
  });

  test(
    'Steam and kernel paths participate in passive inventory identity',
    () async {
      await service.refreshIfNeeded();
      await settings.set('steamPath', p.join(temp.path, 'Another Steam'));
      await service.refreshIfNeeded();
      expect(remote.requests, [
        '',
        '123',
        '123/440',
        '123/730',
        '',
        '123',
        '123/440',
        '123/730',
      ]);
    },
  );

  test('a workflow wrapper reuses inventory without invalidating it', () async {
    remote.gate = Completer<void>();
    final first = service.refreshIfNeeded();
    await remote.entered.future;
    await service.runMutation(() async {
      remote.gate!.complete();
      await service.refreshIfNeeded();
    });
    await first;
    expect(remote.requests, ['', '123', '123/440', '123/730']);
    await service.refreshIfNeeded();
    expect(remote.requests, ['', '123', '123/440', '123/730']);
  });
}
