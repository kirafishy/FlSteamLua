import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/content_sources/content_source_browser_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  const origin = 'https://source.example.test';
  final link = Uri.parse('$origin/login');
  late int port;
  late http.Client client;
  late ContentSourceBrowserVerification configuration;

  setUp(() async {
    final available = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = available.port;
    await available.close(force: true);
    client = IOClient(_LoopbackHttpOverrides().createHttpClient(null));
    configuration = ContentSourceBrowserVerification.fromJson({
      'port': port,
      'origin': origin,
      'callbackPath': '/bind',
      'probes': {
        '/ping': {'ok': true},
        '/health': {
          'ok': true,
          'bind': {'bound': false},
        },
      },
    });
  });
  tearDown(() => client.close());

  Future<http.Response> request(
    String method,
    String path, {
    String? requestOrigin = origin,
    String? body,
  }) async {
    final request = http.Request(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    if (requestOrigin != null) request.headers['Origin'] = requestOrigin;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = body;
    }
    return http.Response.fromStream(await client.send(request));
  }

  Future<void> expectPortReleased() async {
    final rebound = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    await rebound.close(force: true);
  }

  test(
    'listens before browser launch and receives declared probes and binding',
    () async {
      final cancelled = Completer<void>();
      const callback = {
        'steamid': '76561198000000001',
        'token': 'fixture-secret',
        'server': origin,
        'persona': 'Fixture',
      };
      final result = await const ContentSourceBrowserAuth().authorize(
        link: link,
        configuration: configuration,
        cancelled: cancelled.future,
        openBrowser: (uri) async {
          expect(uri, link);
          final options = await request('OPTIONS', '/bind');
          expect(options.statusCode, 204);
          expect(options.headers['access-control-allow-origin'], origin);
          expect(
            options.headers['access-control-allow-private-network'],
            'true',
          );
          expect(
            options.headers['access-control-allow-methods'],
            'GET, POST, OPTIONS',
          );
          expect(
            options.headers['access-control-allow-headers'],
            'content-type',
          );
          expect(jsonDecode((await request('GET', '/ping')).body), {
            'ok': true,
          });
          expect(jsonDecode((await request('GET', '/health')).body), {
            'ok': true,
            'bind': {'bound': false},
          });
          final bound = await request(
            'POST',
            '/bind',
            body: jsonEncode(callback),
          );
          expect(bound.statusCode, 200);
          expect(jsonDecode(bound.body), {'ok': true});
          return true;
        },
      );
      expect(result, callback);
      await expectPortReleased();
    },
  );

  test(
    'rejects foreign origins, unknown routes, invalid JSON and oversized payloads',
    () async {
      final result = await const ContentSourceBrowserAuth().authorize(
        link: link,
        configuration: configuration,
        cancelled: Completer<void>().future,
        openBrowser: (_) async {
          final foreign = await request(
            'POST',
            '/bind',
            requestOrigin: 'https://other.example.test',
            body: '{}',
          );
          expect(foreign.statusCode, 403);
          expect(
            foreign.headers.containsKey('access-control-allow-origin'),
            isFalse,
          );
          expect(
            (await request('GET', '/ping', requestOrigin: null)).statusCode,
            403,
          );
          expect((await request('GET', '/unknown')).statusCode, 404);
          expect((await request('GET', '/bind')).statusCode, 405);
          expect(
            (await request('POST', '/bind', body: 'not JSON')).statusCode,
            400,
          );
          expect((await request('POST', '/bind', body: '[]')).statusCode, 400);
          expect(
            (await request(
              'POST',
              '/bind',
              body: 'x' * (ContentSourceBrowserAuth.maxCallbackBytes + 1),
            )).statusCode,
            413,
          );
          expect(
            (await request(
              'POST',
              '/bind',
              body: '{"accepted":true}',
            )).statusCode,
            200,
          );
          return true;
        },
      );
      expect(result, {'accepted': true});
      await expectPortReleased();
    },
  );

  test(
    'cancellation interrupts browser launch and releases its port',
    () async {
      final cancelled = Completer<void>();
      final opened = Completer<void>();
      final browser = Completer<bool>();
      final authorization = const ContentSourceBrowserAuth().authorize(
        link: link,
        configuration: configuration,
        cancelled: cancelled.future,
        openBrowser: (_) {
          opened.complete();
          return browser.future;
        },
      );
      final stopped = expectLater(authorization, throwsA(isA<TaskCancelled>()));
      await opened.future;
      cancelled.complete();
      await stopped;
      browser.complete(false);
      await expectPortReleased();
    },
  );

  test('timeout and a failed browser launch both release the port', () async {
    await expectLater(
      const ContentSourceBrowserAuth(
        timeout: Duration(milliseconds: 50),
      ).authorize(
        link: link,
        configuration: configuration,
        cancelled: Completer<void>().future,
        openBrowser: (_) async => true,
      ),
      throwsA(
        isA<ContentSourceBrowserAuthException>().having(
          (error) => error.failure,
          'failure',
          ContentSourceBrowserAuthFailure.timedOut,
        ),
      ),
    );
    await expectPortReleased();
    await expectLater(
      const ContentSourceBrowserAuth().authorize(
        link: link,
        configuration: configuration,
        cancelled: Completer<void>().future,
        openBrowser: (_) async => false,
      ),
      throwsA(
        isA<ContentSourceBrowserAuthException>().having(
          (error) => error.failure,
          'failure',
          ContentSourceBrowserAuthFailure.openFailed,
        ),
      ),
    );
    await expectPortReleased();
  });

  test(
    'occupied port fails without launching the browser or stopping its owner',
    () async {
      final owner = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      var opened = false;
      try {
        await expectLater(
          const ContentSourceBrowserAuth().authorize(
            link: link,
            configuration: configuration,
            cancelled: Completer<void>().future,
            openBrowser: (_) async {
              opened = true;
              return true;
            },
          ),
          throwsA(
            isA<ContentSourceBrowserAuthException>()
                .having(
                  (error) => error.failure,
                  'failure',
                  ContentSourceBrowserAuthFailure.portUnavailable,
                )
                .having((error) => error.port, 'port context', port),
          ),
        );
        expect(opened, isFalse);
        expect(owner.port, port);
      } finally {
        await owner.close(force: true);
      }
      await expectPortReleased();
    },
  );

  test('rejects invalid external browser configuration', () {
    final valid = <String, Object?>{
      'port': port,
      'origin': origin,
      'callbackPath': '/bind',
      'probes': const <String, Object?>{},
    };
    for (final invalid in [
      {...valid, 'port': 0},
      {...valid, 'port': 65536},
      {...valid, 'origin': 'http://source.example.test'},
      {...valid, 'origin': '$origin/path'},
      {...valid, 'origin': 'https://user:secret@source.example.test'},
      {...valid, 'callbackPath': '//bind'},
      {
        ...valid,
        'probes': {'/bind': <String, Object?>{}},
      },
    ]) {
      expect(
        () => ContentSourceBrowserVerification.fromJson(invalid),
        throwsFormatException,
      );
    }
  });
}
