import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class _S3Server {
  final files = <String, List<int>>{};
  final deleted = <String>[];
  final pendingWrite = Completer<http.AbortableRequest>();
  bool writeAborted = false;
  int writes = 0;
  late final client = MockClient.streaming(_handle);

  http.StreamedResponse _response(List<int> bytes, [int status = 200]) =>
      http.StreamedResponse(Stream.value(bytes), status);

  Future<http.StreamedResponse> _handle(
    http.BaseRequest request,
    Stream<List<int>> body,
  ) async {
    final bytes = await body.fold<List<int>>(
      [],
      (all, chunk) => all..addAll(chunk),
    );
    expect(request.url.host, 's3.fixture.invalid');
    expect(request.url.pathSegments.first, 'saves');
    final path = request.url.pathSegments.skip(1).join('/');
    if (request.method == 'GET' &&
        request.url.queryParameters['list-type'] == '2') {
      final prefix = request.url.queryParameters['prefix']!;
      final directories = <String>{};
      final xml = StringBuffer(
        '<ListBucketResult><IsTruncated>false</IsTruncated>',
      );
      for (final entry in files.entries) {
        if (!entry.key.startsWith(prefix)) continue;
        final relative = entry.key.substring(prefix.length);
        final slash = relative.indexOf('/');
        if (slash < 0) {
          xml.write(
            '<Contents><Key>${entry.key}</Key><Size>${entry.value.length}</Size></Contents>',
          );
        } else {
          directories.add('$prefix${relative.substring(0, slash)}/');
        }
      }
      for (final directory in directories) {
        xml.write(
          '<CommonPrefixes><Prefix>$directory</Prefix></CommonPrefixes>',
        );
      }
      xml.write('</ListBucketResult>');
      return _response(utf8.encode(xml.toString()));
    }
    if (request.method == 'GET') {
      return files.containsKey(path)
          ? _response(files[path]!)
          : _response([], 404);
    }
    if (request.method == 'PUT') {
      files[path] = bytes;
      if (++writes == 2) {
        final pending = request as http.AbortableRequest;
        pendingWrite.complete(pending);
        // The server accepted the bytes but has not returned response headers.
        await pending.abortTrigger;
        writeAborted = true;
        throw http.RequestAbortedException(request.url);
      }
      return _response([]);
    }
    expect(request.method, 'DELETE');
    deleted.add(path);
    files.remove(path);
    return _response([]);
  }
}

void main() {
  test(
    'shutdown cancels a pending upload and restores only its changed files',
    () async {
      final temporary = await Directory.systemTemp.createTemp(
        'cloud-http-shutdown-',
      );
      final paths = AppPaths(p.join(temporary.path, 'app'));
      await paths.initialize();
      final settings = SettingsStore(paths);
      await settings.set('steamPath', p.join(temporary.path, 'Steam'));
      final current = {
        '123/440/slot-a': utf8.encode('current a'),
        '123/440/slot-b': utf8.encode('current b'),
        '123/440/extra': utf8.encode('untouched extra'),
        '456/440/other': utf8.encode('other account'),
      };
      final server = _S3Server()..files.addAll(current);
      final service = CloudService(
        paths: paths,
        settings: settings,
        client: server.client,
        configDirectory: p.join(temporary.path, 'config'),
        credentialCodec: CredentialCodec(
          protect: (bytes) => bytes,
          unprotect: (bytes) => bytes,
        ),
        processReader: () async => [],
      );
      final tasks = TaskCenter();
      addTearDown(() async {
        await service.shutdown();
        service.dispose();
        tasks.dispose();
        settings.dispose();
        await temporary.delete(recursive: true);
      });
      await service.configureProvider('s3', {
        'endpoint': 'https://s3.fixture.invalid',
        'bucket': 'saves',
        'region': 'fixture',
        'access_key_id': 'fixture',
        'secret_access_key': 'fixture',
      });
      final source = Directory(p.join(temporary.path, 'upload'));
      await source.create();
      for (final name in ['slot-a', 'slot-b']) {
        await File(
          p.join(source.path, name),
        ).writeAsString('replacement $name');
      }
      final operation = tasks.run(
        'upload',
        (context) => service.runMutation(
          () => service.upload(
            CloudSave(appId: 440, accountId: '123', path: source.path),
            context: context,
          ),
        ),
      );
      final cancelled = expectLater(operation, throwsA(isA<TaskCancelled>()));
      await server.pendingWrite.future.timeout(const Duration(seconds: 5));
      expect(server.writes, 2);
      expect(server.files['123/440/slot-a'], isNot(current['123/440/slot-a']));
      expect(server.files['123/440/slot-b'], isNot(current['123/440/slot-b']));

      tasks.requestCancellation();
      await service.shutdown();
      await cancelled.timeout(const Duration(seconds: 5));
      await tasks.cancelAndWait();

      expect(server.writeAborted, isTrue);
      expect(tasks.tasks.single.status, TaskStatus.cancelled);
      expect(service.busy, isFalse);
      expect(server.files, current);
      expect(server.deleted, isEmpty);
      final before = (await service.backups()).single;
      expect(before.reason, 'beforeUpload');
      await service.verifyBackup(before);
      expect(
        await File(p.join(before.path, '0', 'slot-a')).readAsString(),
        'current a',
      );
      expect(
        await File(p.join(before.path, '0', 'extra')).readAsString(),
        'untouched extra',
      );
    },
  );
}
