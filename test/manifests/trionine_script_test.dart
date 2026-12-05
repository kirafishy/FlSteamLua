import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String source;
  const indexUrl = 'https://manifesthub.trionine.com/data/lua-map.json';
  const luaUrl =
      'https://raw.githubusercontent.com/bsinwhg/ManifestHubLua/main/luas/synthetic/480.lua';
  const manifestBase =
      'https://raw.githubusercontent.com/qwe213312/k25FCdfEOoEJ42S6/main/';
  const lua = 'addappid(480)\n-- synthetic content only\n';
  const gid = '18446744073709551615';
  final binary = base64Encode([0xd0, 0x17, 0xf6, 0x71, 0, 1, 2, 3]);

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
      'assets/manifest_sources/trionine.js',
    ).readAsString(encoding: utf8);
  });

  Map<String, Object?> reply({
    int status = 200,
    String type = 'text/plain',
    String text = '',
    String? base64,
  }) => {
    'status': status,
    'ok': status >= 200 && status < 300,
    'contentType': type,
    'text': text,
    'base64': ?base64,
  };

  Map<String, Object?> index([Object? data]) => reply(
    type: 'application/json',
    text: jsonEncode(
      data ??
          {
            'f': ['synthetic'],
            'a': {'480': 0},
          },
    ),
  );
  Map<String, Object?> manifest() =>
      reply(type: 'application/octet-stream', base64: binary);

  Future<Map<Object?, Object?>> invoke({
    String function = 'download',
    Map<String, Object?> params = const {},
    required ManifestRequestHandler request,
  }) async =>
      await const QuickJsManifestRunner().invoke(
            script: source,
            function: function,
            params: {'appid': 480, ...params},
            environment: const {'locale': 'en'},
            request: request,
            log: (_) {},
          )
          as Map<Object?, Object?>;

  test(
    'Lua-only download follows the index without querying SteamCMD',
    () async {
      final urls = <String>[];
      final result = await invoke(
        params: {
          'requestedCapabilities': ['lua'],
        },
        request: (request) async {
          expect(request['method'], 'GET');
          final url = request['url'] as String;
          urls.add(url);
          if (url == indexUrl) return index();
          expect(url, luaUrl);
          return reply(text: lua);
        },
      );
      expect(urls, [indexUrl, luaUrl]);
      expect(result['artifacts'], [
        {
          'filename': '480.lua',
          'content': lua,
          'encoding': 'text',
          'capability': 'lua',
          'contentType': 'text/plain; charset=utf-8',
        },
      ]);
    },
  );

  test(
    'both capabilities stay separate and manifest versions remain precise',
    () async {
      final urls = <String>[];
      final result = await invoke(
        params: {
          'requestedCapabilities': ['lua', 'manifestFiles'],
          'depotid': 481,
          'gid': gid,
        },
        request: (request) async {
          final url = request['url'] as String;
          urls.add(url);
          if (url == indexUrl) return index();
          if (url == luaUrl) return reply(text: lua);
          expect(url, '${manifestBase}481_$gid.manifest');
          expect(
            (request['options'] as Map<Object?, Object?>)['responseType'],
            'base64',
          );
          return manifest();
        },
      );
      expect(urls, [indexUrl, luaUrl, '${manifestBase}481_$gid.manifest']);
      final artifacts = result['artifacts'] as List;
      expect(
        artifacts.map((item) => (item as Map<Object?, Object?>)['capability']),
        ['lua', 'manifestFiles'],
      );
      expect(artifacts.last, {
        'filename': '481_$gid.manifest',
        'content': binary,
        'encoding': 'base64',
        'capability': 'manifestFiles',
        'contentType': 'application/octet-stream',
      });
    },
  );

  test(
    'manifest-only pins skip Lua and public metadata, deduplicate and skip 404',
    () async {
      final urls = <String>[];
      final result = await invoke(
        params: {
          'requestedCapabilities': ['manifestFiles'],
          'manifestPins': [
            {'depotId': 481, 'manifestId': gid},
            {'depotId': 482, 'manifestId': '9007199254740993'},
            {'depotId': 482, 'manifestId': '9007199254740993'},
          ],
        },
        request: (request) async {
          final url = request['url'] as String;
          urls.add(url);
          if (url == '${manifestBase}481_$gid.manifest') {
            return reply(status: 404);
          }
          expect(url, '${manifestBase}482_9007199254740993.manifest');
          return manifest();
        },
      );
      expect(urls, [
        '${manifestBase}481_$gid.manifest',
        '${manifestBase}482_9007199254740993.manifest',
      ]);
      final artifacts = result['artifacts'] as List;
      expect(artifacts, hasLength(1));
      expect(
        (artifacts.single as Map<Object?, Object?>)['filename'],
        '482_9007199254740993.manifest',
      );
    },
  );

  test(
    'manifest targets fall back to the public branch and omit shared depots',
    () async {
      final urls = <String>[];
      final result = await invoke(
        params: {
          'requestedCapabilities': ['manifestFiles'],
        },
        request: (request) async {
          final url = request['url'] as String;
          urls.add(url);
          if (url == 'https://api.steamcmd.net/v1/info/480') {
            return reply(
              type: 'application/json',
              text: jsonEncode({
                'status': 'success',
                'data': {
                  '480': {
                    'depots': {
                      '481': {
                        'manifests': {
                          'public': {'gid': gid},
                        },
                      },
                      '482': {
                        'depotfromapp': '570',
                        'manifests': {
                          'public': {'gid': '123'},
                        },
                      },
                      'branches': {
                        'public': {'buildid': '1'},
                      },
                    },
                  },
                },
              }),
            );
          }
          expect(url, '${manifestBase}481_$gid.manifest');
          return manifest();
        },
      );
      expect(urls, [
        'https://api.steamcmd.net/v1/info/480',
        '${manifestBase}481_$gid.manifest',
      ]);
      expect((result['artifacts'] as List), hasLength(1));
    },
  );

  test(
    'missing Lua can still return a manifest, but all missing returns not_found',
    () async {
      for (final hasManifest in [true, false]) {
        final urls = <String>[];
        final result = await invoke(
          params: {'depotid': 481, 'gid': gid},
          request: (request) async {
            final url = request['url'] as String;
            urls.add(url);
            if (url == indexUrl) return index();
            if (url == luaUrl) return reply(status: 404);
            expect(url, '${manifestBase}481_$gid.manifest');
            return hasManifest ? manifest() : reply(status: 404);
          },
        );
        expect(urls, [indexUrl, luaUrl, '${manifestBase}481_$gid.manifest']);
        if (hasManifest) {
          expect(
            ((result['artifacts'] as List).single
                as Map<Object?, Object?>)['capability'],
            'manifestFiles',
          );
        } else {
          expect(result['errorKind'], 'not_found');
          expect(result.containsKey('artifacts'), isFalse);
        }
      }
    },
  );

  test(
    'index shape, folder traversal, HTML and foreign AppID are rejected',
    () async {
      for (final data in [
        {'f': <Object?>[], 'a': <Object?>[]},
        {
          'f': ['../outside'],
          'a': {'480': 0},
        },
        {
          'f': ['https://evil.invalid'],
          'a': {'480': 0},
        },
        {
          'f': ['synthetic'],
          'a': {'480': 10},
        },
        {
          'f': ['synthetic'],
          'a': {'480': '0'},
        },
      ]) {
        var requests = 0;
        final result = await invoke(
          params: {
            'requestedCapabilities': ['lua'],
          },
          request: (request) async {
            requests++;
            expect(request['url'], indexUrl);
            return index(data);
          },
        );
        expect(requests, 1);
        expect(result['errorKind'], 'invalid_response');
      }
      for (final invalid in [
        reply(type: 'text/html', text: '<html>addappid(480)</html>'),
        reply(text: 'addappid(570)'),
        reply(text: '-- addappid(480)\n'),
        reply(text: '--[[\naddappid(480)\n]]\n'),
        reply(text: '--[==[\naddappid(480)\n]==]\n'),
        reply(text: 'addappid(480)\naddtoken(480,"shiki~synthetic")'),
      ]) {
        final result = await invoke(
          params: {
            'requestedCapabilities': ['lua'],
          },
          request: (request) async =>
              request['url'] == indexUrl ? index() : invalid,
        );
        expect(result['errorKind'], 'invalid_response');
      }
      final invalidIndex = await invoke(
        params: {
          'requestedCapabilities': ['lua'],
        },
        request: (_) async =>
            reply(type: 'text/html', text: '<html>Access check</html>'),
      );
      expect(invalidIndex['errorKind'], 'invalid_response');
    },
  );

  test(
    'explicit combined capabilities do not silently accept Lua when every manifest is missing',
    () async {
      final result = await invoke(
        params: {
          'requestedCapabilities': ['lua', 'manifestFiles'],
          'depotid': 481,
          'gid': gid,
        },
        request: (request) async {
          if (request['url'] == indexUrl) return index();
          if (request['url'] == luaUrl) return reply(text: lua);
          expect(request['url'], '${manifestBase}481_$gid.manifest');
          return reply(status: 404);
        },
      );
      expect(result['errorKind'], 'not_found');
      expect(result['error'], allOf(isA<String>(), contains('manifest')));
      expect(result.containsKey('artifacts'), isFalse);
    },
  );

  test(
    'manifest-only request with no public targets reports a readable missing-manifest error',
    () async {
      var requests = 0;
      final result = await invoke(
        params: {
          'requestedCapabilities': ['manifestFiles'],
        },
        request: (request) async {
          requests++;
          expect(request['url'], 'https://api.steamcmd.net/v1/info/480');
          return reply(
            type: 'application/json',
            text: jsonEncode({
              'status': 'success',
              'data': {
                '480': {'depots': <String, Object?>{}},
              },
            }),
          );
        },
      );
      expect(requests, 1);
      expect(result['errorKind'], 'not_found');
      expect(result['error'], allOf(isA<String>(), contains('manifest')));
      expect(result.containsKey('artifacts'), isFalse);
    },
  );

  test(
    'unspecified capabilities may return available Lua without manifest files',
    () async {
      final result = await invoke(
        params: {'depotid': 481, 'gid': gid},
        request: (request) async {
          if (request['url'] == indexUrl) return index();
          if (request['url'] == luaUrl) return reply(text: lua);
          expect(request['url'], '${manifestBase}481_$gid.manifest');
          return reply(status: 404);
        },
      );
      final artifacts = result['artifacts'] as List;
      expect(artifacts, hasLength(1));
      expect((artifacts.single as Map<Object?, Object?>)['capability'], 'lua');
    },
  );

  test(
    'numeric or overflowing uint64 manifest IDs fail before download',
    () async {
      for (final invalid in [
        9007199254740993,
        '18446744073709551616',
        '0',
        '-1',
      ]) {
        final result = await invoke(
          params: {
            'requestedCapabilities': ['manifestFiles'],
            'depotid': 481,
            'gid': invalid,
          },
          request: (_) async =>
              throw StateError('Invalid manifest target must not use HTTP'),
        );
        expect(result['errorKind'], 'invalid_input');
        expect(result.containsKey('artifacts'), isFalse);
      }
    },
  );

  test(
    'Lua validation ignores commented IDs and retains comments in output',
    () async {
      const content =
          '--[=[\naddappid(570)\n]=]\r\n-- addappid(730)\r\naddappid(480)\r\n';
      final result = await invoke(
        params: {
          'requestedCapabilities': ['lua'],
        },
        request: (request) async =>
            request['url'] == indexUrl ? index() : reply(text: content),
      );
      final artifact =
          (result['artifacts'] as List).single as Map<Object?, Object?>;
      expect(artifact['content'], content);
      expect(artifact['capability'], 'lua');
    },
  );

  test(
    'manifest HTML and rate limits never return partial artifacts',
    () async {
      for (final invalid in [
        reply(
          type: 'application/octet-stream',
          base64: base64Encode(utf8.encode('<html>blocked</html>')),
        ),
        reply(type: 'text/html', base64: binary),
        reply(base64: ''),
      ]) {
        final result = await invoke(
          params: {
            'requestedCapabilities': ['manifestFiles'],
            'depotid': 481,
            'gid': gid,
          },
          request: (_) async => invalid,
        );
        expect(result['errorKind'], 'invalid_response');
      }
      final limited = await invoke(
        params: {'depotid': 481, 'gid': gid},
        request: (request) async {
          if (request['url'] == indexUrl) return index();
          if (request['url'] == luaUrl) return reply(text: lua);
          return reply(status: 429, text: 'private server details');
        },
      );
      expect(limited['errorKind'], 'quota');
      expect(limited['statusCode'], 429);
      expect(limited.containsKey('artifacts'), isFalse);
      expect(limited['error'], isNot(contains('private server details')));
    },
  );

  test('connection test validates only the Lua index', () async {
    final result = await invoke(
      function: 'test',
      request: (request) async {
        expect(request['url'], indexUrl);
        return index();
      },
    );
    expect(result['ok'], isTrue);
  });
}
