import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_native_sync.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/cloud/remote/native_provider_store.dart';
import 'package:fl_steam_lua/features/cloud/remote/remote_store.dart';
import 'package:fl_steam_lua/features/library/process_observer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class ObjectStore implements RemoteStore {
  final files = <String, List<int>>{};
  final listed = <String>[];
  final deleted = <String>[];
  bool failList = false, denyWrites = false;
  int failWriteAt = -1, writes = 0;
  int failAfterWriteAt = -1, failDeleteAt = -1, deletes = 0;
  @override
  Future<List<RemoteEntry>> list(String path) async {
    if (failList) throw const RemoteStoreException('offline');
    listed.add(path);
    final prefix = path.isEmpty ? '' : '$path/';
    final result = <String, RemoteEntry>{};
    for (final file in files.entries.where((e) => e.key.startsWith(prefix))) {
      final suffix = file.key.substring(prefix.length),
          slash = file.key.substring(prefix.length).indexOf('/');
      final child = slash < 0
          ? file.key
          : '$prefix${suffix.substring(0, slash)}';
      result[child] = RemoteEntry(
        path: child,
        isDirectory: slash >= 0,
        size: slash < 0 ? file.value.length : 0,
      );
    }
    return result.values.toList();
  }

  @override
  Future<Uint8List> read(String path) async => Uint8List.fromList(files[path]!);
  @override
  Future<void> write(String path, List<int> bytes) async {
    if (++writes == failWriteAt || denyWrites) {
      throw const RemoteStoreException('write failed');
    }
    files[path] = [...bytes];
    if (writes == failAfterWriteAt) {
      throw const RemoteStoreException('write response lost');
    }
  }

  @override
  Future<void> delete(String path) async {
    if (++deletes == failDeleteAt) {
      throw const RemoteStoreException('delete failed');
    }
    deleted.add(path);
    files.remove(path);
  }

  @override
  Future<void> testConnection() async {
    await list('');
  }
}

class _NativeProbeWorker extends CloudWorker {
  final files = <String, List<int>>{};
  final writes = <String>[];
  int calls = 0;
  void Function()? afterWrite;

  @override
  Future<CloudProviderCapabilities> providerInfo(
    String library,
    String provider,
  ) async => CloudProviderCapabilities(
    provider: provider,
    layout: 'files',
    requiresSteamSession: true,
  );

