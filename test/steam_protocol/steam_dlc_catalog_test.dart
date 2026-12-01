import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/key_cache/key_cache_service.dart';
import 'package:fl_steam_lua/features/steam_protocol/app_info.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_dlc_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _publishedDepot() => {
  'manifests': {
    'public': {'gid': '1234567890123456789'},
  },
};

void main() {
  late Directory directory;
  late SettingsStore settings;
  late KeyCacheService cache;
  late SteamDlcCatalogService catalogs;
  late Map<int, Map<String, dynamic>> data;
  late List<int> requests;
  Future<void> Function(int)? onRequest;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('steam-dlc-catalog-');
    final paths = AppPaths(directory.path);
    settings = SettingsStore(paths);
    requests = [];
    onRequest = null;
    data = {
      100: {
        'common': {'name': 'Base', 'type': 'Game'},
        'extended': {'listofdlc': '200,201,202,203,204'},
        'depots': {
          '101': {'name': 'Base files', ..._publishedDepot()},
          '2101': {'dlcappid': '200', ..._publishedDepot()},
          // An externally hosted DLC depot must not disappear just because
          // SteamAppInfo.depots excludes depotfromapp records.
          '2401': {'dlcappid': '204', 'depotfromapp': '900'},
        },
      },
      200: {
        'common': {
          'name': 'Independent DLC',
          'type': 'DLC',
          'name_localized': {'schinese': '独立扩展'},
        },
        'extended': {'dlcforappid': '100'},
        'depots': {'2202': _publishedDepot()},
      },
      201: {
        'common': {'name': 'Included DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '100'},
        'depots': <String, dynamic>{},
      },
      202: {
        'common': {'name': 'Shared DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '100'},
        'depots': {
          '101': {'depotfromapp': '100'},
        },
      },
      204: {
        'common': {'name': 'Shared external DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '100'},
        'depots': {
          '2401': {'depotfromapp': '900'},
        },
      },
    };
    cache = KeyCacheService(
      paths: paths,
      settings: settings,
      metadataLoader: (id, token) async {
        expect(token, isNull);
        requests.add(id);
        await onRequest?.call(id);
        final value = data[id];
        if (value == null) throw const FormatException('Missing AppInfo');
        return SteamAppInfo.fromData(id, value);
      },
    );
    catalogs = SteamDlcCatalogService(keyCache: cache);
  });

  tearDown(() async {
    cache.dispose();
    settings.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'Norse Lands unused depot does not require a separate depot key',
    () async {
      data[701160] = {
        'common': {'name': 'Kingdom Two Crowns', 'type': 'Game'},
        'extended': {'listofdlc': '1708680,988810'},
        'depots': {
          '701161': {
            'manifests': {
              'public': {'gid': '4399975711930414095'},
            },
          },
          '1708680': {'dlcappid': '1708680'},
          '988810': {
            'dlcappid': '988810',
            'manifests': {
              'public': {'gid': '9153904362077354978'},
            },
          },
        },
      };
      for (final id in [1708680, 988810]) {
        data[id] = {
          'common': {'name': 'DLC $id', 'type': 'DLC'},
          'extended': {'dlcforappid': '701160'},
        };
      }
      final resolved = await catalogs.resolve(await catalogs.load(701160));

      expect(resolved.dlcs[1708680]!.depotKind, DlcDepotKind.shared);
      expect(resolved.dlcs[1708680]!.depotIds, isEmpty);
      expect(resolved.dlcs[1708680]!.unusedDepotIds, {1708680});
      expect(resolved.dlcs[988810]!.depotKind, DlcDepotKind.separate);
      expect(resolved.dlcDepotIds, {
        988810: {988810},
      });
    },
  );

  test(
    'unused records retain DLC identity and Depot IDs without key requirements',
    () async {
      data[100]!['extended'] = {'listofdlc': '201'};
      data[100]!['depots'] = {
        '101': _publishedDepot(),
        '2999': {
          'dlcappid': '200',
          'manifests': <String, dynamic>{},
          'encryptedmanifests': <String, dynamic>{},
        },
      };
      data[200]!.remove('depots');
      final catalog = await catalogs.resolve(await catalogs.load(100));
      expect(catalog.dlcIds, [201, 200]);
      expect(catalog.dlcs[200]!.depotKind, DlcDepotKind.shared);
      expect(catalog.dlcs[200]!.unusedDepotIds, {2999});
      expect(catalog.knownDepotIds, {101, 2999});
      requests.clear();
      await catalogs.classify(catalog, [2999]);
      expect(requests, isEmpty);
    },
  );

  test(
    'non-public, encrypted and shared depots are not unused placeholders',
    () async {
      data[100]!['depots'] = {
        '101': _publishedDepot(),
        '2101': {
          'dlcappid': '200',
          'manifests': {
            'beta': {'gid': '2'},
          },
        },
        '2102': {
          'dlcappid': '200',
          'encryptedmanifests': {
            'private': {'encrypted_gid': 'encrypted-fixture'},
          },
        },
        '2103': {'dlcappid': '200', 'depotfromapp': '900'},
        '2104': {'dlcappid': '200'},
      };
      data[200]!['depots'] = {'2202': <String, dynamic>{}};
      final catalog = await catalogs.resolve(await catalogs.load(100));
      expect(catalog.dlcs[200]!.depotKind, DlcDepotKind.separate);
      expect(catalog.dlcs[200]!.depotIds, {2101, 2102, 2103});
      expect(catalog.dlcs[200]!.unusedDepotIds, {2104, 2202});
    },
  );

  test(
    'token-restricted metadata without manifests stays unconfirmed',
    () async {
      data[100]!['_missing_token'] = true;
      data[100]!['depots'] = {
        '2101': {'dlcappid': '200'},
      };
      data[200]!.remove('depots');
      final catalog = await catalogs.resolve(await catalogs.load(100));
      expect(catalog.dlcs[200]!.depotKind, DlcDepotKind.unknown);
    },
  );

  test(
    'initial list uses one main request and preserves unresolved DLC',
    () async {
      final catalog = await catalogs.load(100);

      expect(requests, [100]);
      expect(catalog.dlcIds, [200, 201, 202, 203, 204]);
      expect(catalog.baseDepotIds, {101});
      expect(catalog.dlcs[200]!.depotKind, DlcDepotKind.separate);
      expect(catalog.dlcs[200]!.depotIds, {2101});
      expect(catalog.dlcs[204]!.depotIds, {2401});
      expect(catalog.dlcs[201]!.depotKind, DlcDepotKind.unknown);
      expect(catalog.dlcs[203]!.depotKind, DlcDepotKind.unknown);
    },
  );

  test(
    'resolves separate, included and shared depots without guessing failed lookups',
    () async {
      final initial = await catalogs.load(100);
      final resolved = await catalogs.resolve(initial);

      expect(resolved.dlcs[200]!.depotIds, {2101, 2202});
      expect(resolved.dlcs[200]!.depotKind, DlcDepotKind.separate);
      expect(resolved.dlcs[200]!.localizedName('zh'), '独立扩展');
      expect(resolved.dlcs[200]!.localizedName('en'), 'Independent DLC');
      expect(resolved.dlcs[201]!.depotKind, DlcDepotKind.shared);
      expect(resolved.dlcs[201]!.metadataResolved, isTrue);
      expect(resolved.dlcs[202]!.depotKind, DlcDepotKind.shared);
      expect(resolved.dlcs[202]!.depotIds, {101});
      expect(resolved.dlcs[203]!.depotKind, DlcDepotKind.unknown);
      expect(resolved.dlcs[203]!.metadataResolved, isFalse);
      expect(resolved.dlcs[204]!.depotKind, DlcDepotKind.separate);
      expect(resolved.dlcDepotIds, {
        200: {2101, 2202},
        204: {2401},
      });
      expect(resolved.knownDepotIds, {101, 2101, 2202, 2401});

      requests.clear();
      final reopened = await catalogs.load(100);
      expect(reopened.dlcs[201]!.depotKind, DlcDepotKind.shared);
      expect(requests, isEmpty);
      await catalogs.resolve(reopened);
      expect(requests, [203]);
    },
  );

  test(
    'only explicit DLC type and parent classify off-list Lua entries',
    () async {
      data[300] = {
        'common': {'name': 'Hidden DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '100'},
        'depots': {'3001': _publishedDepot()},
      };
      data[301] = {
        'common': {'name': 'Other DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '999'},
      };
      data[302] = {
        'common': {'name': 'Ordinary game', 'type': 'Game'},
        'extended': {'dlcforappid': '100'},
      };
      final initial = await catalogs.load(100);
      final classified = await catalogs.classify(initial, [
        100,
        101,
        2101,
        300,
        301,
        302,
        303,
      ]);

      expect(classified.dlcIds, [...initial.dlcIds, 300]);
      expect(classified.dlcs[300]!.depotIds, {3001});
      expect(requests, isNot(contains(101)));
      expect(requests, isNot(contains(2101)));
    },
  );

  test(
    'DLC child records may omit depots while the base defines their content',
    () async {
      data[200]!.remove('depots');
      data[201]!.remove('depots');
      final resolved = await catalogs.resolve(await catalogs.load(100));

      expect(resolved.dlcs[200]!.depotKind, DlcDepotKind.separate);
      expect(resolved.dlcs[200]!.depotIds, {2101});
      expect(resolved.dlcs[201]!.depotKind, DlcDepotKind.shared);
      expect(resolved.dlcs[201]!.depotIds, isEmpty);
    },
  );

  test(
    'missing base depot information never proves that DLC shares base content',
    () async {
      data[100]!.remove('depots');
      data[201]!.remove('depots');
      final resolved = await catalogs.resolve(await catalogs.load(100));

      expect(resolved.dlcs[201]!.depotKind, DlcDepotKind.unknown);
      expect(resolved.dlcs[203]!.depotKind, DlcDepotKind.unknown);
      expect(resolved.dlcs[200]!.depotKind, DlcDepotKind.separate);
      expect(resolved.dlcs[200]!.depotIds, {2202});
    },
  );

  test(
    'explicit refresh updates the DLC list and cached child depot associations',
    () async {
      data[100]!['extended'] = {'listofdlc': '200,201'};
      data[100]!['depots'] = {'101': _publishedDepot()};
      data[200]!['depots'] = <String, dynamic>{};
      final original = await catalogs.resolve(await catalogs.load(100));
      expect(original.dlcs[200]!.depotKind, DlcDepotKind.shared);
      requests.clear();

      data[100] = {
        'common': {'name': 'Updated base', 'type': 'Game'},
        'extended': {'listofdlc': '200,201,205'},
        'depots': {'101': _publishedDepot()},
      };
      data[200] = {
        'common': {'name': 'Updated DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '100'},
        'depots': {'2501': _publishedDepot()},
      };
      data[205] = {
        'common': {'name': 'New DLC', 'type': 'DLC'},
        'extended': {'dlcforappid': '100'},
      };
      expect((await catalogs.load(100)).dlcIds, [200, 201]);
      expect(requests, isEmpty);

      final refreshed = await catalogs.load(100, forceRefresh: true);
      expect(refreshed.dlcIds, [200, 201, 205]);
      expect(requests, [100]);
      final resolved = await catalogs.resolve(refreshed, forceRefresh: true);
      expect(requests, unorderedEquals([100, 200, 201, 205]));
      expect(resolved.dlcs[200]!.name, 'Updated DLC');
      expect(resolved.dlcs[200]!.depotKind, DlcDepotKind.separate);
      expect(resolved.dlcs[200]!.depotIds, {2501});
      requests.clear();
      final cached = await catalogs.resolve(await catalogs.load(100));
      expect(cached.dlcs[200]!.depotIds, {2501});
      expect(requests, isEmpty);
    },
  );

  test(
    'concurrent import and DLC page requests reuse the same public lookup',
    () async {
      final started = Completer<void>();
      final finish = Completer<void>();
      onRequest = (id) async {
        if (id != 100) return;
        started.complete();
        await finish.future;
      };
      final first = catalogs.load(100);
      await started.future;
      final second = SteamDlcCatalogService(keyCache: cache).load(100);
      finish.complete();
      final results = await Future.wait([first, second]);

      expect(requests, [100]);
      expect(results.first.dlcIds, results.last.dlcIds);
    },
  );

  test('child metadata is fetched in batches of at most four', () async {
    var active = 0;
    var maximum = 0;
    onRequest = (id) async {
      if (id == 100) return;
      active++;
      if (active > maximum) maximum = active;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      active--;
    };
    final initial = await catalogs.load(100);
    await catalogs.resolve(initial);
    expect(maximum, 4);
  });
}
