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

void main() {
  late Directory temp;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService service;
  late http.Client client;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-authorize-account-');
    paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', p.join(temp.path, 'Steam'));
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    client.close();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  CloudService create(Future<bool> Function(Uri) openBrowser) => CloudService(
    paths: paths,
    settings: settings,
    client: client,
    openBrowser: openBrowser,
    configDirectory: p.join(temp.path, 'config'),
    credentialCodec: CredentialCodec(protect: (b) => b, unprotect: (b) => b),
    processReader: () async => [],
  );

  test(
    'cancel account lookup aborts GET and discards a late account',
    () async {
      final opened = Completer<Uri>();
      final requested = Completer<http.AbortableRequest>();
      final accountResponse = Completer<http.StreamedResponse>();
      client = MockClient.streaming((request, body) async {
        await body.drain<void>();
        if (request.method == 'POST') {
          expect(request.url.host, 'oauth2.googleapis.com');
          return _jsonResponse({
            'access_token': 'draft-token',
            'refresh_token': 'draft-refresh',
          });
        }
        expect(request.method, 'GET');
        expect(request.url.path, '/drive/v3/about');
        expect(request.headers['Authorization'], 'Bearer draft-token');
        requested.complete(request as http.AbortableRequest);
        return accountResponse.future;
      });
      service = create((uri) async {
        opened.complete(uri);
        return true;
      });
      final cancelled = Completer<void>();
      var returned = false;
      final login = service
          .authorizeStorage('gdrive', cancelled: cancelled.future)
          .then((value) {
            returned = true;
            return value;
          });
      try {
        await _sendCallback(await opened.future);
        final request = await requested.future;
        final stopped = expectLater(
          login.timeout(const Duration(seconds: 1)),
          throwsA(isA<TaskCancelled>()),
        );
        cancelled.complete();
        await stopped;
        await request.abortTrigger!.timeout(const Duration(seconds: 1));
        accountResponse.complete(
          _jsonResponse({
            'user': {
              'permissionId': 'late-account',
              'emailAddress': 'late@example.invalid',
            },
          }),
        );
        await Future<void>.delayed(Duration.zero);
        expect(returned, isFalse);
        expect(await service.credentials.read('gdrive'), isNull);
        expect(service.savedStorageProfiles, isEmpty);
        expect(
          await File(p.join(service.configDirectory, 'config.json')).exists(),
          isFalse,
        );
      } finally {
        if (!cancelled.isCompleted) cancelled.complete();
        if (!accountResponse.isCompleted) {
          accountResponse.complete(_jsonResponse({}));
        }
      }
    },
  );

  for (final provider in ['gdrive', 'onedrive']) {
    test('$provider account identity is returned only as a draft', () async {
      final opened = Completer<Uri>();
      client = MockClient((request) async {
        if (request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'access_token': 'draft-token',
              'refresh_token': 'draft-refresh',
            }),
            200,
          );
        }
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer draft-token');
        final account = provider == 'gdrive'
            ? {
                'user': {
                  'permissionId': 'google-account',
                  'emailAddress': 'fixture@example.invalid',
                  'displayName': 'Google Fixture',
                },
              }
            : {
                'id': 'onedrive-account',
                'owner': {
                  'user': {'displayName': 'OneDrive Fixture'},
                },
              };
        return http.Response(jsonEncode(account), 200);
      });
      service = create((uri) async {
        opened.complete(uri);
        return true;
      });
      final login = service.authorizeStorage(provider);
      await _sendCallback(await opened.future);
      final result = await login;
      expect(result['access_token'], 'draft-token');
      expect(result['refresh_token'], 'draft-refresh');
      expect(
        result['remote_account_id'],
        provider == 'gdrive' ? 'google-account' : 'onedrive-account',
      );
      expect(
        result['account_label'],
        provider == 'gdrive' ? 'fixture@example.invalid' : 'OneDrive Fixture',
      );
      expect(await service.credentials.read(provider), isNull);
      expect(service.savedStorageProfiles, isEmpty);
    });
  }
}

http.StreamedResponse _jsonResponse(Map<String, dynamic> value) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(value))), 200);

Future<void> _sendCallback(Uri authorization) async {
  final redirect = Uri.parse(authorization.queryParameters['redirect_uri']!);
  final callback = redirect.replace(
    host: '127.0.0.1',
    queryParameters: {
      'state': authorization.queryParameters['state']!,
      'code': 'fixture-code',
    },
  );
  final browser = HttpClient();
  try {
    final response = await (await browser.getUrl(callback)).close();
    expect(response.statusCode, HttpStatus.ok);
    await response.drain<void>();
  } finally {
    browser.close(force: true);
  }
}
