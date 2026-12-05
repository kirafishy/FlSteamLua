import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/manifests/manifest_http_host.dart';
import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _key = 'opaque+fixture/key==';
const _session = <String, Object?>{'apikey': _key};
const _pins = <Map<String, Object?>>[
  {'depotId': 993091, 'manifestId': '2549887697121492489'},
  {'depotId': 993092, 'manifestId': '18446744073709551615'},
];
const _params = <String, Object?>{'appid': 993090, 'manifestPins': _pins};
const _notFound = <String, Object?>{
  'success': false,
  'error': 'Manifest not found',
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
      'assets/manifest_sources/manifesthub2.js',
    ).readAsString(encoding: utf8);
  });

  http.Response jsonResponse(Object value, [int status = 200]) => http.Response(
    jsonEncode(value),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response manifestResponse([
    List<int> bytes = const [0xd0, 0x17, 0x82, 0x71, 0],
  ]) => http.Response.bytes(
    bytes,
    200,
    headers: {'content-type': 'application/octet-stream'},
  );

  Future<({Map<Object?, Object?> result, List<http.Request> requests})> invoke({
    String function = 'download',
    Map<String, Object?> params = _params,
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
      for (final secret in [_key, Uri.encodeComponent(_key)]) {
        expect(messages.join('\n'), isNot(contains(secret)));
        expect(
          '${result['error']} ${result['message']}',
          isNot(contains(secret)),
        );
      }
      return (result: result, requests: requests);
    } finally {
      client.close();
    }
  }

  void expectManifestRequest(http.Request request, String depot, String gid) {
    expect(request.method, 'GET');
    expect(request.url.host, 'api.manifesthub2.filegear-sg.me');
    expect(request.url.path, '/manifest');
    expect(request.url.queryParameters, {
      'apikey': _key,
      'depotid': depot,
      'manifestid': gid,
    });
    expect(
      request.headers.keys.map((key) => key.toLowerCase()),
      isNot(contains('cookie')),
    );
  }

  test('authorization status is local and never invents an expiry', () async {
    for (final session in [<String, Object?>{}, _session]) {
      final output = await invoke(
        function: 'authorization',
        session: session,
        input: {'refresh': false},
      );
      expect(output.requests, isEmpty);
      expect(output.result, {'authorized': session.isNotEmpty});
    }
  });

  test(
    'authorization refresh describes API Key issuance without browser callbacks',
    () async {
      final output = await invoke(
        function: 'authorization',
        session: {},
        input: {'refresh': true},
      );
      expect(output.requests, isEmpty);
      expect(output.result['link'], 'https://manifesthub2.filegear-sg.me');
      expect(output.result['description'], contains('24 hours from issuance'));
      expect(output.result['inputType'], 'apiKey');
      expect(output.result['authorized'], isFalse);
      expect(output.result.containsKey('browser'), isFalse);
      expect(output.result.containsKey('expiresAt'), isFalse);
    },
  );

  test(
    'only the documented authenticated missing-manifest response authorizes an opaque key',
    () async {
      final output = await invoke(
        function: 'authorize',
        session: {},
        input: {'code': '  $_key\n'},
        respond: (_) => jsonResponse(_notFound, 404),
      );
      expect(output.requests, hasLength(1));
      expectManifestRequest(output.requests.single, '1', '1');
      expect(output.result, {'authorized': true, 'session': _session});
    },
  );

  test(
    'refresh verifies a saved key and retains the input form after expiry',
    () async {
      for (final expired in [false, true]) {
        final output = await invoke(
          function: 'authorization',
          input: {'refresh': true},
          respond: (_) => expired
              ? jsonResponse({
                  'success': false,
                  'error': 'API key has expired',
                }, 403)
              : jsonResponse(_notFound, 404),
        );
        expect(output.requests, hasLength(1));
        expectManifestRequest(output.requests.single, '1', '1');
        expect(output.result['authorized'], !expired);
        expect(output.result['inputType'], 'apiKey');
        expect(output.result['link'], 'https://manifesthub2.filegear-sg.me');
        expect(output.result.containsKey('session'), expired);
        expect(output.result['session'], isNull);
        expect(output.result.containsKey('expiresAt'), isFalse);
      }
    },
  );

  test(
    'unrelated 404 and successful HTML cannot masquerade as valid authorization',
    () async {
      for (final response in [
        http.Response(
          '<html>Not found</html>',
          404,
          headers: {'content-type': 'text/html'},
        ),
        jsonResponse({'success': true, 'error': 'Manifest not found'}, 404),
        jsonResponse({'success': false, 'error': 'App not found'}, 404),
        jsonResponse({'error': 'Manifest not found'}, 404),
        jsonResponse(_notFound, 400),
        jsonResponse(_notFound),
        http.Response(
          jsonEncode(_notFound),
          404,
          headers: {'content-type': 'text/plain'},
        ),
        http.Response(
          '<html>Complete verification</html>',
          200,
          headers: {'content-type': 'text/html'},
        ),
      ]) {
        final output = await invoke(
          function: 'authorize',
          input: {'code': _key},
          respond: (_) => response,
        );
        expect(output.result['authorized'], isFalse);
        expect(output.result['errorKind'], 'invalid_response');
        expect(output.result.containsKey('session'), isFalse);
      }
    },
  );

  test('missing session or empty submitted key makes no requests', () async {
    for (final function in ['download', 'test', 'authorize']) {
      final output = await invoke(
        function: function,
        session: {},
        input: {'code': '  '},
      );
      expect(output.requests, isEmpty);
      expect(output.result['errorKind'], 'missing_key');
    }
  });

  test(
    'downloads both exact manifest IDs without a metadata lookup or app ZIP guess',
    () async {
      final output = await invoke(respond: (_) => manifestResponse());
      expect(output.requests, hasLength(2));
      expectManifestRequest(
        output.requests[0],
        '993091',
        '2549887697121492489',
      );
      expectManifestRequest(
        output.requests[1],
        '993092',
        '18446744073709551615',
      );
      final artifacts = output.result['artifacts'] as List;
      expect(
        artifacts.map((item) => (item as Map<Object?, Object?>)['filename']),
        [
          '993091_2549887697121492489.manifest',
          '993092_18446744073709551615.manifest',
        ],
      );
      for (final artifact in artifacts.cast<Map<Object?, Object?>>()) {
        expect(artifact['encoding'], 'base64');
        expect(artifact['capability'], 'manifestFiles');
        expect(base64Decode(artifact['content'] as String), [
          0xd0,
          0x17,
          0x82,
          0x71,
          0,
        ]);
      }
    },
  );

  test('a direct runtime depot request selects one target', () async {
    final output = await invoke(
      params: {..._params, 'depotid': 440, 'gid': '9007199254740993'},
      respond: (_) => manifestResponse(),
    );
    expect(output.requests, hasLength(1));
    expectManifestRequest(output.requests.single, '440', '9007199254740993');
    expect(
      ((output.result['artifacts'] as List).single
          as Map<Object?, Object?>)['filename'],
      '440_9007199254740993.manifest',
    );
  });

  test(
    'missing pins load public SteamCMD depots and preserve all platform IDs',
    () async {
      final output = await invoke(
        params: {'appid': 993090},
        respond: (request) {
          if (request.url.host == 'api.steamcmd.net') {
            expect(request.url.path, '/v1/info/993090');
            expect(request.url.hasQuery, isFalse);
            return jsonResponse({
              'status': 'success',
              'data': {
                '993090': {
                  'depots': {
                    '993091': {
                      'config': {'oslist': 'windows'},
                      'manifests': {
                        'public': {'gid': '2549887697121492489'},
                      },
                    },
                    '993092': {
                      'config': {'oslist': 'linux'},
                      'manifests': {
                        'public': {'gid': '18446744073709551615'},
                      },
                    },
                    '228989': {
                      'depotfromapp': '228980',
                      'manifests': {
                        'public': {'gid': '15'},
                      },
                    },
                    '993093': {
                      'manifests': {
                        'private': {'gid': '16'},
                      },
                    },
                    'branches': {
                      'public': {'buildid': '123'},
                    },
                  },
                },
              },
            });
          }
          return manifestResponse();
        },
      );
      expect(output.requests, hasLength(3));
      expectManifestRequest(
        output.requests[1],
        '993091',
        '2549887697121492489',
      );
      expectManifestRequest(
        output.requests[2],
        '993092',
        '18446744073709551615',
      );
      expect(output.result['artifacts'], hasLength(2));
    },
  );

  test(
    'metadata failures or no public depots never call the download endpoint',
    () async {
      for (final fixture in [
        (
          response: jsonResponse({
            'status': 'error',
            'data': <String, Object?>{},
          }),
          kind: 'invalid_response',
        ),
        (
          response: jsonResponse({
            'status': 'success',
            'data': {
              '993090': {'depots': <String, Object?>{}},
            },
          }),
          kind: 'not_found',
        ),
        (
          response: jsonResponse({
            'status': 'success',
            'data': {'993090': <String, Object?>{}},
          }),
          kind: 'invalid_response',
        ),
        (
          response: jsonResponse({
            'status': 'success',
            'data': {
              '993090': {
                'depots': {
                  '993091': {
                    'manifests': {
                      'public': {'gid': 9007199254740993},
                    },
                  },
                },
              },
            },
          }),
          kind: 'invalid_response',
        ),
        (
          response: jsonResponse({
            'status': 'success',
            'data': {
              '993090': {
                'depots': {
                  '993091': {
                    'manifests': {
                      'public': {'gid': '18446744073709551616'},
                    },
                  },
                },
              },
            },
          }),
          kind: 'invalid_response',
        ),
        (
          response: jsonResponse({'error': 'Unavailable'}, 503),
          kind: 'network',
        ),
      ]) {
        final output = await invoke(
          params: {'appid': 993090, 'manifestPins': []},
          respond: (_) => fixture.response,
        );
        expect(output.requests, hasLength(1));
        expect(output.requests.single.url.host, 'api.steamcmd.net');
        expect(output.result['errorKind'], fixture.kind);
        expect(output.result.containsKey('artifacts'), isFalse);
      }
    },
  );

  test(
    'verified invalid or expired keys revoke sessions even for base64 downloads',
    () async {
      for (final function in ['download', 'test', 'authorize']) {
        for (final fixture in [
          (status: 401, message: 'Invalid API key'),
          (status: 403, message: 'API key has expired'),
        ]) {
          final output = await invoke(
            function: function,
            input: {'code': _key},
            respond: (_) => jsonResponse({
              'success': false,
              'error': fixture.message,
            }, fixture.status),
          );
          expect(output.requests, hasLength(1));
          expect(output.result['errorKind'], 'invalid_key');
          expect(output.result.containsKey('session'), isTrue);
          expect(output.result['session'], isNull);
          expect(output.result.containsKey('artifacts'), isFalse);
        }
      }
    },
  );

  test(
    'Cloudflare HTML and other access denials do not revoke the stored key',
    () async {
      for (final fixture in [
        (
          response: http.Response(
            '<html>Challenge</html>',
            403,
            headers: {'content-type': 'text/html'},
          ),
          kind: 'network',
        ),
        (
          response: jsonResponse({
            'success': false,
            'error': 'Access denied',
          }, 403),
          kind: 'permission_denied',
        ),
        (
          response: jsonResponse({
            'success': false,
            'error': 'Rate limited',
          }, 429),
          kind: 'quota',
        ),
        (response: jsonResponse(_notFound, 404), kind: 'not_found'),
      ]) {
        final output = await invoke(respond: (_) => fixture.response);
        expect(output.result['errorKind'], fixture.kind);
        expect(output.result.containsKey('session'), isFalse);
        expect(output.result.containsKey('artifacts'), isFalse);
      }
    },
  );

  test('downloads reject empty, JSON, and HTML success responses', () async {
    for (final response in [
      manifestResponse([]),
      jsonResponse({'success': true, 'data': _key}),
      http.Response(
        '<html>$_key</html>',
        200,
        headers: {'content-type': 'text/html'},
      ),
      http.Response(
        '<html>$_key</html>',
        200,
        headers: {'content-type': 'application/octet-stream'},
      ),
    ]) {
      final output = await invoke(respond: (_) => response);
      expect(output.requests, hasLength(1));
      expect(output.result['errorKind'], 'invalid_response');
      expect(output.result.containsKey('artifacts'), isFalse);
    }
  });

  test('connection test accepts the documented probe response', () async {
    final output = await invoke(
      function: 'test',
      respond: (_) => jsonResponse(_notFound, 404),
    );
    expectManifestRequest(output.requests.single, '1', '1');
    expect(output.result['ok'], isTrue);
    expect(output.result['message'], isA<String>());
  });
}
