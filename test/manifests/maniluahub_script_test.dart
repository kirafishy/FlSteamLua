import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String source;
  const home = 'https://maniluahub.com';
  const lua = 'addappid(480)\r\n-- synthetic fixture\r\n';

  setUpAll(() async {
    if (Platform.environment['FLUTTER_QJS_NEXT_LIBRARY'] == null) {
      for (final mode in ['Release', 'Debug', 'Profile']) {
        final file = File(
          'build/windows/x64/runner/$mode/flutter_qjs_next_plugin.dll',
        );
        if (file.existsSync()) {
          DynamicLibrary.open(file.absolute.path);
          break;
        }
      }
    }
    source = await File(
      'assets/manifest_sources/maniluahub.js',
    ).readAsString(encoding: utf8);
  });

  Map<String, Object?> response({
    int status = 200,
    String type = 'application/json',
    String? text,
  }) => {
    'status': status,
    'ok': status >= 200 && status < 300,
    'contentType': type,
    'text':
        text ??
        jsonEncode({
          'status': 'success',
          'appId': '480',
          'manifestStatus': 'VERIFIED',
        }),
  };

  Future<Map<Object?, Object?>> invoke({
    String function = 'download',
    Object? appid = 480,
    required ManifestRequestHandler request,
  }) async =>
      await const QuickJsManifestRunner().invoke(
            script: source,
            function: function,
            params: appid == null ? {} : {'appid': appid},
            environment: const {'locale': 'en'},
            request: request,
            log: (_) {},
          )
          as Map<Object?, Object?>;

  test(
    'verified metadata followed by raw Lua produces a Lua-only artifact',
    () async {
      final requests = <String>[];
      final result = await invoke(
        request: (request) async {
          expect(request['method'], 'GET');
          final url = request['url'] as String;
          requests.add(url);
          expect(
            (request['options'] as Map<Object?, Object?>)['responseType'],
            'text',
          );
          if (url == '$home/api/v1/manifest/480') return response();
          expect(url, '$home/api/files/480/lua');
          return response(type: 'text/plain; charset=utf-8', text: lua);
        },
      );
      expect(requests, [
        '$home/api/v1/manifest/480',
        '$home/api/files/480/lua',
      ]);
      expect(result, {
        'filename': '480.lua',
        'capability': 'lua',
        'content': lua,
        'encoding': 'text',
        'contentType': 'text/plain; charset=utf-8',
      });
    },
  );

  test(
    'INDEXED placeholder metadata never triggers a raw Lua request',
    () async {
      var count = 0;
      final result = await invoke(
        request: (request) async {
          count++;
          expect(request['url'], '$home/api/v1/manifest/480');
          return response(
            text: jsonEncode({
              'status': 'success',
              'appId': '480',
              'manifestStatus': 'INDEXED',
            }),
          );
        },
      );
      expect(count, 1);
      expect(result['errorKind'], 'not_found');
      expect(result.containsKey('content'), isFalse);
    },
  );

  test(
    'HTTP errors retain actionable status without response body leakage',
    () async {
      for (final (status, kind) in [
        (404, 'not_found'),
        (429, 'quota'),
        (403, 'permission_denied'),
        (503, 'network'),
      ]) {
        final result = await invoke(
          request: (_) async =>
              response(status: status, text: 'server-private-detail'),
        );
        expect(result['errorKind'], kind);
        expect(result['statusCode'], status);
        expect(result['error'], isNot(contains('server-private-detail')));
        expect(result.containsKey('content'), isFalse);
      }
    },
  );

  test(
    'metadata HTML, malformed JSON and mismatched app are rejected',
    () async {
      for (final invalid in [
        response(type: 'text/html', text: '<html>Access check</html>'),
        response(text: '{broken'),
        response(
          text: jsonEncode({
            'status': 'success',
            'appId': '570',
            'manifestStatus': 'VERIFIED',
          }),
        ),
      ]) {
        var count = 0;
        final result = await invoke(
          request: (_) async {
            count++;
            return invalid;
          },
        );
        expect(count, 1);
        expect(result['errorKind'], 'invalid_response');
        expect(result.containsKey('content'), isFalse);
      }
    },
  );

  test('Lua download rejects HTML, empty text and another AppID', () async {
    for (final invalid in [
      response(type: 'text/html', text: '<html>addappid(480)</html>'),
      response(type: 'text/plain', text: ''),
      response(type: 'text/plain', text: 'addappid(570)'),
      response(type: 'text/plain', text: '-- addappid(480)\n'),
      response(type: 'text/plain', text: '--[[\naddappid(480)\n]]\n'),
      response(type: 'text/plain', text: '--[==[\naddappid(480)\n]==]\n'),
    ]) {
      final result = await invoke(
        request: (request) async =>
            request['url'] == '$home/api/v1/manifest/480'
            ? response()
            : invalid,
      );
      expect(result['errorKind'], 'invalid_response');
      expect(result.containsKey('content'), isFalse);
    }
  });

  test(
    'Lua validation ignores commented IDs and preserves the original text',
    () async {
      const content =
          '--[=[\naddappid(570)\n]=]\r\n-- addappid(730)\r\naddappid(480)\r\n';
      final result = await invoke(
        request: (request) async =>
            request['url'] == '$home/api/v1/manifest/480'
            ? response()
            : response(type: 'text/plain; charset=utf-8', text: content),
      );
      expect(result['content'], content);
      expect(result['capability'], 'lua');
    },
  );

  test(
    'invalid AppID is rejected without network and test uses a public probe',
    () async {
      for (final appid in ['../480', 0, 4294967296]) {
        final result = await invoke(
          appid: appid,
          request: (_) async => throw StateError('No network allowed'),
        );
        expect(result['errorKind'], 'invalid_input');
      }
      final result = await invoke(
        function: 'test',
        appid: null,
        request: (request) async {
          expect(request['url'], '$home/api/v1/manifest/480');
          return response();
        },
      );
      expect(result['ok'], isTrue);
    },
  );
}
