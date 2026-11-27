import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/remote/cloud_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _TimestampStore extends RemoteStore {
  final requests = <String>[];
  final reads = <String>[];
  final old = DateTime.utc(2026, 11, 4, 14, 16, 13);
  final changeNumberModifiedAt = DateTime.utc(2026, 11, 17, 13, 41, 10);
  final stateModifiedAt = DateTime.utc(2026, 11, 17, 13, 41, 11);
  final savedAt = DateTime.fromMillisecondsSinceEpoch(
    1794922859 * 1000,
    isUtc: true,
  );
  final blob = DateTime.utc(2026, 11, 28, 10);
  bool omitTimestamps = false;

  @override
  Future<List<RemoteEntry>> list(String path) async {
    requests.add(path);
    return switch (path) {
      '' => [RemoteEntry(path: '123', isDirectory: true)],
      '123' => [
        RemoteEntry(path: '123/4115450', isDirectory: true, modifiedAt: old),
      ],
      '123/4115450' => [
        RemoteEntry(
          path: '123/4115450/state.cloudredirect',
          isDirectory: false,
          modifiedAt: stateModifiedAt,
        ),
        RemoteEntry(
          path: '123/4115450/cn.cloudredirect',
          isDirectory: false,
          modifiedAt: changeNumberModifiedAt,
        ),
        RemoteEntry(
          path: '123/4115450/blobs',
          isDirectory: true,
          modifiedAt: blob,
        ),
      ],
      '123/4115450/blobs' => [
        RemoteEntry(
          path: '123/4115450/blobs/save.bin',
          isDirectory: false,
          size: 4,
          modifiedAt: blob,
        ),
      ],
      _ => [],
    };
  }

  @override
  Future<void> delete(String path) async {}

  @override
  Future<Uint8List> read(String path) async {
    reads.add(path);
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'v': 2,
          'session': {'time': 1800000000},
          'files': {
            'older.dat': {
              if (!omitTimestamps)
                'ts': DateTime.utc(2026, 11, 16).millisecondsSinceEpoch ~/ 1000,
            },
            'save.dat': {
              if (!omitTimestamps) 'ts': savedAt.millisecondsSinceEpoch ~/ 1000,
            },
          },
        }),
      ),
    );
  }

  @override
  Future<void> testConnection() async {}

  @override
  Future<void> write(String path, List<int> bytes) async {}
}

void main() {
  late Directory temp;
  late SettingsStore settings;
  late CloudService service;
  late _TimestampStore remote;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-save-timestamp-');
    final paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    final steam = p.join(temp.path, 'Steam');
    await settings.set('steamPath', steam);
    remote = _TimestampStore();
    service = CloudService(
      paths: paths,
      settings: settings,
      remoteStore: remote,
      configDirectory: p.join(temp.path, 'config'),
      credentialCodec: CredentialCodec(
        protect: (bytes) => bytes,
        unprotect: (bytes) => bytes,
      ),
      processReader: () async => [],
    );
    await service.configureProvider('s3', const {
      'endpoint': 'https://example.test',
      'bucket': 'saves',
      'region': 'test-1',
      'access_key_id': 'test',
      'secret_access_key': 'secret',
    });
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'uses save data timestamps instead of container directory times',
    () async {
      final app = p.join(
        settings.steamPath,
        'cloud_redirect',
        'storage',
        '123',
        '4115450',
      );
      final cacheFile = File(p.join(app, 'game', 'data', 'save.dat'));
      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsBytes([1, 2, 3]);
      await cacheFile.setLastModified(remote.savedAt);
      final cacheModifiedAt = await cacheFile.lastModified();
      final localState = File(p.join(app, 'state.cloudredirect'));
      await localState.writeAsString('{"files":{}}');
      await localState.setLastModified(remote.blob);

      await service.refresh();

      final cache = service.saves.singleWhere(
        (save) => save.location == CloudSaveLocation.cache,
      );
      final cloud = service.saves.singleWhere((save) => save.isRemote);
      expect(cache.format, CloudSaveFormat.files);
      expect(cache.modifiedAt, cacheModifiedAt);
      expect(cloud.modifiedAt, remote.savedAt);
      expect(remote.requests, ['', '123', '123/4115450']);
      expect(remote.reads, ['123/4115450/state.cloudredirect']);

      await service.inspectSave(cloud);
      final inspected = service.saves.singleWhere((save) => save.isRemote);
      expect(inspected.modifiedAt, remote.savedAt);
      await service.inspectSave(cache);
      final inspectedCache = service.saves.singleWhere(
        (save) => save.location == CloudSaveLocation.cache,
      );
      expect(inspectedCache.modifiedAt, cacheModifiedAt);
    },
  );

  test('missing canonical file timestamps remain unknown', () async {
    remote.omitTimestamps = true;

    await service.refresh();

    final cloud = service.saves.singleWhere((save) => save.isRemote);
    expect(cloud.modifiedAt, isNull);
    expect(remote.reads, ['123/4115450/state.cloudredirect']);
  });
}
