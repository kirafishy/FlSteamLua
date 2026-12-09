import 'package:flapp_ui/flapp_ui.dart' as flapp;

import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/achievements/achievement_icon.dart';
import 'package:fl_steam_lua/features/network/cover_cache.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../helpers/prism_test_app.dart';

void main() {
  late Directory temporary;
  late SettingsStore settings;
  setUp(() async {
    CoverCache.clearMemoryForTest();
    temporary = await Directory.systemTemp.createTemp('achievement-icon-');
    settings = SettingsStore(AppPaths(temporary.path));
  });
  tearDown(() async {
    settings.dispose();
    CoverCache.clearMemoryForTest();
    await temporary.delete(recursive: true);
  });

  testWidgets(
    'mounted icon downloads once and a new mount uses the disk cache',
    (tester) async {
      var requests = 0;
      final image = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAANSURBVBhXY/jPwPAfAAUAAf+mXJtdAAAAAElFTkSuQmCC',
      );
      final client = MockClient((_) async {
        requests++;
        return http.Response.bytes(image, 200);
      });
      addTearDown(client.close);
      final icon = AchievementIcon(
        settings: settings,
        url: 'https://example.test/achievement.png',
        achieved: true,
        client: client,
      );
      expect(requests, 0);

      Future<void> showIcon() async {
        await tester.runAsync(() async {
          await tester.pumpWidget(TestApp(home: Center(child: icon)));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
        for (var attempt = 0; attempt < 100; attempt++) {
          if (tester
              .widgetList<RawImage>(find.byType(RawImage))
              .any((image) => image.image != null)) {
            return;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        fail('Achievement icon did not finish reading its file');
      }

      await showIcon();
      expect(requests, 1);
      expect(
        tester.widget<flapp.AppImage>(find.byType(flapp.AppImage)).file,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      CoverCache.clearMemoryForTest();
      await showIcon();
      expect(requests, 1);
      expect(
        tester.widget<flapp.AppImage>(find.byType(flapp.AppImage)).file,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'icon request failure shows shared placeholder without network fallback',
    (tester) async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response('', 404);
      });
      addTearDown(client.close);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          TestApp(
            home: Center(
              child: AchievementIcon(
                settings: settings,
                url: 'https://example.test/missing.png',
                achieved: false,
                client: client,
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.byType(flapp.AppImagePlaceholder), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
