import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/network/cover_cache.dart';
import 'package:fl_steam_lua/features/network/network_cover_image.dart';
import 'package:fl_steam_lua/ui/image.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory root;
  late SettingsStore settings;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('fl-cover-');
    settings = SettingsStore(AppPaths(root.path));
    await settings.set('coverCdn', 'heybox');
  });

  tearDown(() async {
    CoverCache.clearMemoryForTest();
    settings.dispose();
    for (var attempt = 0; ; attempt++) {
      try {
        if (await root.exists()) await root.delete(recursive: true);
        return;
      } on FileSystemException {
        if (attempt == 49) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  });

  Future<AppImage> pumpCover(
    WidgetTester tester, {
    required http.Client client,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 192,
            height: 108,
            child: NetworkCoverImage(
              settings: settings,
              appId: 440,
              url: 'https://cdn.example.test/chinese-cover.jpg',
              client: client,
            ),
          ),
        ),
      ),
    );
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      final images = find.byType(AppImage);
      final decoded = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .any((image) => image.image != null);
      if (images.evaluate().isNotEmpty && decoded) {
        return tester.widget<AppImage>(images);
      }
    }
    fail('NetworkCoverImage did not finish resolving');
  }

  testWidgets(
    'persisted cover wins and survives restart through the disk cache',
    (tester) async {
      final firstRequests = <Uri>[];
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0'
        'IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAN'
        'SURBVBhXY/jPwPAfAAUAAf+mXJtdAAAAAElFTkSuQmCC',
      );
      final firstClient = MockClient((request) async {
        firstRequests.add(request.url);
        if (request.url.host == 'api.xiaoheihe.cn') {
          return http.Response(
            jsonEncode({
              'result': {'image': 'https://cdn.example.test/english-cover.jpg'},
            }),
            200,
          );
        }
        expect(
          request.url.toString(),
          'https://cdn.example.test/chinese-cover.jpg',
        );
        return http.Response.bytes(png, 200);
      });
      addTearDown(firstClient.close);

      final first = await pumpCover(tester, client: firstClient);
      expect(first.url, 'https://cdn.example.test/chinese-cover.jpg');
      expect(first.file, isNotNull);
      expect(firstRequests, [
        Uri.parse('https://cdn.example.test/chinese-cover.jpg'),
      ]);

      await tester.pumpWidget(const SizedBox.shrink());
      PaintingBinding.instance.imageCache.clear();
      CoverCache.clearMemoryForTest();
      final restartRequests = <Uri>[];
      final restartClient = MockClient((request) async {
        restartRequests.add(request.url);
        return http.Response('offline', 503);
      });
      addTearDown(restartClient.close);

      final restarted = await pumpCover(tester, client: restartClient);
      expect(restarted.url, 'https://cdn.example.test/chinese-cover.jpg');
      expect(restarted.file, isNotNull);
      expect(restartRequests, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      PaintingBinding.instance.imageCache.clear();
    },
  );

  test(
    'deleted disk cache files are downloaded again without retained bytes',
    () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response.bytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0'
            'IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAN'
            'SURBVBhXY/jPwPAfAAUAAf+mXJtdAAAAAElFTkSuQmCC',
          ),
          200,
        );
      });
      addTearDown(client.close);
      final cache = CoverCache(settings, client: client);
      const urls = ['https://cdn.example.test/cover.png'];
      final first = (await cache.first(urls))!;
      final reused = (await cache.first(urls))!;
      expect(reused.file.path, first.file.path);
      expect(requests, 1);

      await first.file.delete();
      final replaced = (await cache.first(urls))!;
      expect(replaced.file.path, first.file.path);
      expect(await replaced.file.exists(), isTrue);
      expect(requests, 2);
    },
  );

  testWidgets('source changes replace the cached image provider', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.host == 'store.steampowered.com') {
        return http.Response(
          jsonEncode({
            '440': {
              'success': true,
              'data': {
                'name': 'Team Fortress 2',
                'header_image': 'https://cdn.example.test/store-cover.png',
              },
            },
          }),
          200,
        );
      }
      return http.Response.bytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0'
          'IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAN'
          'SURBVBhXY/jPwPAfAAUAAf+mXJtdAAAAAElFTkSuQmCC',
        ),
        200,
      );
    });
    addTearDown(client.close);
    await pumpCover(tester, client: client);
    final firstProvider = tester.widget<Image>(find.byType(Image)).image;
    final firstKey = await firstProvider.obtainKey(ImageConfiguration.empty);

    await tester.runAsync(() => settings.set('coverCdn', 'store'));
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      final images = tester.widgetList<AppImage>(find.byType(AppImage));
      final decoded = tester
          .widgetList<RawImage>(find.byType(RawImage))
          .any((image) => image.image != null);
      if (images.singleOrNull?.url ==
              'https://cdn.example.test/store-cover.png' &&
          decoded) {
        break;
      }
    }
    expect(
      tester.widget<AppImage>(find.byType(AppImage)).url,
      'https://cdn.example.test/store-cover.png',
    );
    final provider = tester.widget<Image>(find.byType(Image)).image;
    expect(await provider.obtainKey(ImageConfiguration.empty), isNot(firstKey));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });
}
