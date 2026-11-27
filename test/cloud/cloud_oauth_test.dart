import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_credentials.dart';
import 'package:fl_steam_lua/features/cloud/cloud_oauth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('PKCE uses RFC 7636 S256 challenge', () {
    expect(
      CloudOAuth.codeChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
      'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
    );
  });

  test('callback rejects state mismatch and provider denial', () {
    expect(
      () => CloudOAuth.callbackCode(
        Uri.parse('/?state=other&code=code'),
        'expected',
      ),
      throwsFormatException,
    );
    expect(
      () => CloudOAuth.callbackCode(
        Uri.parse('/?state=expected&error=denied'),
        'expected',
      ),
      throwsStateError,
    );
    expect(
      CloudOAuth.callbackCode(
        Uri.parse('/?state=expected&code=code'),
        'expected',
      ),
      'code',
    );
  });

  test('expired OAuth token is refreshed and rotated token persisted', () async {
    final temp = await Directory.systemTemp.createTemp('flsteam-oauth-');
    final codec = CredentialCodec(
      protect: (value) => Uint8List.fromList(value),
      unprotect: (value) => Uint8List.fromList(value),
    );
    final credentials = CloudCredentialStore(temp.path, codec);
    final now = DateTime.utc(2026, 11, 1);
    await credentials.write('gdrive', {
      'access_token': 'expired',
      'refresh_token': 'refresh',
      'expires_at': 1,
      'remote_account_id': 'account-A',
      'account_label': 'Alice',
    });
    final oauth = CloudOAuth(
      client: MockClient((request) async {
        expect(request.url.host, 'oauth2.googleapis.com');
        expect(request.bodyFields['grant_type'], 'refresh_token');
        expect(request.bodyFields['refresh_token'], 'refresh');
        return http.Response(
          '{"access_token":"new","refresh_token":"rotated","expires_in":3600}',
          200,
        );
      }),
      credentials: credentials,
      openBrowser: (_) async => true,
      clock: () => now,
    );
    expect(await oauth.accessToken('gdrive'), 'new');
    final value = (await credentials.read('gdrive'))!;
    expect(value['refresh_token'], 'rotated');
    expect(value['remote_account_id'], 'account-A');
    expect(value['account_label'], 'Alice');
    expect(value['expires_at'], now.millisecondsSinceEpoch ~/ 1000 + 3600);
    await temp.delete(recursive: true);
  });

  test('valid token avoids network requests', () async {
    final temp = await Directory.systemTemp.createTemp('flsteam-oauth-');
    final credentials = CloudCredentialStore(
      temp.path,
      CredentialCodec(protect: (b) => b, unprotect: (b) => b),
    );
    final now = DateTime.utc(2026, 11, 1);
    await credentials.write('onedrive', {
      'access_token': 'valid',
      'refresh_token': 'refresh',
      'expires_at': now.millisecondsSinceEpoch ~/ 1000 + 3600,
    });
    final oauth = CloudOAuth(
      client: MockClient(
        (request) async => throw StateError('Unexpected network request'),
      ),
      credentials: credentials,
      openBrowser: (_) async => true,
      clock: () => now,
    );
    expect(await oauth.accessToken('onedrive'), 'valid');
    await temp.delete(recursive: true);
  });

  test(
    'cancellation interrupts browser opening and releases the callback port',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'flsteam-oauth-cancel-',
      );
      final client = MockClient(
        (_) async =>
            throw StateError('Cancelled login must not request tokens'),
      );
      final browser = Completer<bool>();
      final opened = Completer<Uri>();
      final oauth = CloudOAuth(
        client: client,
        credentials: CloudCredentialStore(
          temp.path,
          CredentialCodec(protect: (b) => b, unprotect: (b) => b),
        ),
        openBrowser: (uri) {
          opened.complete(uri);
          return browser.future;
        },
      );
      final task = TaskProgress('oauth-cancel', 'Login');
      final login = oauth.authorizeDraft(
        'gdrive',
        context: TaskContext(task, () {}),
      );
      final authorizationUri = await opened.future;
      final redirect = Uri.parse(
        authorizationUri.queryParameters['redirect_uri']!,
      );
      task.cancellationRequested = true;
      try {
        await expectLater(
          login.timeout(const Duration(seconds: 1)),
          throwsA(isA<TaskCancelled>()),
        );
        final rebound = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          redirect.port,
        );
        await rebound.close(force: true);
      } finally {
        browser.complete(false);
        await login.then<void>((_) {}, onError: (Object _) {});
        client.close();
        await temp.delete(recursive: true);
      }
    },
  );

  test(
    'form cancellation releases a waiting callback and allows retry',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'flsteam-oauth-retry-',
      );
      final opened = [Completer<Uri>(), Completer<Uri>()];
      var attempt = 0;
      final client = MockClient(
        (_) async =>
            throw StateError('Cancelled login must not request tokens'),
      );
      final oauth = CloudOAuth(
        client: client,
        credentials: CloudCredentialStore(
          temp.path,
          CredentialCodec(protect: (b) => b, unprotect: (b) => b),
        ),
        openBrowser: (uri) async {
          opened[attempt++].complete(uri);
          return true;
        },
      );
      try {
        for (var i = 0; i < opened.length; i++) {
          final cancelled = Completer<void>();
          final login = oauth.authorizeDraft(
            'gdrive',
            cancelled: cancelled.future,
          );
          final uri = await opened[i].future;
          final redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
          await Future<void>.delayed(Duration.zero);
          final stopped = expectLater(
            login.timeout(const Duration(seconds: 1)),
            throwsA(isA<TaskCancelled>()),
          );
          cancelled.complete();
          await stopped;
          final rebound = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            redirect.port,
          );
          await rebound.close(force: true);
        }
      } finally {
        client.close();
        await temp.delete(recursive: true);
      }
    },
  );

  test(
    'cancellation aborts token I/O and ignores a late token result',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'flsteam-oauth-token-',
      );
      final credentials = CloudCredentialStore(
        temp.path,
        CredentialCodec(protect: (b) => b, unprotect: (b) => b),
      );
      final opened = Completer<Uri>();
      final requested = Completer<http.AbortableRequest>();
      final response = Completer<http.StreamedResponse>();
      final cancelled = Completer<void>();
      final client = MockClient.streaming((request, body) async {
        await body.drain<void>();
        requested.complete(request as http.AbortableRequest);
        return response.future;
      });
      final oauth = CloudOAuth(
        client: client,
        credentials: credentials,
        openBrowser: (uri) async {
          opened.complete(uri);
          return true;
        },
      );
      final login = oauth.authorize('gdrive', cancelled: cancelled.future);
      try {
        await _sendCallback(await opened.future);
        final request = await requested.future;
        expect(request.bodyFields['grant_type'], 'authorization_code');
        final stopped = expectLater(
          login.timeout(const Duration(seconds: 1)),
          throwsA(isA<TaskCancelled>()),
        );
        cancelled.complete();
        await stopped;
        await request.abortTrigger!.timeout(const Duration(seconds: 1));
        response.complete(
          http.StreamedResponse(
            Stream.value(
              utf8.encode(
                '{"access_token":"late-token","refresh_token":"late-refresh"}',
              ),
            ),
            200,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(await credentials.read('gdrive'), isNull);
      } finally {
        if (!cancelled.isCompleted) cancelled.complete();
        client.close();
        await temp.delete(recursive: true);
      }
    },
  );

  test(
    'successful authorization exchanges PKCE and returns draft tokens',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'flsteam-oauth-success-',
      );
      final credentials = CloudCredentialStore(
        temp.path,
        CredentialCodec(protect: (b) => b, unprotect: (b) => b),
      );
      final opened = Completer<Uri>();
      final client = MockClient((request) async {
        final uri = await opened.future;
        expect(request.bodyFields['code'], 'fixture-code');
        expect(
          CloudOAuth.codeChallenge(request.bodyFields['code_verifier']!),
          uri.queryParameters['code_challenge'],
        );
        return http.Response(
          '{"access_token":"new","refresh_token":"offline","expires_in":3600}',
          200,
        );
      });
      final oauth = CloudOAuth(
        client: client,
        credentials: credentials,
        openBrowser: (uri) async {
          opened.complete(uri);
          return true;
        },
      );
      try {
        final login = oauth.authorizeDraft('gdrive');
        await _sendCallback(await opened.future);
        final result = await login;
        expect(result['access_token'], 'new');
        expect(result['refresh_token'], 'offline');
        expect(await credentials.read('gdrive'), isNull);
      } finally {
        client.close();
        await temp.delete(recursive: true);
      }
    },
  );
}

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
