import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/network/cover_cache.dart';
import 'package:fl_steam_lua/features/network/network_cover_image.dart';
import 'package:fl_steam_lua/ui/image.dart';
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
      if (images.evaluate().isNotEmpty) {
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
      expect(first.bytes, isNotNull);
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
      expect(restarted.bytes, isNotNull);
      expect(restartRequests, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      PaintingBinding.instance.imageCache.clear();
    },
  );
}