  @override
  Future<Map<String, dynamic>> providerFiles({
    required String library,
    required String provider,
    required String initPath,
    required Map<String, dynamic> request,
    required bool requiresSteamSession,
    TaskContext? context,
  }) async {
    calls++;
    final path = request['path'] as String;
    final result = <String, dynamic>{
      'success': true,
      'provider': provider,
      'layout': 'files',
      'requires_steam_session': true,
      'identity': '123',
    };
    if (request['operation'] == 'list') {
      return {...result, 'complete': true, 'entries': <Object>[]};
    }
    if (!RegExp(r'^123/7/\.flsteamlua-probe-[0-9]+$').hasMatch(path)) {
      throw StateError('Native probe must use the signed-in account namespace');
    }
    switch (request['operation']) {
      case 'write':
        files[path] = await File(
          request['payload_path'] as String,
        ).readAsBytes();
        writes.add(path);
        afterWrite?.call();
        return {...result, 'size': files[path]!.length};
      case 'read':
        await File(
          request['payload_path'] as String,
        ).writeAsBytes(files[path]!);
        return {...result, 'size': files[path]!.length};
      case 'delete':
        files.remove(path);
        return {...result, 'accepted': true};
      default:
        throw StateError('Unexpected probe operation');
    }
  }
}

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService service;
  final codec = CredentialCodec(
    protect: (b) => Uint8List.fromList(b.map((v) => v ^ 42).toList()),
    unprotect: (b) => Uint8List.fromList(b.map((v) => v ^ 42).toList()),
  );
  Map<String, dynamic> s3(String bucket) => {
    'endpoint': 'https://fixture.invalid',
    'region': 'test',
    'bucket': bucket,
    'access_key_id': 'key',
    'secret_access_key': 'secret-$bucket',
  };
  Future<File> write(String path, String text) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(text);
  }

  CloudService create({
    RemoteStore? remote,
    CloudNativeRunner? native,
    String Function()? kernelRoot,
    CloudWorker? worker,
    CloudCapabilityProbe? capabilityProbe,
    Future<List<RunningProcess>> Function()? processReader,
  }) => CloudService(
    paths: paths,
    settings: settings,
    configDirectory: p.join(temp.path, 'config'),
    credentialCodec: codec,
    processReader: processReader ?? () async => [],
    remoteStore: remote,
    nativeRunner: native,
    kernelRoot: kernelRoot,
    worker: worker,
    capabilityProbe: capabilityProbe,
    client: MockClient((_) async => http.Response('offline', 503)),
  );
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-management-');
    paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', p.join(temp.path, 'steam'));
    service = create();
    await service.setSyncPath(p.join(temp.path, 'original'));
  });
  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'named same-provider targets isolate credentials; browsing never activates',
    () async {
      service.dispose();
      service = create(remote: ObjectStore());
      await service.refreshStatus();
      final original = service.syncPath;
      final a = await service.saveStorage(
        name: 'A',
        kind: 's3',
        values: s3('a'),
      );
      final b = await service.saveStorage(
        name: 'B',
        kind: 's3',
        values: s3('b'),
      );
      expect(service.activeStorageId, 'current');
      expect(
        (await service.storageValues(a.id))['secret_access_key'],
        'secret-a',
      );
      expect(
        (await service.storageValues(b.id))['secret_access_key'],
        'secret-b',
      );
      await service.activateStorage(a.id);
      final configFile = File(p.join(service.configDirectory, 'config.json'));
      final activeBytes = await configFile.readAsBytes();
      await service.browseStorage(b.id);
      expect(await configFile.readAsBytes(), activeBytes);
      expect(service.activeStorageId, a.id);
      expect(service.browsingStorageId, b.id);
      final config = jsonDecode(await configFile.readAsString());
      expect(config['token_paths']['s3'], endsWith('${a.id}.json'));
      final encrypted = await File(
        config['token_path'] as String,
      ).readAsBytes();
      expect(
        utf8.decode(encrypted, allowMalformed: true),
        isNot(contains('secret-a')),
      );
      await service.activateStorage('current');
      expect(service.syncPath, original);
      await service.reorderStorages([b.id, 'current', a.id]);
      await service.loadProfiles();
      expect(service.savedStorageProfiles.map((v) => v.id), [
        b.id,
        'current',
        a.id,
      ]);
      await service.removeStorage(a.id);
      expect(
        await File(
          p.join(service.configDirectory, 'profiles', '${a.id}.json'),
        ).exists(),
        isFalse,
      );
    },
  );

  test(
    'saved read-write probes persist their result without activating',
    () async {
      final store = ObjectStore();
      service.dispose();
      service = create(remote: store);
      await service.refreshStatus();
      final profile = await service.saveStorage(
        name: 'Offline storage',
        kind: 's3',
        values: s3('saved'),
      );
      final config = File(p.join(service.configDirectory, 'config.json'));
      final before = await config.readAsBytes();
      final result = await service.testStorage(profile.id, write: true);
      expect(result.writeVerified, isTrue);
      expect(result.target.storageId, profile.id);
      expect(store.files, isEmpty);
      expect(service.activeStorageId, 'current');
      expect(service.browsingStorageId, 'current');
      expect(await config.readAsBytes(), before);
      await service.loadProfiles();
      expect(service.storage(profile.id).checkedAt, result.checkedAt);
      expect(service.storage(profile.id).writeTested, isTrue);
      expect(
        await File(
          p.join(service.configDirectory, 's3_credentials.json'),
        ).exists(),
        isFalse,
      );
      store.failList = true;
      await expectLater(
        service.testStorage(profile.id),
        throwsA(isA<RemoteStoreException>()),
      );
      await service.loadProfiles();
      expect(service.storage(profile.id).checkedAt, isNull);
      expect(service.storage(profile.id).writeTested, isFalse);
      expect(await config.readAsBytes(), before);
    },
  );

  test(
    'saving offline configurations does not inspect remote storage',
    () async {
      final store = ObjectStore()..failList = true;
      service.dispose();
      service = create(remote: store);
      await service.refreshStatus();
      final folder = p.join(temp.path, 'missing', 'saves');
      await service.saveStorage(
        name: 'Uncreated folder',
        kind: 'folder',
        values: {'folder': folder},
      );
      await service.saveStorage(
        name: 'Offline S3',
        kind: 's3',
        values: s3('a'),
      );
      expect(await Directory(folder).exists(), isFalse);
      expect(store.listed, isEmpty);
      expect(store.writes, 0);
      expect(service.activeStorageId, 'current');
    },
  );

  test('760 configurations save and edit before Steam starts', () async {
    final worker = _NativeProbeWorker();
    var running = false;
    await write(p.join(settings.steamPath, 'cloud_redirect.dll'), 'fixture');
    service.dispose();
    service = create(
      worker: worker,
      capabilityProbe: (_) async =>
          const CloudPluginCapabilities(steam760: true),
      processReader: () async => [
        if (running)
          RunningProcess(
            pid: 42,
            executablePath: p.join(settings.steamPath, 'steam.exe'),
          ),
      ],
    );
    await service.refreshStatus();
    final profile = await service.saveStorage(
      name: '760',
      kind: 'steam760',
      values: {},
    );
    await service.activateStorage(profile.id);
    await service.saveStorage(
      id: profile.id,
      name: 'Renamed offline',
      kind: 'steam760',
      values: {},
    );
    expect(service.storage(profile.id).name, 'Renamed offline');
    expect(worker.calls, 0);
    await expectLater(service.testStorage(profile.id), throwsStateError);
    expect(worker.calls, 0);
    await expectLater(service.targetFor(profile.id), throwsStateError);
    running = true;
    final result = await service.testStorage(profile.id, write: true);
    expect(result.writeVerified, isTrue);
    expect(worker.writes, hasLength(1));
    expect(worker.files, isEmpty);
    await service.loadProfiles();
    expect(service.storage(profile.id).checkedAt, result.checkedAt);
    expect(service.storage(profile.id).writeTested, isTrue);
    expect(service.storage(profile.id).summary, 'steam760 · 123');
    running = false;
    await service.saveStorage(
      id: profile.id,
      name: 'Edited after check',
      kind: 'steam760',
      values: {},
    );
    expect(service.storage(profile.id).checkedAt, isNull);
    expect(service.storage(profile.id).writeTested, isFalse);
    running = true;
    final task = TaskProgress('probe', 'Write probe');
    worker.afterWrite = () => task.cancellationRequested = true;
    await expectLater(
      service.testStorage(
        profile.id,
        write: true,
        context: TaskContext(task, () {}),
      ),
      throwsA(isA<TaskCancelled>()),
    );
    expect(worker.files, isEmpty);
    expect(service.storage(profile.id).checkedAt, isNull);
  });

  test(
    'inactive folder backups restore only their captured location and reject changed targets',
    () async {
      final a = await service.saveStorage(
        name: 'A',
        kind: 'folder',
        values: {'folder': p.join(temp.path, 'a')},
      );
      final b = await service.saveStorage(
        name: 'B',
        kind: 'folder',
        values: {'folder': p.join(temp.path, 'b')},
      );
      final fa = await write(p.join(a.folder, '123', '440', 'save'), 'a');
      final fb = await write(p.join(b.folder, '123', '440', 'save'), 'b');
      await service.activateStorage(a.id);
      await service.browseStorage(b.id);
      final backup = await service.backup(440, selection: service.saves.single);
      await fb.writeAsString('new-b');
      await service.restore(backup);
      expect(await fb.readAsString(), 'b');
      expect(await fa.readAsString(), 'a');
      final before = (await service.backups())
          .where((v) => v.reason == 'beforeRestore')
          .single;
      expect(
        await File(p.join(before.path, '0', 'save')).readAsString(),
        'new-b',
      );
      await service.saveStorage(
        id: b.id,
        name: 'B',
        kind: 'folder',
        values: {'folder': p.join(temp.path, 'other')},
      );
      await expectLater(service.restore(backup), throwsStateError);
      expect(await fb.readAsString(), 'b');
    },
  );

  test(
    'listing reads metadata without blobs; failed refresh preserves last remote results',
    () async {
      final store = ObjectStore()..files['123/440/blobs/slot/hash'] = [1, 2, 3];
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('a'));
      await service.refresh(appId: 440);
      expect(store.listed, ['', '123', '123/440']);
      expect(service.saves.single.detailsLoaded, isFalse);
      final row = service.saves.single;
      await service.inspectSave(row);
      expect(service.saves.single.size, 3);
      await service.refreshStatus();
      expect(service.saves.single.size, 3);
      store.failList = true;
      await expectLater(
        service.refresh(appId: 440),
        throwsA(isA<RemoteStoreException>()),
      );
      expect(service.saves.single.id, row.id);
      expect(service.lastError, contains('offline'));
    },
  );

  test(
    'prefix deletion removes every object and can restore the exact selected account',
    () async {
      final store = ObjectStore()
        ..files.addAll({
          '123/440/a/one': [1],
          '123/440/a/two': [2],
          '456/440/keep': [3],
        });
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('a'));
      await service.refresh();
      final row = service.saves.firstWhere((v) => v.accountId == '123');
      final backup = await service.delete(
        await service.previewDelete(440, selection: row),
      );
      expect(store.files.keys, ['456/440/keep']);
      await service.restore(backup);
      expect(store.files.keys.toSet(), {
        '123/440/a/one',
        '123/440/a/two',
        '456/440/keep',
      });
    },
  );

  test(
    'failed repository upload restores overwritten and removes newly written objects',
    () async {
      final store = ObjectStore()..files['123/440/slot'] = utf8.encode('old');
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('a'));
      final source = p.join(temp.path, 'copy');
      await write(p.join(source, 'slot'), 'new');
      await write(p.join(source, 'extra'), 'extra');
      store.failWriteAt = 2;
      await expectLater(
        service.upload(CloudSave(appId: 440, accountId: '123', path: source)),
        throwsA(isA<RemoteStoreException>()),
      );
      expect(store.files.keys, ['123/440/slot']);
      expect(utf8.decode(store.files['123/440/slot']!), 'old');
      expect((await service.backups()).single.reason, 'beforeUpload');
    },
  );

  test('rejected restore leaves all untouched remote saves in place', () async {
    final store = ObjectStore()..files['123/440/slot'] = utf8.encode('backup');
    service.dispose();
    service = create(remote: store);
    await service.configureProvider('s3', s3('restore'));
    final backup = await service.backup(440);
    final current = {
      '123/440/slot': utf8.encode('current'),
      '123/440/extra': utf8.encode('keep'),
    };
    store.files
      ..clear()
      ..addAll(current);
    store.denyWrites = true;

    await expectLater(
      service.restore(backup),
      throwsA(isA<RemoteStoreException>()),
    );

    expect(store.files, current);
    expect(store.deleted, isEmpty);
    expect(store.writes, 1);
    final before = (await service.backups()).singleWhere(
      (item) => item.reason == 'beforeRestore',
    );
    await service.verifyBackup(before);
    expect(
      await File(p.join(before.path, '0', 'slot')).readAsString(),
      'current',
    );
  });

  test(
    'rejected upload preserves untouched remote saves and its backup',
    () async {
      final current = {
        '123/440/slot': utf8.encode('current'),
        '123/440/extra': utf8.encode('keep'),
      };
      final store = ObjectStore()
        ..files.addAll(current)
        ..denyWrites = true;
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('upload'));
      final source = p.join(temp.path, 'upload');
      await write(p.join(source, 'slot'), 'replacement');

      await expectLater(
        service.upload(CloudSave(appId: 440, accountId: '123', path: source)),
        throwsA(isA<RemoteStoreException>()),
      );

      expect(store.files, current);
      expect(store.deleted, isEmpty);
      expect(store.writes, 1);
      final before = (await service.backups()).single;
      expect(before.reason, 'beforeUpload');
      await service.verifyBackup(before);
    },
  );

  test(
    'partial restore rolls back attempted files after a lost write response',
    () async {
      final store = ObjectStore()
        ..files.addAll({
          '123/440/a': utf8.encode('backup a'),
          '123/440/b': utf8.encode('new file'),
          '123/440/c': utf8.encode('backup c'),
        });
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('restore'));
      final backup = await service.backup(440);
      final current = {
        '123/440/a': utf8.encode('current a'),
        '123/440/c': utf8.encode('current c'),
        '123/440/extra': utf8.encode('keep'),
      };
      store.files
        ..clear()
        ..addAll(current);
      store.failAfterWriteAt = 3;

      await expectLater(
        service.restore(backup),
        throwsA(isA<RemoteStoreException>()),
      );

      expect(store.files, current);
      expect(store.deleted, ['123/440/b']);
    },
  );

  test(
    'partial upload restores replaced files and removes only new files',
    () async {
      final current = {
        '123/440/a': utf8.encode('current a'),
        '123/440/c': utf8.encode('current c'),
        '123/440/extra': utf8.encode('keep'),
      };
      final store = ObjectStore()
        ..files.addAll(current)
        ..failAfterWriteAt = 3;
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('upload'));
      final source = p.join(temp.path, 'upload');
      for (final name in ['a', 'b', 'c']) {
        await write(p.join(source, name), 'replacement $name');
      }

      await expectLater(
        service.upload(CloudSave(appId: 440, accountId: '123', path: source)),
        throwsA(isA<RemoteStoreException>()),
      );

      expect(store.files, current);
      expect(store.deleted, ['123/440/b']);
    },
  );

  test(
    'failed removal of restore extras rolls back only changed objects',
    () async {
      final store = ObjectStore()
        ..files['123/440/slot'] = utf8.encode('backup');
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('restore'));
      final backup = await service.backup(440);
      final current = {
        '123/440/slot': utf8.encode('current'),
        '123/440/extra-a': utf8.encode('extra a'),
        '123/440/extra-b': utf8.encode('extra b'),
        '456/440/other': utf8.encode('other account'),
      };
      store.files
        ..clear()
        ..addAll(current);
      store.failDeleteAt = 2;

      await expectLater(
        service.restore(backup),
        throwsA(isA<RemoteStoreException>()),
      );

      expect(store.files, current);
      expect(store.deleted, ['123/440/extra-a']);
      store.failDeleteAt = -1;
      await service.restore(backup);
      expect(store.files, {
        '123/440/slot': utf8.encode('backup'),
        '456/440/other': utf8.encode('other account'),
      });
    },
  );

  test(
    'repository comparison reads canonical cloud state when manifest is absent',
    () async {
      final same = utf8.encode('same');
      final localOnly = utf8.encode('local only');
      final remoteOnly = utf8.encode('remote only');
      final localChanged = utf8.encode('local version');
      final remoteChanged = utf8.encode('remote version');
      final localPath = p.join(temp.path, 'local-repository', '123', '440');
      await write(
        p.join(localPath, 'manifest.cloudredirect'),
        jsonEncode({
          'same': {
            'sha': sha1.convert(same).toString(),
            'size': same.length,
            'ts': 1,
          },
          'local-only': {
            'sha': sha1.convert(localOnly).toString(),
            'size': localOnly.length,
            'ts': 2,
          },
          'changed': {
            'sha': sha1.convert(localChanged).toString(),
            'size': localChanged.length,
            'ts': 3,
          },
        }),
      );
      final store = ObjectStore()
        ..files['123/440/state.cloudredirect'] = utf8.encode(
          jsonEncode({
            'v': 1,
            'cn': 5,
            'files': {
              'same': {
                'sha': sha1.convert(same).toString(),
                'size': same.length,
                'ts': 1,
                'ps': 1,
                'pt': 3,
                'root': 0,
                'machine': 0,
              },
              'remote-only': {
                'sha': sha1.convert(remoteOnly).toString(),
                'size': remoteOnly.length,
                'ts': 2,
              },
              'changed': {
                'sha': sha1.convert(remoteChanged).toString(),
                'size': remoteChanged.length,
                'ts': 3,
              },
            },
          }),
        );
      service.dispose();
      service = create(remote: store);
      await service.configureProvider('s3', s3('compare'));
      final local = CloudSave(
        appId: 440,
        accountId: '123',
        path: localPath,
        location: CloudSaveLocation.folder,
      );
      final remote = CloudSave(
        appId: 440,
        accountId: '123',
        path: '123/440',
        location: CloudSaveLocation.remote,
        storageId: service.activeStorageId,
      );

      final result = await service.compareRepository(local, remote);
      expect(result.localOnly, ['local-only']);
      expect(result.remoteOnly, ['remote-only']);
      expect(result.changed, ['changed']);
    },
  );

  test(
    'notes, checksum verification and pinned retention survive reload',
    () async {
      final file = await write(
        p.join(service.syncPath, '123', '440', 'slot'),
        'one',
      );
      final first = await service.backup(440);
      await file.writeAsString('two');
      final second = await service.backup(440);
      await service.updateBackup(first, note: 'milestone', pinned: true);
      await service.verifyBackup(first);
      final records = await service.backups();
      final pinned = records.firstWhere((v) => v.path == first.path);
      expect(pinned.note, 'milestone');
      expect(pinned.pinned, isTrue);
      expect(pinned.verifiedAt, isNotNull);
      expect(
        await service.retentionCandidates(appId: 440, keep: 1, maxBytes: 0),
        isEmpty,
      );
      expect(
        (await service.retentionCandidates(
          appId: 440,
          keep: 0,
          maxBytes: 1,
        )).single.path,
        second.path,
      );
      await expectLater(service.removeBackups([pinned]), throwsStateError);
      await service.removeBackups([second]);
      expect((await service.backups()).single.path, first.path);
    },
  );

  for (final dedicatedMode in [false, true]) {
    test(
      'native pull verifies and rolls back ${dedicatedMode ? 'dedicated' : 'Steam'} cache content',
      () async {
        final kernelRoot = dedicatedMode
            ? p.join(temp.path, 'dedicated')
            : settings.steamPath;
        final bytes = utf8.encode('remote');
        final store = ObjectStore()
          ..files.addAll({
            '123/440/cn.cloudredirect': utf8.encode('2'),
            '123/440/manifest.cloudredirect': utf8.encode(
              jsonEncode({
                'slot': {
                  'sha': sha1.convert(bytes).toString(),
                  'size': bytes.length,
                  'ts': 1,
                },
              }),
            ),
          });
        var corrupt = false;
        String? calledCloudRoot;
        service.dispose();
        service = create(
          remote: store,
          kernelRoot: () => kernelRoot,
          native:
              ({
                required library,
                required provider,
                required accountId,
                required appId,
                required cloudRoot,
                context,
              }) async {
                calledCloudRoot = cloudRoot;
                expect(provider, 's3');
                expect(appId, 440);
                expect(accountId, '123');
                await write(
                  p.join(
                    cloudRoot,
                    'storage',
                    accountId,
                    '$appId',
                    'cn.cloudredirect',
                  ),
                  '2',
                );
                await write(
                  p.join(cloudRoot, 'storage', accountId, '$appId', 'slot'),
                  corrupt ? 'broken' : 'remote',
                );
                return {
                  'success': true,
                  'drained': true,
                  'local_cn': 2,
                  'local_file_count': 1,
                  'had_newer': true,
                };
              },
        );
        await File(
          p.join(kernelRoot, 'cloud_redirect.dll'),
        ).parent.create(recursive: true);
        await File(
          p.join(kernelRoot, 'cloud_redirect.dll'),
        ).writeAsBytes([77, 90]);
        final cache = await write(
          p.join(kernelRoot, 'cloud_redirect', 'storage', '123', '440', 'slot'),
          'local',
        );
        final otherCache = dedicatedMode
            ? await write(
                p.join(
                  settings.steamPath,
                  'cloud_redirect',
                  'storage',
                  '123',
                  '440',
                  'slot',
                ),
                'unrelated Steam cache',
              )
            : null;
        await service.configureProvider('s3', s3('a'));
        await service.refresh();
        final row = service.saves.firstWhere((v) => v.isRemote);
        final receipt = await service.synchronize(row);
        expect(receipt.changed, isTrue);
        expect(calledCloudRoot, p.join(kernelRoot, 'cloud_redirect'));
        expect(await cache.readAsString(), 'remote');
        if (otherCache != null) {
          expect(await otherCache.readAsString(), 'unrelated Steam cache');
        }
        expect((await service.backups()).single.reason, 'beforeSync');
        corrupt = true;
        await expectLater(service.synchronize(row), throwsStateError);
        expect(await cache.readAsString(), 'remote');
        if (otherCache != null) {
          expect(await otherCache.readAsString(), 'unrelated Steam cache');
        }
      },
    );
  }
}
