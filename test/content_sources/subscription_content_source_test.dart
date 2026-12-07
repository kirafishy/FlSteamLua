import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/content_sources/adapters/subscription_content_source.dart';
import 'package:fl_steam_lua/features/key_cache/key_cache_service.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _UnprotectProbe {
  _UnprotectProbe(this.log);
  final File log;

  String call(String value) {
    log.writeAsStringSync('read\n', mode: FileMode.append);
    return value;
  }
}

void main() {
  late Directory directory;
  late AppPaths paths;
  late SettingsStore settings;
  late KeyCacheService service;
  late SubscriptionContentSourceAdapter adapter;
  late File cacheFile;
  late File reads;
  final metadataTokens = <String?>[];
  var downloads = 0;

  const source = KeyCacheSubscription(
    id: 'fixture',
    name: 'Fixture source',
    depotKeysUrl: 'https://fixtures.invalid/depotkeys.json',
    tokenKeysUrl: 'https://fixtures.invalid/appaccesstokens.json',
  );

  String key(String character) => List.filled(64, character).join();

  Future<void> writeCache(String character, String token) async {
    await cacheFile.parent.create(recursive: true);
    await cacheFile.writeAsString(
      jsonEncode({
        'depotKeys': {'11': key(character)},
        'appTokens': {'10': token},
      }),
    );
  }

  Future<int> decryptions() async =>
      await reads.exists() ? (await reads.readAsLines()).length : 0;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('subscription-fetch-');
    paths = AppPaths(directory.path);
    settings = SettingsStore(paths);
    reads = File(paths.file('decryptions.log'));
    cacheFile = File(
      paths.file('cache/key-subscriptions/fixture/keys.json.dpapi'),
    );
    metadataTokens.clear();
    downloads = 0;
    service = KeyCacheService(
      paths: paths,
      settings: settings,
      protect: (value) => value,
      unprotect: _UnprotectProbe(reads).call,
      metadataLoader: (appId, token) async {
        metadataTokens.add(token);
        return SteamAppInfo.fromData(appId, {
          'common': {'name': 'Fixture game'},
          'depots': {'11': <String, Object?>{}},
        });
      },
      httpClient: MockClient((request) async {
        downloads++;
        return http.Response(
          request.url.path.endsWith('depotkeys.json')
              ? jsonEncode({'11': key('b')})
              : jsonEncode({'10': '111'}),
          200,
        );
      }),
    );
    adapter = SubscriptionContentSourceAdapter(service);
    await service.upsert(source);
  });

  tearDown(() async {
    service.dispose();
    settings.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'one fetch shares its table and the next fetch reads a new snapshot',
    () async {
      await writeCache('b', '111');
      final first = await adapter.fetch(source.id, 10);
      expect(await decryptions(), 1);
      expect(utf8.decode(first.artifacts.single.bytes), contains(key('b')));
      expect(
        utf8.decode(first.artifacts.single.bytes),
        contains('addtoken(10, "111")'),
      );

      await writeCache('c', '222');
      final second = await adapter.fetch(source.id, 10);
      expect(await decryptions(), 2);
      expect(utf8.decode(second.artifacts.single.bytes), contains(key('c')));
      expect(
        utf8.decode(second.artifacts.single.bytes),
        contains('addtoken(10, "222")'),
      );
      expect(metadataTokens, ['111', '222']);
      expect(downloads, 0);
    },
  );

  test(
    'offline fetch decrypts once and uses only persisted metadata',
    () async {
      await writeCache('b', '111');
      final metadata = File(
        paths.file('cache/key-subscriptions/fixture/apps/10.json'),
      );
      await metadata.parent.create(recursive: true);
      await metadata.writeAsString(
        jsonEncode({
          'common': {'name': 'Offline fixture'},
          'depots': {'11': <String, Object?>{}},
        }),
      );

      final payload = await adapter.fetch(
        source.id,
        10,
        refreshMetadata: false,
      );
      expect(await decryptions(), 1);
      expect(utf8.decode(payload.artifacts.single.bytes), contains(key('b')));
      expect(metadataTokens, isEmpty);
      expect(downloads, 0);
    },
  );

  test(
    'an uncached fetch reads the downloaded snapshot before both steps',
    () async {
      final payload = await adapter.fetch(source.id, 10);
      expect(await decryptions(), 1);
      expect(metadataTokens, ['111']);
      expect(utf8.decode(payload.artifacts.single.bytes), contains(key('b')));
      expect(
        utf8.decode(payload.artifacts.single.bytes),
        contains('addtoken(10, "111")'),
      );
      expect(downloads, 2);
    },
  );
}
