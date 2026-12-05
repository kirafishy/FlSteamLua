import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/manifests/manifest_http_host.dart';
import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _appid = 480;
const _params = <String, Object?>{
  'appid': _appid,
  'requestedCapabilities': ['lua'],
};
const _syntheticKey =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const _lua =
    '-- synthetic fixture\r\naddappid(480)\r\naddappid(481,0,"$_syntheticKey")\r\nsetManifestid(481,"18446744073709551615")\r\n';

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
      'assets/manifest_sources/steamtoolsapp.js',
    ).readAsString(encoding: utf8);
  });

  http.Response jsonResponse(Object value, [int status = 200]) => http.Response(
    jsonEncode(value),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  Map<String, Object?> metadata({String appid = '480', bool found = true}) => {
    'code': 0,
    'data': {
      'appId': appid,
      'manifestFound': found,
      'luaUrl': 'https://steamtoolsapp.com/api/files/$appid/lua',
      'branch': 'public',
    },
  };

  Future<({Map<Object?, Object?> result, List<http.Request> requests})> invoke({
    String function = 'download',
    Map<String, Object?> params = _params,
    required http.Response Function(http.Request) respond,
  }) async {
    final requests = <http.Request>[];
    final logs = <String>[];
    final client = MockClient((request) async {
      requests.add(request);
      expect(request.method, 'GET');
      expect(request.url.origin, 'https://steamtoolsapp.com');
      expect(
        request.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('authorization')),
      );
      return respond(request);
    });
    try {
      final result =
          await const QuickJsManifestRunner(
                timeout: Duration(seconds: 10),
              ).invoke(
                script: script,
                function: function,
                params: params,
                environment: const {'locale': 'en'},
                request: ManifestHttpHost(client).request,
                log: logs.add,
              )
              as Map<Object?, Object?>;
      expect(logs.join('\n'), isNot(contains(_syntheticKey)));
      expect(
        '${result['error']} ${result['message']}',
        isNot(contains(_syntheticKey)),
      );
      return (result: result, requests: requests);
    } finally {
      client.close();
    }
  }

  test(
    'download verifies indexed metadata and returns exact Lua content',
    () async {
      final output = await invoke(
        respond: (request) {
          if (request.url.path == '/api/generate') {
            expect(request.url.queryParameters, {'appId': '480'});
            return jsonResponse(metadata());
          }
          expect(request.url.path, '/api/files/480/lua');
          return http.Response(
            _lua,
            200,
            headers: {'content-type': 'text/plain; charset=utf-8'},
          );
        },
      );
      expect(output.requests, hasLength(2));
      expect(output.result, {
        'filename': '480.lua',
        'content': _lua,
        'encoding': 'text',
        'capability': 'lua',
        'contentType': 'text/plain; charset=utf-8',
      });
    },
  );

  test('generic templates are not returned as indexed Lua', () async {
    final output = await invoke(
      respond: (_) => jsonResponse(metadata(found: false)),
    );
    expect(output.requests, hasLength(1));
    expect(output.result['errorKind'], 'not_found');
    expect(output.result.containsKey('content'), isFalse);
  });

  test('invalid AppIDs are rejected without a request', () async {
    for (final value in [null, 0, -1, 1.5, '4294967296', '../440']) {
      final output = await invoke(
        params: {'appid': value},
        respond: (_) => throw StateError('Unexpected request'),
      );
      expect(output.requests, isEmpty);
      expect(output.result['errorKind'], 'invalid_response');
    }
  });

  test(
    'metadata must be JSON with the requested AppID and indexed status',
    () async {
      final malformed = <http.Response>[
        jsonResponse(metadata(appid: '999')),
        jsonResponse({
          'code': 0,
          'data': {'appId': '480'},
        }),
        jsonResponse({'code': 5, 'data': metadata()['data']}),
        jsonResponse([]),
        http.Response(
          '<html>blocked</html>',
          200,
          headers: {'content-type': 'text/html'},
        ),
        http.Response(
          '{broken',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ];
      for (final response in malformed) {
        final output = await invoke(respond: (_) => response);
        expect(output.requests, hasLength(1));
        expect(output.result['errorKind'], 'invalid_response');
        expect(output.result.containsKey('content'), isFalse);
      }
    },
  );

  test('download rejects HTML, empty data, comments and another app', () async {
    for (final content in [
      '',
      '<html>addappid(480)</html>',
      '{"lua":"addappid(480)"}',
      '-- addappid(480)\n',
      '--[[\naddappid(480)\n]]',
      'addappid(999)\naddappid(480)\n',
    ]) {
      final output = await invoke(
        respond: (request) => request.url.path == '/api/generate'
            ? jsonResponse(metadata())
            : http.Response(
                content,
                200,
                headers: {'content-type': 'text/plain'},
              ),
      );
      expect(output.requests, hasLength(2));
      expect(output.result['errorKind'], 'invalid_response');
      expect(output.result.containsKey('content'), isFalse);
    }
  });

  test(
    'HTTP failures classify access checks, quotas and missing files',
    () async {
      for (final stage in ['metadata', 'lua']) {
        for (final entry in <(int, String, String)>[
          (400, 'application/json', 'invalid_response'),
          (404, 'application/json', 'not_found'),
          (429, 'application/json', 'quota'),
          (403, 'text/html', 'network'),
          (403, 'application/json', 'permission_denied'),
          (503, 'text/html', 'network'),
        ]) {
          final output = await invoke(
            respond: (request) =>
                stage == 'lua' && request.url.path == '/api/generate'
                ? jsonResponse(metadata())
                : http.Response(
                    entry.$2 == 'text/html'
                        ? '<html>Access check</html>'
                        : '{}',
                    entry.$1,
                    headers: {'content-type': entry.$2},
                  ),
          );
          expect(
            output.result['errorKind'],
            entry.$3,
            reason: '$stage ${entry.$1} ${entry.$2}',
          );
          expect(output.result['statusCode'], entry.$1);
          expect(output.result.containsKey('content'), isFalse);
          if (entry.$1 == 403 && entry.$2 == 'text/html') {
            expect(output.result['error'], contains('website access check'));
          }
        }
      }
    },
  );

  test(
    'source test probes public metadata without downloading a package',
    () async {
      final output = await invoke(
        function: 'test',
        params: const {},
        respond: (request) {
          expect(request.url.path, '/api/generate');
          expect(request.url.queryParameters, {'appId': '440'});
          return jsonResponse(metadata(appid: '440'));
        },
      );
      expect(output.requests, hasLength(1));
      expect(output.result['ok'], isTrue);
      expect(output.result.containsKey('content'), isFalse);
    },
  );
}
