import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:fl_steam_lua/features/content_sources/content_resolver.dart';
import 'package:fl_steam_lua/features/content_sources/content_source_registry.dart';
import 'package:fl_steam_lua/features/manifests/manifest_script_runner.dart';
import 'package:flutter_test/flutter_test.dart';

// resolvePayload does not perform registry access. Fail if that ever changes.
class _UnusedRegistry implements ContentSourceRegistry {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected registry access: ${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String script;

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
    script = await File(
      'assets/manifest_sources/trionine.js',
    ).readAsString(encoding: utf8);
  });

  Future<({Map<Object?, Object?> output, List<String> requests})>
  downloadFixture(List<String> capabilities) async {
    const appId = 1091500;
    const lua = 'addappid(1091500)\nsetManifestid(1091501,"123",0)\n';
    final requests = <String>[];
    final output =
        await const QuickJsManifestRunner().invoke(
              script: script,
              function: 'download',
              params: {
                'appid': appId,
                'requestedCapabilities': capabilities,
                'manifestPins': [
                  {'depotId': 1091501, 'manifestId': '123'},
                  {'depotId': 1091502, 'manifestId': '456'},
                ],
              },
              environment: const {'locale': 'en'},
              request: (request) async {
                expect(request['method'], 'GET');
                final url = request['url'] as String;
                requests.add(url);
                if (url ==
                    'https://manifesthub.trionine.com/data/lua-map.json') {
                  return {
                    'ok': true,
                    'status': 200,
                    'contentType': 'application/json',
                    'text': jsonEncode({
                      'f': ['synthetic'],
                      'a': {'$appId': 0},
                    }),
                  };
                }
                if (url ==
                    'https://raw.githubusercontent.com/bsinwhg/ManifestHubLua/main/luas/synthetic/$appId.lua') {
                  return {
                    'ok': true,
                    'status': 200,
                    'contentType': 'text/plain',
                    'text': lua,
                  };
                }
                expect(
                  url,
                  anyOf(
                    'https://raw.githubusercontent.com/qwe213312/k25FCdfEOoEJ42S6/main/1091501_123.manifest',
                    'https://raw.githubusercontent.com/qwe213312/k25FCdfEOoEJ42S6/main/1091502_456.manifest',
                  ),
                );
                return {
                  'ok': false,
                  'status': 404,
                  'contentType': 'text/plain',
                  'base64': base64Encode(utf8.encode('404: Not Found')),
                };
              },
              log: (_) {},
            )
            as Map<Object?, Object?>;
    return (output: output, requests: requests);
  }

  test(
    'Trionine Lua-only import reaches the resolver without requesting manifest files',
    () async {
      const appId = 1091500;
      final downloaded = await downloadFixture(['lua']);
      expect(downloaded.requests, hasLength(2));
      expect(
        downloaded.requests.any((url) => url.endsWith('.manifest')),
        isFalse,
      );
      final returned = downloaded.output['artifacts'] as List;
      expect(returned, hasLength(1));
      expect((returned.single as Map<Object?, Object?>)['capability'], 'lua');
      final payload = ContentSourcePayload(
        artifacts: [
          for (final item in returned)
            ContentArtifact(
              filename: (item as Map<Object?, Object?>)['filename'] as String,
              bytes: utf8.encode(item['content'] as String),
              capability: ContentCapability.lua,
              sourceId: 'script:trionine',
            ),
        ],
      );
      final bundle = ContentResolver(_UnusedRegistry()).resolvePayload(
        appId,
        payload,
        requestedCapabilities: {ContentCapability.lua},
      );
      expect(bundle.appId, appId);
      expect(bundle.lua, isNotNull);
      expect(bundle.manifestFiles, isEmpty);
    },
  );

  test(
    'explicit Trionine manifest import reports missing files before the resolver',
    () async {
      final downloaded = await downloadFixture(['lua', 'manifestFiles']);
      expect(downloaded.requests, hasLength(4));
      expect(downloaded.output['errorKind'], 'not_found');
      expect(downloaded.output['error'], contains('manifest'));
      expect(downloaded.output.containsKey('artifacts'), isFalse);
    },
  );
}
