import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/download_manager.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/network/network_preferences.dart';
import 'package:fl_steam_lua/features/network/network_proxy.dart';
import 'package:fl_steam_lua/features/store/store_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory root;
  late SettingsStore settings;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('fl-network-');
    settings = SettingsStore(AppPaths(root.path));
  });
  tearDown(() async {
    settings.dispose();
    await root.delete(recursive: true);
  });

  test('Gitee API, release and raw requests bypass GitHub mirrors', () async {
    await settings.set('githubMirror', 'ghfast.top');
    final requested = <Uri>[];
    final client = NetworkHttpClient(
      settings: settings,
      inner: MockClient((request) async {
        requested.add(request.url);
        return http.Response('direct', 200);
      }),
    );
    addTearDown(client.close);
    final urls = [
      'https://gitee.com/api/v5/repos/LoyDgIk/FlSteamLua/releases',
      'https://gitee.com/LoyDgIk/FlSteamLua/releases/download/v1/setup.exe',
      'https://gitee.com/LoyDgIk/steam-monitor/raw/main/pattern/file.toml',
    ].map(Uri.parse).toList();
    for (final url in urls) {
      await client.get(url);
    }
    expect(requested, urls);
  });

  test(
    'heybox is default and invalid stored options do not route requests',
    () async {
      final preferences = NetworkPreferences(
        settings,
        client: MockClient((request) async {
          fail('Direct cover selection must not look up metadata');
        }),
      );
      expect(preferences.coverSourceId, 'heybox');
      expect(preferences.mirrorHost, NetworkPreferences.smartMirrorId);
      await preferences.setCoverSource('direct');
      expect(
        await preferences.coverUrls(440, fallback: 'https://example.com/a.jpg'),
        ['https://example.com/a.jpg'],
      );
      await settings.set('githubMirror', 'unknown.example');
      expect(preferences.mirrorHost, 'direct');
      expect(
        () => preferences.setMirror('unknown.example'),
        throwsFormatException,
      );
      preferences.dispose();
    },
  );

  test('CDN template choice retains original image fallback', () async {
    final preferences = NetworkPreferences(settings);
    await preferences.setCoverSource('cloudflare');
    final urls = await preferences.coverUrls(
      440,
      fallback: 'https://example.com/cover.jpg',
    );
    expect(Uri.parse(urls.first).host, 'cdn.cloudflare.steamstatic.com');
    expect(urls.last, 'https://example.com/cover.jpg');
    preferences.dispose();
  });

  test('auto cover source is selectable', () async {
    final preferences = NetworkPreferences(
      settings,
      client: MockClient((_) async => http.Response('', 500)),
    );
    expect(preferences.coverSourceId, 'heybox');
    await preferences.setCoverSource('auto');
    expect(preferences.coverSourceId, 'auto');
    expect(
      NetworkPreferences.coverSources.map((source) => source.id),
      contains('auto'),
    );
    preferences.dispose();
  });

  test('fastly covers gain Dart-compatible Steam CDN fallbacks', () async {
    final preferences = NetworkPreferences(settings);
    await preferences.setCoverSource('direct');
    final urls = await preferences.coverUrls(
      440,
      fallback:
          'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/440/header.jpg',
    );
    expect(Uri.parse(urls.first).host, 'shared.fastly.steamstatic.com');
    expect(
      urls.map((url) => Uri.parse(url).host),
      containsAll([
        'shared.akamai.steamstatic.com',
        'cdn.akamai.steamstatic.com',
        'cdn.cloudflare.steamstatic.com',
      ]),
    );
    preferences.dispose();
  });

  test(
    'metadata sources parse provider response without guessing image URLs',
    () async {
      final client = MockClient((request) async {
        if (request.url.host == 'store.steampowered.com') {
          return http.Response(
            jsonEncode({
              '440': {
                'success': true,
                'data': {'header_image': 'https://cdn.example.com/store.jpg'},
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'status': 'ok',
            'result': {'image': 'https://cdn.example.com/heybox.jpg'},
          }),
          200,
        );
      });
      final preferences = NetworkPreferences(settings, client: client);
      await preferences.setCoverSource('store');
      expect(
        (await preferences.coverUrls(440)).first,
        'https://cdn.example.com/store.jpg',
      );
      await preferences.setCoverSource('heybox');
      expect(
        (await preferences.coverUrls(440)).first,
        'https://cdn.example.com/heybox.jpg',
      );
      preferences.dispose();
      client.close();
    },
  );

  test(
    'Heybox scraping gets localized names and images without calling Steam',
    () async {
      final requests = <Uri>[];
      var englishName = 'Dota 2';
      final client = MockClient((request) async {
        requests.add(request.url);
        expect(request.url.host, 'api.xiaoheihe.cn');
        expect(request.url.path, '/game/get_game_detail/');
        expect(request.url.queryParameters['steam_appid'], '570');
        expect(request.url.queryParameters, isNot(contains('appid')));
        expect(request.url.queryParameters['_time'], matches(r'^\d+$'));
        expect(
          request.url.queryParameters['nonce'],
          matches(r'^[A-F0-9]{32}$'),
        );
        expect(request.url.queryParameters['hkey'], matches(r'^[A-Z0-9]{7}$'));
        return http.Response(
          jsonEncode({
            'status': 'ok',
            'result': {
              'name': '刀塔2',
              'name_en': englishName,
              'image': 'https://cdn.example.com/dota.jpg',
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final store = StoreService(
        client: MockClient((_) async {
          fail('Heybox scraping must not call Steam');
        }),
      );
      final preferences = NetworkPreferences(settings, client: client);
      addTearDown(client.close);
      addTearDown(store.dispose);
      addTearDown(preferences.dispose);
      await settings.set('language', 'zh');
      expect(await preferences.scrapeGame(570, store: store), (
        name: '刀塔2',
        coverUrl: 'https://cdn.example.com/dota.jpg',
      ));
      await settings.set('language', 'en');
      expect((await preferences.scrapeGame(570, store: store)).name, 'Dota 2');
      englishName = '';
      expect((await preferences.scrapeGame(570, store: store)).name, '刀塔2');
      expect(requests, hasLength(3));
      expect(
        requests.map((uri) => uri.queryParameters['nonce']).toSet(),
        hasLength(3),
      );
    },
  );

  test(
    'image-only scraping gets names from Steam and keeps selected artwork',
    () async {
      final requested = <Uri>[];
      final client = MockClient((request) async {
        requested.add(request.url);
        expect(request.url.host, 'store.steampowered.com');
        return http.Response(
          jsonEncode({
            '440': {
              'success': true,
              'data': {
                'name': 'Team Fortress 2',
                'header_image': 'https://cdn.example.com/440.jpg',
              },
            },
          }),
          200,
        );
      });
      final store = StoreService(client: client);
      final preferences = NetworkPreferences(
        settings,
        client: MockClient((_) async {
          fail('Image-only providers have no metadata endpoint');
        }),
      );
      addTearDown(client.close);
      addTearDown(store.dispose);
      addTearDown(preferences.dispose);
      for (final source in NetworkPreferences.coverSources.where(
        (source) => !source.providesName || source.id == 'store',
      )) {
        await preferences.setCoverSource(source.id);
        final result = await preferences.scrapeGame(440, store: store);
        expect(result.name, 'Team Fortress 2');
        expect(
          result.coverUrl,
          source.template?.replaceAll('{id}', '440') ??
              'https://cdn.example.com/440.jpg',
        );
      }
      expect(requested, hasLength(6));
    },
  );

  test(
    'a selected Heybox failure does not silently fetch Steam metadata',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'status': 'ok',
            'result': {'image': 'https://cdn.example.com/440.jpg'},
          }),
          200,
        ),
      );
      final store = StoreService(
        client: MockClient((_) async {
          fail('A missing Heybox name must not trigger a hidden Steam request');
        }),
      );
      final preferences = NetworkPreferences(settings, client: client);
      addTearDown(client.close);
      addTearDown(store.dispose);
      addTearDown(preferences.dispose);
      await expectLater(
        preferences.scrapeGame(440, store: store),
        throwsFormatException,
      );
    },
  );

  test(
    'Heybox business failure at HTTP 200 is reported without using its result',
    () async {
      await settings.set('language', 'en');
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'status': 'failed',
            'msg': 'Missing request signature',
            'result': {
              'name': 'Must not be used',
              'image': 'https://cdn.example.com/a.jpg',
            },
          }),
          200,
        ),
      );
      final store = StoreService(
        client: MockClient((_) async {
          fail('The selected provider must not change on an error');
        }),
      );
      final preferences = NetworkPreferences(settings, client: client);
      addTearDown(client.close);
      addTearDown(store.dispose);
      addTearDown(preferences.dispose);
      await expectLater(
        preferences.scrapeGame(701160, store: store),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'provider error',
            contains('Missing request signature'),
          ),
        ),
      );
    },
  );

  test(
    'explicit mirror applies to a public release asset and falls back direct',
    () async {
      await settings.set('githubMirror', 'ghfast.top');
      final requests = <Uri>[];
      final client = NetworkHttpClient(
        settings: settings,
        inner: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            request.url.host == 'ghfast.top' ? 'unavailable' : 'asset',
            request.url.host == 'ghfast.top' ? 502 : 200,
          );
        }),
      );
      final url = Uri.parse(
        'https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      expect((await client.get(url)).body, 'asset');
      expect(requests.map((url) => url.host), ['ghfast.top', 'github.com']);
      expect(
        requests.first.path,
        '/https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      client.close();
    },
  );

  test(
    'authorization cookies queries API endpoints and private headers stay direct',
    () async {
      final seen = <Uri>[];
      final client = NetworkHttpClient(
        settings: settings,
        inner: MockClient((request) async {
          seen.add(request.url);
          return http.Response('ok', 200);
        }),
      );
      final asset = Uri.parse(
        'https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      for (final mode in [NetworkPreferences.smartMirrorId, 'ghfast.top']) {
        await settings.set('githubMirror', mode);
        seen.clear();
        await client.get(asset, headers: {'Authorization': 'Bearer secret'});
        await client.get(asset, headers: {'Cookie': 'session=secret'});
        await client.get(asset, headers: {'X-Api-Key': 'secret'});
        await client.get(asset.replace(query: 'token=secret'));
        await client.get(
          Uri.parse('https://api.github.com/repos/owner/repo/releases'),
        );
        await client.post(asset);
        expect(seen, hasLength(6));
        expect(
          seen.every(
            (url) => {'github.com', 'api.github.com'}.contains(url.host),
          ),
          isTrue,
        );
      }
      client.close();
    },
  );

  test(
    'raw public download keeps abort trigger across mirror transport',
    () async {
      await settings.set('githubMirror', 'gh-proxy.org');
      final abort = Completer<void>();
      final client = NetworkHttpClient(
        settings: settings,
        inner: _InspectClient((request) async {
          expect(request.url.host, 'gh-proxy.org');
          expect(request, isA<http.Abortable>());
          expect((request as http.Abortable).abortTrigger, same(abort.future));
          await request.finalize().drain<void>();
          return http.StreamedResponse(
            Stream.value(utf8.encode('public data')),
            200,
          );
        }),
      );
      final response = await client.send(
        http.AbortableRequest(
          'GET',
          Uri.parse(
            'https://raw.githubusercontent.com/owner/repo/main/file.lua',
          ),
          abortTrigger: abort.future,
        ),
      );
      expect(await response.stream.bytesToString(), 'public data');
      client.close();
    },
  );

  test(
    'custom GitHub mirror supports a base path and falls back direct',
    () async {
      final preferences = NetworkPreferences(settings);
      await preferences.setMirror(
        NetworkPreferences.customMirrorId,
        custom: 'https://mirror.example.com/proxy/',
      );
      expect(preferences.mirrorSelection, NetworkPreferences.customMirrorId);
      expect(preferences.customMirror, 'https://mirror.example.com/proxy');
      expect(
        () => preferences.setMirror(
          NetworkPreferences.customMirrorId,
          custom: 'http://insecure.example.com',
        ),
        throwsFormatException,
      );

      final requests = <Uri>[];
      final client = NetworkHttpClient(
        settings: settings,
        inner: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            request.url.host == 'mirror.example.com' ? 'unavailable' : 'asset',
            request.url.host == 'mirror.example.com' ? 502 : 200,
          );
        }),
      );
      final url = Uri.parse(
        'https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      expect((await client.get(url)).body, 'asset');
      expect(requests.map((uri) => uri.host), [
        'mirror.example.com',
        'github.com',
      ]);
      expect(
        requests.first.path,
        '/proxy/https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      client.close();
      preferences.dispose();
    },
  );

  test(
    'smart downloads probe again and skip unavailable or HTML sources',
    () async {
      var directAvailable = false;
      final seen = <Uri>[];
      final client = NetworkHttpClient(
        settings: settings,
        inner: MockClient((request) async {
          seen.add(request.url);
          if (request.url.path.endsWith('/LICENSE')) {
            expect(request.headers['Range'], 'bytes=0-127');
            return switch (request.url.host) {
              'raw.githubusercontent.com' when directAvailable => http.Response(
                'GNU GENERAL PUBLIC LICENSE',
                206,
              ),
              'gh-proxy.com' => http.Response(
                '<html>Mirror unavailable</html>',
                200,
              ),
              'ghfast.top' => http.Response('GNU GENERAL PUBLIC LICENSE', 206),
              _ => http.Response('Unavailable', 503),
            };
          }
          return http.Response('asset', 200);
        }),
      );
      addTearDown(client.close);
      final url = Uri.parse(
        'https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      expect((await client.get(url)).body, 'asset');
      expect(seen.map((uri) => uri.host), [
        'raw.githubusercontent.com',
        'gh-proxy.com',
        'ghfast.top',
        'ghfast.top',
      ]);
      directAvailable = true;
      seen.clear();
      expect((await client.get(url)).body, 'asset');
      expect(seen.map((uri) => uri.host), [
        'raw.githubusercontent.com',
        'github.com',
      ]);
      expect(NetworkPreferences.mirrorSelectionFor(settings), 'auto');
    },
  );

  test(
    'smart mode includes a valid custom base and retains direct fallback',
    () async {
      await settings.set('githubMirrorCustom', 'https://mirror.example/proxy/');
      var customAvailable = true;
      final seen = <Uri>[];
      final client = NetworkHttpClient(
        settings: settings,
        inner: MockClient((request) async {
          seen.add(request.url);
          if (request.url.path.endsWith('/LICENSE')) {
            return http.Response(
              customAvailable && request.url.host == 'mirror.example'
                  ? 'GNU GENERAL PUBLIC LICENSE'
                  : 'Unavailable',
              customAvailable && request.url.host == 'mirror.example'
                  ? 200
                  : 503,
            );
          }
          return http.Response('asset', 200);
        }),
      );
      addTearDown(client.close);
      final url = Uri.parse(
        'https://raw.githubusercontent.com/owner/repo/main/file.lua',
      );
      await client.get(url);
      expect(seen.last.toString(), 'https://mirror.example/proxy/$url');
      expect(seen.where((uri) => uri.path.endsWith('/LICENSE')), hasLength(5));
      customAvailable = false;
      seen.clear();
      expect((await client.get(url)).body, 'asset');
      expect(seen.where((uri) => uri.path.endsWith('/LICENSE')), hasLength(5));
      expect(seen.last, url);
    },
  );

  test(
    'explicit direct skips smart probes and keeps the original URL',
    () async {
      await settings.set('githubMirror', 'direct');
      final seen = <Uri>[];
      final client = NetworkHttpClient(
        settings: settings,
        inner: MockClient((request) async {
          seen.add(request.url);
          return http.Response('asset', 200);
        }),
      );
      addTearDown(client.close);
      final url = Uri.parse(
        'https://github.com/owner/repo/releases/download/v1/asset.zip',
      );
      await client.get(url);
      expect(seen, [url]);
    },
  );

  test(
    'smart download cancellation aborts probing without trying another node',
    () async {
      final abort = Completer<void>();
      final started = Completer<void>();
      var requests = 0;
      final client = NetworkHttpClient(
        settings: settings,
        inner: _InspectClient((request) async {
          requests++;
          await request.finalize().drain<void>();
          started.complete();
          await (request as http.Abortable).abortTrigger;
          throw http.RequestAbortedException(request.url);
        }),
      );
      addTearDown(client.close);
      final result = client.send(
        http.AbortableRequest(
          'GET',
          Uri.parse(
            'https://raw.githubusercontent.com/owner/repo/main/file.lua',
          ),
          abortTrigger: abort.future,
        ),
      );
      final rejected = expectLater(
        result,
        throwsA(isA<http.RequestAbortedException>()),
      );
      await started.future;
      abort.complete();
      await rejected;
      expect(requests, 1);
    },
  );

  test(
    'streamed download probes once regardless of the number of chunks',
    () async {
      var probes = 0;
      var downloads = 0;
      final client = NetworkHttpClient(
        settings: settings,
        inner: _InspectClient((request) async {
          await request.finalize().drain<void>();
          if (request.url.path.endsWith('/LICENSE')) {
            probes++;
            return http.StreamedResponse(
              Stream.value(utf8.encode('GNU GENERAL PUBLIC LICENSE')),
              206,
            );
          }
          downloads++;
          return http.StreamedResponse(
            Stream.fromIterable([
              [1, 2],
              [3],
              [4, 5],
            ]),
            200,
          );
        }),
      );
      addTearDown(client.close);
      final manager = DownloadManager(client);
      final url = Uri.parse(
        'https://raw.githubusercontent.com/owner/repo/main/file.lua',
      );
      expect(await manager.bytes(url), [1, 2, 3, 4, 5]);
      expect(probes, 1);
      expect(downloads, 1);
      expect(await manager.bytes(url), [1, 2, 3, 4, 5]);
      expect(probes, 2);
      expect(downloads, 2);
    },
  );

  test('Dart proxy modes resolve system manual and direct routes', () async {
    final uri = Uri.parse('https://example.com/file');
    expect(
      DartProxySettings.findProxyFor(
        settings,
        uri,
        systemResolver: (_) => 'PROXY 127.0.0.1:7890',
      ),
      'PROXY 127.0.0.1:7890',
    );

    await DartProxySettings.setManualProxy(settings, '127.0.0.1:7891');
    await DartProxySettings.setMode(settings, DartProxyMode.manual);
    expect(DartProxySettings.manualProxyFor(settings), contains(':7891'));
    expect(
      DartProxySettings.findProxyFor(settings, uri),
      'PROXY 127.0.0.1:7891',
    );

    await DartProxySettings.setMode(settings, DartProxyMode.direct);
    expect(
      DartProxySettings.findProxyFor(
        settings,
        uri,
        systemResolver: (_) => 'PROXY ignored.example:8080',
      ),
      'DIRECT',
    );
  });

  test('manual Dart proxy rejects unsupported or unsafe URLs', () {
    expect(DartProxySettings.normalizeManualProxy('127.0.0.1:7890'), isNotNull);
    expect(
      DartProxySettings.normalizeManualProxy('https://proxy.example:443'),
      'https://proxy.example',
    );
    expect(
      DartProxySettings.normalizeManualProxy('socks5://127.0.0.1:7890'),
      isNull,
    );
    expect(
      DartProxySettings.normalizeManualProxy('http://user:pass@127.0.0.1:7890'),
      isNull,
    );
    expect(
      DartProxySettings.normalizeManualProxy('http://127.0.0.1:7890/path'),
      isNull,
    );
  });

  test(
    'latency tests report HTTP failure and never change selected options',
    () async {
      final preferences = NetworkPreferences(
        settings,
        client: MockClient((request) async {
          return http.Response(
            request.url.host == 'raw.githubusercontent.com'
                ? 'GNU GENERAL PUBLIC LICENSE'
                : 'unavailable',
            request.url.host == 'raw.githubusercontent.com' ? 200 : 503,
          );
        }),
      );
      final results = await preferences.testMirrors();
      expect(results.first.succeeded, isTrue);
      expect(results.skip(1).every((result) => !result.succeeded), isTrue);
      expect(preferences.mirrorHost, NetworkPreferences.smartMirrorId);
      preferences.dispose();
    },
  );
}

class _InspectClient extends http.BaseClient {
  _InspectClient(this.handle);
  final Future<http.StreamedResponse> Function(http.BaseRequest) handle;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handle(request);
}
