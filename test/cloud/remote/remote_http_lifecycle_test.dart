import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_credentials.dart';
import 'package:fl_steam_lua/features/cloud/cloud_oauth.dart';
import 'package:fl_steam_lua/features/cloud/remote/cloud_http_requests.dart';
import 'package:fl_steam_lua/features/cloud/remote/cloud_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _s3 = S3Config(
  endpoint: 'https://fixture.invalid',
  bucket: 'saves',
  accessKeyId: 'fixture',
  secretAccessKey: 'fixture',
);

class _WaitingClient extends http.BaseClient {
  final response = Completer<http.StreamedResponse>();
  http.BaseRequest? request;
  bool aborted = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest value) {
    request = value;
    if (value case http.Abortable(:final abortTrigger?)) {
      abortTrigger.then((_) {
        aborted = true;
        if (!response.isCompleted) {
          response.completeError(http.RequestAbortedException(value.url));
        }
      });
    }
    return response.future;
  }
}

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  final providers = <String, (int, RemoteStore Function(http.Client))>{
    'S3': (45, (client) => S3RemoteStore(client, _s3)),
    'Google Drive': (
      60,
      (client) => GoogleDriveRemoteStore(client, () async => 'fixture'),
    ),
    'OneDrive': (
      60,
      (client) => OneDriveRemoteStore(client, () async => 'fixture'),
    ),
    'WebDAV': (
      2,
      (client) => WebDavRemoteStore(
        client,
        const WebDavConfig(url: 'https://fixture.invalid', timeoutSec: 2),
      ),
    ),
  };

  for (final entry in providers.entries) {
    testWidgets('${entry.key} times out and aborts while awaiting headers', (
      tester,
    ) async {
      final client = _WaitingClient();
      final store = entry.value.$2(client);
      final result = expectLater(
        store.list(''),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump();
      expect(client.request, isNotNull);
      await tester.pump(Duration(seconds: entry.value.$1 + 1));
      await result;
      expect(client.aborted, isTrue);
    });
  }

  testWidgets('response body and headers share one request deadline', (
    tester,
  ) async {
    final client = _WaitingClient();
    final body = StreamController<List<int>>();
    final result = expectLater(
      S3RemoteStore(client, _s3).read('123/440/slot'),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(seconds: 40));
    client.response.complete(http.StreamedResponse(body.stream, 200));
    await tester.pump();
    body.add([1]);
    await tester.pump(const Duration(seconds: 6));
    await result;
    expect(client.aborted, isTrue);
    await body.close();
  });

  testWidgets('cancelling one task leaves another cloud request running', (
    tester,
  ) async {
    final requests = CloudHttpRequests();
    final first = _WaitingClient();
    final second = _WaitingClient();
    final task = TaskContext(TaskProgress('cancel', 'cancel'), () {});
    final cancelled = expectLater(
      S3RemoteStore(first, _s3, requests: requests, context: task).read('slot'),
      throwsA(isA<TaskCancelled>()),
    );
    final pending = S3RemoteStore(second, _s3, requests: requests).read('slot');
    await tester.pump();
    task.task.cancellationRequested = true;
    await tester.pump(const Duration(milliseconds: 100));
    await cancelled;
    expect(first.aborted, isTrue);
    expect(second.aborted, isFalse);
    second.response.complete(http.StreamedResponse(Stream.value([7, 8]), 200));
    await tester.pump();
    expect(await pending, [7, 8]);
    requests.close();
  });

  testWidgets('pre-cancelled task never starts a cloud request', (
    tester,
  ) async {
    final client = _WaitingClient();
    final task = TaskContext(
      TaskProgress('cancelled', 'cancelled')..cancellationRequested = true,
      () {},
    );
    await expectLater(
      S3RemoteStore(client, _s3, context: task).read('slot'),
      throwsA(isA<TaskCancelled>()),
    );
    expect(client.request, isNull);
  });

  for (final provider in ['gdrive', 'onedrive']) {
    testWidgets('$provider token refresh is cancelled with its task', (
      tester,
    ) async {
      final client = _WaitingClient();
      final requests = CloudHttpRequests();
      final context = TaskContext(TaskProgress('token', 'token'), () {});
      var persisted = false;
      final oauth = CloudOAuth(
        client: client,
        requests: requests,
        credentials: CloudCredentialStore(
          'unused',
          CredentialCodec(
            protect: (bytes) => bytes,
            unprotect: (bytes) => bytes,
          ),
        ),
        openBrowser: (_) async => true,
      );
      Future<String> token() => oauth.tokenFor(
        provider,
        {
          'access_token': 'expired',
          'expires_at': 1,
          'refresh_token': 'fixture',
        },
        (_) async {
          persisted = true;
        },
        context: context,
      );
      final store = provider == 'gdrive'
          ? GoogleDriveRemoteStore(
              client,
              token,
              requests: requests,
              context: context,
            )
          : OneDriveRemoteStore(
              client,
              token,
              requests: requests,
              context: context,
            );
      final result = expectLater(store.list(''), throwsA(isA<TaskCancelled>()));
      await tester.pump();
      expect(client.request!.method, 'POST');
      context.task.cancellationRequested = true;
      await tester.pump(const Duration(milliseconds: 100));
      await result;
      expect(client.aborted, isTrue);
      expect(persisted, isFalse);
      requests.close();
    });
  }

  for (final cancelTask in [true, false]) {
    test(
      '${cancelTask ? 'task cancellation' : 'cloud shutdown'} releases an actual HTTP request waiting for headers',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final root = await Directory.systemTemp.createTemp('cloud-http-');
        final paths = AppPaths(root.path);
        await paths.initialize();
        final settings = SettingsStore(paths);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final received = Completer<HttpRequest>();
        final listener = server.listen((request) => received.complete(request));
        final cloud = CloudService(
          paths: paths,
          settings: settings,
          configDirectory: '${root.path}/configuration',
          credentialCodec: CredentialCodec(
            protect: (bytes) => bytes,
            unprotect: (bytes) => bytes,
          ),
          processReader: () async => [],
        );
        final tasks = TaskCenter();
        try {
          await cloud.configureProvider('s3', {
            'endpoint': 'http://127.0.0.1:${server.port}',
            'allow_insecure_http': true,
            'bucket': 'saves',
            'region': 'test',
            'access_key_id': 'fixture',
            'secret_access_key': 'fixture',
          });
          final operation = tasks.run('read', (context) async {
            final remote = await cloud.remoteFor('current', context: context);
            return remote.read('123/440/slot');
          });
          final cancelled = expectLater(
            operation,
            throwsA(isA<TaskCancelled>()),
          );
          await received.future.timeout(const Duration(seconds: 5));
          if (cancelTask) {
            tasks.cancel(tasks.tasks.single.id);
          } else {
            await cloud.shutdown();
          }
          await cancelled.timeout(const Duration(seconds: 5));
          await tasks.cancelAndWait().timeout(const Duration(seconds: 5));
          expect(tasks.tasks.single.status, TaskStatus.cancelled);
          if (cancelTask) {
            // A later operation is still allowed after cancelling just one task.
            final responding = await HttpServer.bind(
              InternetAddress.loopbackIPv4,
              0,
            );
            try {
              responding.listen((request) async {
                request.response.add(utf8.encode('still available'));
                await request.response.close();
              });
              await cloud.configureProvider('s3', {
                'endpoint': 'http://127.0.0.1:${responding.port}',
                'allow_insecure_http': true,
                'bucket': 'saves',
                'region': 'test',
                'access_key_id': 'fixture',
                'secret_access_key': 'fixture',
              });
              final remote = await cloud.remoteFor('current');
              expect(utf8.decode(await remote.read('slot')), 'still available');
            } finally {
              await responding.close(force: true);
            }
          } else {
            final remote = await cloud.remoteFor('current');
            await expectLater(
              remote.read('slot'),
              throwsA(isA<TaskCancelled>()),
            );
          }
        } finally {
          await cloud.shutdown();
          cloud.dispose();
          tasks.dispose();
          settings.dispose();
          await listener.cancel();
          await server.close(force: true);
          await root.delete(recursive: true);
        }
      }, _LoopbackHttpOverrides()),
    );
  }
}
