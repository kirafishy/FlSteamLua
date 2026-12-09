import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:fl_steam_lua/features/cloud/cloud_cleanup_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_local_cleanup.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/library/kv1.dart';
import 'package:fl_steam_lua/features/network/network_cover_image.dart';
import 'package:fl_steam_lua/features/network/cover_cache.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late Directory temp;
  late CloudService service;
  late SettingsStore settings;
  late CloudLocalCleanup cleanup;
  late File foreign440, foreign570, valid;

  Future<File> write(String path, String content) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(content);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-pollution-page-');
    final paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'en');
    await settings.set('steamPath', p.join(temp.path, 'Steam'));
    service = CloudService(
      paths: paths,
      settings: settings,
      configDirectory: p.join(temp.path, 'config'),
      credentialCodec: CredentialCodec(
        protect: (bytes) => bytes,
        unprotect: (bytes) => bytes,
      ),
      processReader: () async => [],
      client: MockClient(
        (_) async => http.Response.bytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2O6sAAAAASUVORK5CYII=',
          ),
          200,
          headers: {'content-type': 'image/png'},
        ),
      ),
    );
    final covers = CoverCache(settings, client: service.client);
    try {
      for (final id in [440, 570]) {
        await covers.first(['https://fixture.invalid/$id.png']);
      }
    } finally {
      covers.dispose();
    }
    for (final id in [440, 570]) {
      await write(
        p.join(settings.steamPath, 'config', 'stplug-in', '$id.lua'),
        'addappid($id)',
      );
    }
    foreign440 = await write(
      p.join(
        settings.steamPath,
        'userdata',
        '123',
        '440',
        'remote',
        '570',
        'foreign.sav',
      ),
      'foreign 440',
    );
    foreign570 = await write(
      p.join(
        settings.steamPath,
        'userdata',
        '456',
        '570',
        'remote',
        '440',
        'foreign.sav',
      ),
      'foreign 570',
    );
    valid = await write(
      p.join(
        settings.steamPath,
        'userdata',
        '123',
        '440',
        'remote',
        'slot.sav',
      ),
      'normal progress',
    );
    await write(
      p.join(settings.steamPath, 'userdata', '123', '440', 'remotecache.vdf'),
      Kv1.stringify({
        '440': {
          'slot.sav': {'sha': 'a' * 40, 'size': '15', 'syncstate': '1'},
        },
      }),
    );
    cleanup = CloudLocalCleanup(
      steamPath: settings.steamPath,
      kernelRoot: settings.steamPath,
      backupRoot: p.join(temp.path, 'backups'),
      isSteamRunning: () async => false,
    );
  });

  tearDown(() async {
    await service.shutdown();
    await settings.flush();
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: appui.buildAppTheme(),
        builder: (_, child) =>
            flapp.StatusManager(key: appui.appFeedbackKey, child: child!),
        home: CloudCleanupPage(
          service: service,
          cleanup: cleanup,
          steam: SteamProcessActions(
            isRunning: () async => false,
            start: () async {},
            stop: () async {},
            restart: () async {},
          ),
          games: const [
            GameEntry(
              appId: 440,
              name: 'Fixture Alpha',
              coverUrl: 'https://fixture.invalid/440.png',
            ),
            GameEntry(
              appId: 570,
              name: 'Fixture Beta',
              coverUrl: 'https://fixture.invalid/570.png',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> scan(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('cloud-cleanup-scan')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await _flush(tester);
  }

  testWidgets(
    'scan groups games with covers and search without deletion modes',
    (tester) async {
      await mount(tester);
      expect(find.text('SteamTools save contamination repair'), findsOneWidget);
      expect(find.text('Whole-game cleanup'), findsNothing);
      expect(find.byKey(const ValueKey('cloud-cleanup-account')), findsNothing);
      expect(find.byKey(const ValueKey('cloud-cleanup-game')), findsNothing);
      await scan(tester);
      expect(
        find.text('Scanned 2 games; 2 suspect files in 2 games'),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Padding &&
              widget.key == const ValueKey('cloud-cleanup-game-440'),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Padding &&
              widget.key == const ValueKey('cloud-cleanup-game-570'),
        ),
        findsOneWidget,
      );
      expect(find.byType(NetworkCoverImage), findsNWidgets(2));
      expect(
        tester
            .widget<NetworkCoverImage>(
              find.byKey(const ValueKey('cloud-cleanup-cover-440')),
            )
            .url,
        'https://fixture.invalid/440.png',
      );
      expect(
        tester
            .getTopLeft(
              find.byKey(const ValueKey('cloud-cleanup-game-440')).first,
            )
            .dy,
        greaterThan(60),
      );
      await tester.tap(find.byKey(const ValueKey('cloud-cleanup-expand-440')));
      await _flush(tester);
      expect(find.text('slot.sav'), findsOneWidget);
      expect(find.text('570/foreign.sav'), findsOneWidget);
      final validRow = find.ancestor(
        of: find.text('slot.sav'),
        matching: find.byType(ui.DecorationListItem),
      );
      expect(tester.widget<ui.DecorationListItem>(validRow).onPressed, isNull);
      final scaffold = tester.widget<flapp.AppScaffold>(
        find.byType(flapp.AppScaffold),
      );
      scaffold.searchState!.onSearch('Beta');
      await _flush(tester);
      expect(find.text('Fixture Alpha'), findsNothing);
      expect(find.text('Fixture Beta'), findsOneWidget);
      scaffold.searchState!.onSearch('440');
      await _flush(tester);
      expect(find.text('Fixture Alpha'), findsOneWidget);
      scaffold.searchState!.onSearch('missing fixture');
      await _flush(tester);
      expect(find.text('No matching results'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('unusable cache is shown as skipped while healthy games remain', (
    tester,
  ) async {
    late File metadataCache;
    late Map<String, List<int>> originalBytes;
    await tester.runAsync(() async {
      metadataCache = await write(
        p.join(settings.steamPath, 'userdata', '123', '440', 'remotecache.vdf'),
        '"ChangeNumber"\t\t"1"',
      );
      originalBytes = {
        for (final file in [metadataCache, foreign440, foreign570, valid])
          file.path: await file.readAsBytes(),
      };
    });
    await mount(tester);

    await scan(tester);

    expect(find.text('Fixture Alpha'), findsNothing);
    expect(find.text('Fixture Beta'), findsOneWidget);
    expect(find.text(metadataCache.path), findsOneWidget);
    expect(
      find.text(localizationsFor('en').cloudCleanupSkippedPaths),
      findsOneWidget,
    );
    expect(find.byType(ui.AlertDialog), findsNothing);
    expect(find.byType(flapp.SideSheetScaffold), findsNothing);
    expect(
      tester
          .widget<flapp.AppScaffold>(find.byType(flapp.AppScaffold))
          .isLoading,
      isFalse,
    );
    await tester.runAsync(() async {
      for (final original in originalBytes.entries) {
        expect(await File(original.key).readAsBytes(), original.value);
      }
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one-click cleanup confirms all suspects and restores backups', (
    tester,
  ) async {
    await mount(tester);
    await scan(tester);
    final all = find.byKey(const ValueKey('cloud-cleanup-clean-all'));
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
    expect(find.text(foreign440.path), findsOneWidget);
    expect(find.text(foreign570.path), findsOneWidget);
    expect(find.text(valid.path), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      expect(await foreign440.exists(), isTrue);
      expect(await foreign570.exists(), isTrue);
      expect(await cleanup.backups(), isEmpty);
    });
    // Searching only filters the list; the explicitly global action covers both games.
    tester
        .widget<flapp.AppScaffold>(find.byType(flapp.AppScaffold))
        .searchState!
        .onSearch('Alpha');
    await _flush(tester);
    await tester.tap(all);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('cloud-confirm-operation')));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await _flush(tester);
    await tester.runAsync(() async {
      expect(await foreign440.exists(), isFalse);
      expect(await foreign570.exists(), isFalse);
      expect(await valid.readAsString(), 'normal progress');
      expect(await cleanup.backups(), hasLength(1));
    });
    expect(all, findsNothing);
    expect(
      tester
          .widget<flapp.AppScaffold>(find.byType(flapp.AppScaffold))
          .isLoading,
      isFalse,
    );
    await tester.ensureVisible(find.text('Backup verified'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Backup verified'));
    await tester.pumpAndSettle();
    expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('cloud-confirm-operation')));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await _flush(tester);
    await tester.runAsync(() async {
      expect(await foreign440.readAsString(), 'foreign 440');
      expect(await foreign570.readAsString(), 'foreign 570');
      expect(await valid.readAsString(), 'normal progress');
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
