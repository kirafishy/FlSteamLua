import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/library/game_card.dart';
import 'package:fl_steam_lua/ui/image.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> seedCloudCovers(
  SettingsStore settings,
  Iterable<int> appIds,
) async {
  await settings.set('coverCdn', 'direct');
  for (final appId in appIds) {
    final url = GameEntry(appId: appId, name: '').imageUrl;
    final digest = sha256.convert(utf8.encode(url));
    final target = File(
      settings.paths.file('cache/covers/network-$digest.img'),
    );
    await target.parent.create(recursive: true);
    await File('assets/branding/app.png').copy(target.path);
  }
}

Future<void> waitForCloudCovers(WidgetTester tester) async {
  final covers = find.byType(GameCoverImage, skipOffstage: false);
  bool loaded() => covers.evaluate().every((cover) {
    final scope = find.byElementPredicate(
      (element) => identical(element, cover),
      skipOffstage: false,
    );
    return find
            .descendant(
              of: scope,
              matching: find.byType(AppImage, skipOffstage: false),
              skipOffstage: false,
            )
            .evaluate()
            .any((element) => (element.widget as AppImage).file != null) &&
        find
            .descendant(
              of: scope,
              matching: find.byType(RawImage, skipOffstage: false),
              skipOffstage: false,
            )
            .evaluate()
            .any((element) => (element.widget as RawImage).image != null);
  });
  for (var attempt = 0; !loaded() && attempt < 200; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(
    loaded(),
    isTrue,
    reason: 'Local cover reads finished before teardown',
  );
}
