import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/manifests/manifest_models.dart';
import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';

// Public verification configuration captured on 2026-11-28. Its signature and
// encrypted link were independently verified with Node/OpenSSL. No user ticket
// or device secret is included.
const _publicConfig = <String, dynamic>{
  'success': true,
  'share_link':
      'shiki~6lQzOVl2scw_zh-VClyB_AygsKXLBX-1XNg4FszekXVHXSz8JgEY7hpjzY_iwoUgth5uUoCPxzOLH0dvD4rk-5S12a8hQ8HaaJu_9AXVSV4SplDmNpBJ',
  'published_at': '2026-11-27T16:00:08.681457+00:00',
  'server_time': '2026-11-28T10:26:22.551154+00:00',
  'sig':
      'isIX4MrjEgOdr60QgtE0Gqlw8y5JyF0BAesoyyiSvPle2W92TeszuHYk/WKx68az26y2wPqQ7t9vYryh/tfuDg==',
};
const _publicLink =
    'https://key.steamofl.com/q/50da94aaa844098cb7c759aa533d17e7';

// Independent Node/OpenSSL ChaCha20-Poly1305 vector containing plain Lua.
const _luaEnvelope =
    'S1NMNQMAAQIDBAUGBwgJCguk6Dk2ibDFpp7UbKmCmrSQms3pXzbHoS18OgeSuw3+VjV6e9xP85DV8WzzIPZCBury';
const _luaDownloadUrl =
    'https://downloads.example.test/release%20one/993090.ks?fixture=1';
const _luaContent = 'addappid(993090)\n-- fixture only\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String source;
  final now = DateTime.parse(
    _publicConfig['server_time']! as String,
  ).millisecondsSinceEpoch;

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
      'assets/manifest_sources/keysteam.js',
    ).readAsString(encoding: utf8);
  });

  Future<Object?> invoke({
    required String function,
    String append = '',
    Map<String, Object?> params = const {},
    Map<String, Object?> input = const {},
    Map<String, Object?> session = const {},
    ManifestRequestHandler? request,
  }) => const QuickJsManifestRunner().invoke(
    script: '$source\n$append',
    function: function,
    params: params,
    environment: {
      'locale': 'en',
      'now': now,
      'input': input,
      'session': session,
    },
    request:
        request ??
        (_) async {
          fail('This test must not make an HTTP request');
        },
    log: (_) {},
  );

  test(
    'authorization status without refresh never requests the network',
    () async {
      expect(
        await invoke(function: 'authorization', input: {'refresh': false}),
        {'authorized': false, 'expiresAt': null},
      );
    },
  );

  test(
    'authorization refresh verifies and decodes the public config',
    () async {
      final requests = <String>[];
      final result =
          await invoke(
                function: 'authorization',
                input: {'refresh': true},
                request: (request) async {
                  expect(request['method'], 'GET');
                  expect(
                    request['url'],
                    'https://key.steamofl.com/api/verification',
                  );
                  requests.add(request['url'] as String);
                  return {'ok': true, 'status': 200, 'data': _publicConfig};
                },
              )
              as Map;

      expect(requests, hasLength(1));
      expect(result.containsKey('error'), isFalse);
      expect(result['authorized'], isFalse);
      expect(result['link'], _publicLink);
      expect(result['publishedAt'], _publicConfig['published_at']);
      final session = result['session'] as Map;
      expect(session['machineId'], matches(r'^[0-9a-f]{32}$'));
      expect(session['publishedAt'], _publicConfig['published_at']);
      expect(session.containsKey('ticket'), isFalse);
    },
  );

  test('authorization rejects a changed signed configuration', () async {
    final result =
        await invoke(
              function: 'authorization',
              input: {'refresh': true},
              request: (_) async => {
                'ok': true,
                'status': 200,
                'data': {..._publicConfig, 'success': false},
              },
            )
            as Map;
    expect(result['errorKind'], 'invalid_response');
    expect(result['error'], contains('signature'));
    expect(result.containsKey('session'), isFalse);
  });

  test(
    'download without authorization returns an error without HTTP',
    () async {
      final result =
          await invoke(function: 'download', params: {'appid': 993090}) as Map;
      expect(result['errorKind'], 'missing_key');
      expect(result.containsKey('content'), isFalse);
    },
  );

  test(
    'source code encoding matches the fixed independent cipher vector',
    () async {
      final result = await invoke(
        function: 'test',
        append: '''
        test = async function(ctx) {
          ctx.crypto.randomHex = async function(count) {
            if (count !== 12) throw new Error('Unexpected nonce length');
            return '000102030405060708090a0b';
          };
          return await ksEncodeCode(ctx, 'TEST-CODE-NOT-A-REAL-AUTH-CODE');
        };
      ''',
      );
      expect(
        result,
        'shiki~AAECAwQFBgcICQoLuV5IGMU2X4nljazQqu0bQn-lDaVjlW7Iwk99ma59pnDsOVI_w1jS7w_keDHbiQ',
      );
    },
  );

  test('KSL5 binary fixture crosses the real HMAC and AEAD bridge', () async {
    final fixture =
        jsonDecode(
              await File(
                'test/content_sources/fixtures/keysteam_content_vector.json',
              ).readAsString(encoding: utf8),
            )
            as Map<String, dynamic>;
    final result = await invoke(
      function: 'test',
      params: {
        'url': fixture['downloadUrl'],
        'envelope': fixture['envelopeBase64'],
      },
      append: r'''
        test = async function(ctx) {
          var packed = ksBytes(ctx.params.envelope);
          var binding = ctx.params.url.split('?')[0].split('/')
            .filter(function(part) { return part.length > 0; }).slice(-2).join('/');
          var key = await ctx.crypto.hmacSha256({
            keyHex: KS_CONTENT_ROOT, data: 'KSL5-CONTENT\u0000' + binding,
            encoding: 'utf8'
          });
          return await ctx.crypto.decryptChaCha20Poly1305({
            keyHex: key, nonceHex: ksHex(packed.subarray(5, 17)),
            dataBase64: ksBase64(packed.subarray(17)),
            aadBase64: ksBase64(ksUtf8('KSL5\u0003\u0000KSL5-AAD\u0000' + binding))
          });
        };
      ''',
    );
    expect(result, fixture['plaintextBase64']);
  });

  test('source KSL5 helper decrypts Lua with encoded URL segments', () async {
    final result = await invoke(
      function: 'test',
      params: {'url': _luaDownloadUrl, 'envelope': _luaEnvelope},
      append: '''
        test = async function(ctx) {
          return await ksContent(ctx, ksBytes(ctx.params.envelope), ctx.params.url);
        };
      ''',
    );
    expect(result, _luaContent);
  });

  test('source KSL5 helper rejects an altered authentication tag', () async {
    final bytes = base64Decode(_luaEnvelope);
    bytes[bytes.length - 1] ^= 1;
    await expectLater(
      invoke(
        function: 'test',
        params: {'url': _luaDownloadUrl, 'envelope': base64Encode(bytes)},
        append: '''
          test = async function(ctx) {
            return await ksContent(ctx, ksBytes(ctx.params.envelope), ctx.params.url);
          };
        ''',
      ),
      throwsA(isA<ManifestSourceException>()),
    );
  });
}
