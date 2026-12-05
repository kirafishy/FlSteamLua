import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/manifests/manifest_http_host.dart';
import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _steamId = '76561198000000001';
const _token = 'fixture-token+with/&?=reserved';
const _parameters = <String, Object?>{
  'appid': 230410,
  'requestedCapabilities': ['lua'],
};
const _session = <String, Object?>{'steamid': _steamId, 'token': _token};
const _callback = <String, Object?>{
  ..._session,
  'server': 'https://yun.liushuile.dpdns.org',
  'persona': 'Fixture persona',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String script;

  setUpAll(() async {
    if (Platform.environment['FLUTTER_QJS_NEXT_LIBRARY'] == null) {
      for (final mode in ['Release', 'Debug', 'Profile']) {
        final library = File(
          'build/windows/x64/runner/$mode/flutter_qjs_next_plugin.dll',
        );
        if (library.existsSync()) {
          DynamicLibrary.open(library.absolute.path);
          break;
        }
      }
    }
    script = await File(
      'assets/manifest_sources/liushuile.js',
    ).readAsString(encoding: utf8);
  });

  Future<({Map<Object?, Object?> result, List<http.Request> requests})> invoke({
    String function = 'download',
    Map<String, Object?> params = _parameters,
    Map<String, Object?> session = _session,
    Map<String, Object?> input = const {},
    http.Response Function(http.Request)? respond,
  }) async {
    final requests = <http.Request>[];
    final messages = <String>[];
    final client = MockClient((request) async {
      requests.add(request);
      return respond?.call(request) ?? http.Response('Unexpected request', 500);
    });
    try {
      final output =
          await const QuickJsManifestRunner(
            timeout: Duration(seconds: 10),
          ).invoke(
            script: script,
            function: function,
            params: params,
            environment: {'locale': 'en', 'session': session, 'input': input},
            request: ManifestHttpHost(client).request,
            log: messages.add,
          );
      expect(output, isA<Map<Object?, Object?>>());
      final result = output as Map<Object?, Object?>;
      final logs = messages.join('\n');
      for (final value in [_steamId, _token, Uri.encodeComponent(_token)]) {
        expect(
          logs,
          isNot(contains(value)),
          reason: 'Credentials in script logs',
        );
        for (final key in ['error', 'message']) {
          expect('${result[key]}', isNot(contains(value)));
        }
      }
      return (result: result, requests: requests);
    } finally {
      client.close();
    }
  }

  void expectRequest(http.Request request, String path) {
    expect(request.method, 'GET');
    expect(request.url.scheme, 'https');
    expect(request.url.host, 'yun.liushuile.dpdns.org');
    expect(request.url.path, path);
    expect(request.url.queryParameters['steamid'], _steamId);
    expect(request.url.queryParameters['token'], _token);
    expect(
      request.headers.keys.map((key) => key.toLowerCase()),
      isNot(contains('cookie')),
    );
  }

  http.Response jsonResponse(Map<String, Object?> value, [int status = 200]) =>
      http.Response(
        jsonEncode(value),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  for (final function in ['download', 'test']) {
    test(
      '$function rejects missing or malformed credentials without HTTP',
      () async {
        for (final session in <Map<String, Object?>>[
          {},
          {..._session, 'token': ''},
          {..._session, 'steamid': ''},
          {..._session, 'steamid': '7656119800000000'},
          {..._session, 'steamid': '765611980000000012'},
          {..._session, 'steamid': '7656119800000000x'},
        ]) {
          final output = await invoke(function: function, session: session);
          expect(output.requests, isEmpty);
          if (function == 'test') {
            expect(output.result['ok'], isFalse);
            expect(
              output.result['message'],
              isA<String>().having(
                (text) => text.isNotEmpty,
                'nonempty',
                isTrue,
              ),
            );
          } else {
            expect(
              output.result['error'],
              isA<String>().having(
                (text) => text.isNotEmpty,
                'nonempty',
                isTrue,
              ),
            );
          }
        }
      },
    );
  }

  test('downloads Lua with query credentials and preserves its text', () async {
    const content =
        '-- fixture 中文\r\naddappid(230410)\r\naddappid(230411, 1, "depot-key")\r\n';
    final output = await invoke(
      respond: (_) => http.Response(
        content,
        200,
        headers: {'content-type': 'text/plain; charset=utf-8'},
      ),
    );
    expect(output.requests, hasLength(1));
    expectRequest(output.requests.single, '/api/lua/230410');
    expect(output.result['error'], isNull);
    expect(output.result['filename'], '230410.lua');
    expect(output.result['encoding'], 'text');
    expect(output.result['capability'], 'lua');
    expect(output.result['content'], content);
  });

  for (final failure in [
    (
      status: 401,
      body: '{"error":"login_required"}',
      type: 'application/json',
      kind: 'invalid_key',
    ),
    (
      status: 403,
      body: '{"error":"permission_denied"}',
      type: 'application/json',
      kind: 'permission_denied',
    ),
    (
      status: 403,
      body: '{"error":"region_restricted"}',
      type: 'application/json',
      kind: 'permission_denied',
    ),
    (
      status: 403,
      body: '<!doctype html><html>Challenge</html>',
      type: 'text/html',
      kind: 'network',
    ),
    (
      status: 404,
      body: '{"error":"not_found"}',
      type: 'application/json',
      kind: 'not_found',
    ),
    (
      status: 429,
      body: '{"error":"too_many_requests"}',
      type: 'application/json',
      kind: 'quota',
    ),
    (
      status: 500,
      body: 'Internal server error',
      type: 'text/plain',
      kind: 'network',
    ),
    (
      status: 503,
      body: '<html>Unavailable</html>',
      type: 'text/html',
      kind: 'network',
    ),
  ]) {
    test(
      'download classifies HTTP ${failure.status} ${failure.kind} ${failure.body}',
      () async {
        final output = await invoke(
          respond: (_) => http.Response(
            failure.body,
            failure.status,
            headers: {'content-type': failure.type},
          ),
        );
        expect(output.requests, hasLength(1));
        expect(
          output.result['error'],
          isA<String>().having((text) => text.isNotEmpty, 'nonempty', isTrue),
        );
        expect(output.result['errorKind'], failure.kind);
        expect(output.result['statusCode'], failure.status);
        expect(output.result.containsKey('content'), isFalse);
        expect(output.result.containsKey('session'), failure.status == 401);
        if (failure.status == 401) expect(output.result['session'], isNull);
      },
    );
  }

  for (final invalid in [
    (
      label: 'HTML',
      body: '<html><body>addappid(230410)</body></html>',
      type: 'text/html',
    ),
    (
      label: 'JSON',
      body: '{"lua":"addappid(230410)"}',
      type: 'application/json',
    ),
    (label: 'empty text', body: '', type: 'text/plain'),
    (label: 'whitespace', body: ' \r\n\t', type: 'text/plain'),
    (
      label: 'text without addappid',
      body: '-- unavailable\nreturn {}',
      type: 'text/plain',
    ),
  ]) {
    test('download rejects HTTP 200 ${invalid.label}', () async {
      final output = await invoke(
        respond: (_) => http.Response(
          invalid.body,
          200,
          headers: {'content-type': invalid.type},
        ),
      );
      expect(output.result['error'], isA<String>());
      expect(output.result['errorKind'], 'invalid_response');
      expect(output.result.containsKey('content'), isFalse);
    });
  }

  test(
    'connection test only queries the authenticated revision endpoint',
    () async {
      final output = await invoke(
        function: 'test',
        respond: (_) => jsonResponse({'ok': true, 'rev': 7, 'count': 2}),
      );
      expect(output.requests, hasLength(1));
      expectRequest(output.requests.single, '/api/me/rev');
      expect(output.result['ok'], isTrue);
      expect(
        output.result['message'],
        isA<String>().having((text) => text.isNotEmpty, 'nonempty', isTrue),
      );
    },
  );

  for (final value in <Map<String, Object?>>[
    {'ok': false, 'rev': 7, 'count': 2},
    {'ok': true, 'count': 2},
    {'ok': true, 'rev': 7},
  ]) {
    test(
      'connection test rejects an incomplete revision response $value',
      () async {
        final output = await invoke(
          function: 'test',
          respond: (_) => jsonResponse(value),
        );
        expect(output.requests, hasLength(1));
        expectRequest(output.requests.single, '/api/me/rev');
        expect(output.result['ok'], isFalse);
        expect(output.result['message'], isA<String>());
        expect(output.result['errorKind'], 'invalid_response');
      },
    );
  }

  test('connection test rejects a non-JSON success page', () async {
    final output = await invoke(
      function: 'test',
      respond: (_) => http.Response(
        '<html>Sign in</html>',
        200,
        headers: {'content-type': 'text/html'},
      ),
    );
    expect(output.requests, hasLength(1));
    expectRequest(output.requests.single, '/api/me/rev');
    expect(output.result['ok'], isFalse);
    expect(output.result['message'], isA<String>());
    expect(output.result['errorKind'], 'invalid_response');
  });

  test('local authorization status never requests the network', () async {
    for (final session in [<String, Object?>{}, _session]) {
      final output = await invoke(
        function: 'authorization',
        session: session,
        input: {'refresh': false},
      );
      expect(output.requests, isEmpty);
      expect(output.result, {'authorized': session.isNotEmpty});
      expect(output.result.containsKey('expiresAt'), isFalse);
    }
  });

  test(
    'refresh publishes the browser callback protocol without credentials',
    () async {
      final output = await invoke(
        function: 'authorization',
        session: {},
        input: {'refresh': true},
      );
      expect(output.requests, isEmpty);
      expect(output.result['authorized'], isFalse);
      expect(
        output.result['link'],
        'https://yun.liushuile.dpdns.org/auth/steam?next=%2F',
      );
      expect(output.result['description'], contains('browser'));
      expect(output.result['browser'], {
        'port': 8801,
        'origin': 'https://yun.liushuile.dpdns.org',
        'callbackPath': '/bind',
        'probes': {
          '/ping': {'ok': true},
          '/health': {
            'ok': true,
            'bind': {'bound': false},
          },
        },
      });
      expect(output.result.containsKey('session'), isFalse);
      expect(output.result.containsKey('expiresAt'), isFalse);
    },
  );

  test(
    'valid browser callback verifies credentials before saving the session',
    () async {
      final output = await invoke(
        function: 'authorize',
        session: {},
        input: {'callback': _callback},
        respond: (_) => jsonResponse({'ok': true, 'rev': 5, 'count': 1}),
      );
      expect(output.requests, hasLength(1));
      expectRequest(output.requests.single, '/api/me/rev');
      expect(output.result, {'authorized': true, 'session': _session});
      expect(output.result.containsKey('expiresAt'), isFalse);
    },
  );

  test(
    'callback rejects foreign servers and malformed credentials before HTTP',
    () async {
      for (final callback in <Object?>[
        null,
        'not-an-object',
        [],
        {..._callback, 'server': 'https://other.example.test'},
        {..._callback, 'server': 'https://yun.liushuile.dpdns.org/'},
        {..._callback, 'steamid': 76561198000000001},
        {..._callback, 'steamid': '7656119800000000'},
        {..._callback, 'steamid': '7656119800000000x'},
        {..._callback, 'token': ''},
        {..._callback, 'token': '   '},
        {..._callback, 'token': 123},
      ]) {
        final output = await invoke(
          function: 'authorize',
          session: {},
          input: {'callback': callback},
        );
        expect(output.requests, isEmpty);
        expect(output.result['authorized'], isFalse);
        expect(output.result['error'], isA<String>());
        expect(output.result.containsKey('session'), isFalse);
      }
    },
  );

  test(
    'rejected or malformed revision verification never authorizes the callback',
    () async {
      for (final response in [
        jsonResponse({'error': 'login_required'}, 401),
        jsonResponse({'error': 'permission_denied'}, 403),
        jsonResponse({'ok': false, 'rev': 1, 'count': 1}),
        jsonResponse({'ok': true, 'rev': -1, 'count': 1}),
        jsonResponse({'ok': true, 'rev': 1, 'count': '1'}),
      ]) {
        final output = await invoke(
          function: 'authorize',
          session: {},
          input: {'callback': _callback},
          respond: (_) => response,
        );
        expect(output.requests, hasLength(1));
        expect(output.result['authorized'], isFalse);
        expect(output.result['error'], isA<String>());
        expect(
          output.result.containsKey('session'),
          response.statusCode == 401,
        );
        expect(output.result['session'], isNull);
      }
    },
  );

  test(
    'connection test clears a 401 session but preserves it on a 403',
    () async {
      for (final status in [401, 403]) {
        final output = await invoke(
          function: 'test',
          respond: (_) => jsonResponse({'error': 'denied'}, status),
        );
        expect(output.result['ok'], isFalse);
        expect(
          output.result['errorKind'],
          status == 401 ? 'invalid_key' : 'permission_denied',
        );
        expect(output.result.containsKey('session'), status == 401);
        if (status == 401) expect(output.result['session'], isNull);
      }
    },
  );

  test('old parameter credentials cannot authorize or download', () async {
    final output = await invoke(
      params: {..._parameters, ..._session},
      session: {},
    );
    expect(output.requests, isEmpty);
    expect(output.result['errorKind'], 'missing_key');
  });
}
