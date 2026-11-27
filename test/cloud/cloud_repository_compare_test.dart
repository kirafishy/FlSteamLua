import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/remote/remote_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class _MemoryRemoteStore implements RemoteStore {
  final files = <String, List<int>>{};

  @override
  Future<List<RemoteEntry>> list(String path) async {
    final prefix = path.isEmpty ? '' : '$path/';
    final entries = <String, RemoteEntry>{};
    for (final file in files.entries.where(
      (entry) => entry.key.startsWith(prefix),
    )) {
      final suffix = file.key.substring(prefix.length);
      final slash = suffix.indexOf('/');
      final child = slash < 0
          ? file.key
          : '$prefix${suffix.substring(0, slash)}';
      entries[child] = RemoteEntry(
        path: child,
        isDirectory: slash >= 0,
        size: slash < 0 ? file.value.length : 0,
      );
    }
    return entries.values.toList();
  }

  @override
  Future<Uint8List> read(String path) async => Uint8List.fromList(files[path]!);

  @override
  Future<void> write(String path, List<int> bytes) async {
    files[path] = [...bytes];
  }

  @override
  Future<void> delete(String path) async {
    files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<void> testConnection() async {}
}

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService service;
  final codec = CredentialCodec(
    protect: (bytes) => Uint8List.fromList(bytes),
    unprotect: (bytes) => Uint8List.fromList(bytes),
  );

  CloudService create(RemoteStore remote) => CloudService(
    paths: paths,
    settings: settings,
    configDirectory: p.join(temp.path, 'config'),
    credentialCodec: codec,
    processReader: () async => [],
    remoteStore: remote,
    client: MockClient((_) async => http.Response('offline', 503)),
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-repository-compare-');
    paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', p.join(temp.path, 'steam'));
    service = create(_MemoryRemoteStore());
    await service.setSyncPath(p.join(temp.path, 'original'));
  });

  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  test('compares raw cache files recursively with repository state', () async {
    final remoteStore = _MemoryRemoteStore();
    service.dispose();
    service = create(remoteStore);
    await service.configureProvider('s3', {
      'endpoint': 'https://fixture.invalid',
      'region': 'test',
      'bucket': 'compare',
      'access_key_id': 'key',
      'secret_access_key': 'secret',
    });

    const accountId = '467385386';
    const appId = 602960;
    const prefix = 'Daedalic Entertainment GmbH/Barotrauma/Multiplayer';
    const sharedName = '$prefix/shared.save';
    const localOnlyName = '$prefix/local-only.save';
    const changedName = '$prefix/changed.save';
    const remoteOnlyName = '$prefix/remote-only.save';
    final cachePath = p.join(temp.path, 'cache', accountId, '$appId');
    final cacheFiles = {
      sharedName: utf8.encode('same'),
      localOnlyName: utf8.encode('local'),
      changedName: utf8.encode('local content'),
    };
    for (final entry in cacheFiles.entries) {
      final file = File(p.join(cachePath, p.fromUri(Uri(path: entry.key))));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value);
    }
    await File(p.join(cachePath, 'manifest.cloudredirect')).writeAsString('{}');

    final remoteOnly = utf8.encode('remote');
    remoteStore.files['$accountId/$appId/state.cloudredirect'] = utf8.encode(
      jsonEncode({
        'v': 2,
        'cn': 5,
        'files': {
          sharedName: {
            'sha': sha1.convert(cacheFiles[sharedName]!).toString(),
            'size': cacheFiles[sharedName]!.length,
            'ts': 1,
          },
          changedName: {
            'sha': sha1.convert(utf8.encode('other content')).toString(),
            'size': utf8.encode('other content').length,
            'ts': 2,
          },
          remoteOnlyName: {
            'sha': sha1.convert(remoteOnly).toString(),
            'size': remoteOnly.length,
            'ts': 3,
          },
        },
      }),
    );

    final result = await service.compareRepository(
      CloudSave(
        appId: appId,
        accountId: accountId,
        path: cachePath,
        location: CloudSaveLocation.cache,
        format: CloudSaveFormat.files,
      ),
      CloudSave(
        appId: appId,
        accountId: accountId,
        path: '$accountId/$appId',
        location: CloudSaveLocation.remote,
        storageId: service.activeStorageId,
      ),
    );

    expect(result.localOnly, [localOnlyName]);
    expect(result.remoteOnly, [remoteOnlyName]);
    expect(result.changed, [changedName]);
  });
}
