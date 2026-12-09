import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/remote/folder_store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/cached_covers.dart';
import 'support/page_cloud_service.dart';
import '../helpers/prism_test_app.dart';

Future<void> _flush(WidgetTester tester, PageCloudService service) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (!service.loading && !service.pageLoading && attempt >= 10) break;
  }
  expect(service.loading, isFalse);
  expect(service.pageLoading, isFalse);
}

void main() {
  testWidgets(
    'storage list omits cache-only games and cache manager retains their actions',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory temp;
      late SettingsStore settings;
      late PageCloudService service;
      late String inactiveId;
      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('cloud-storage-browser-');
        final paths = AppPaths(p.join(temp.path, 'app'));
        await paths.initialize();
        settings = SettingsStore(paths);
        await seedCloudCovers(settings, [440]);
        await settings.set('steamPath', p.join(temp.path, 'Steam'));
        await settings.set('language', 'en');
        final remote = FolderRemoteStore(p.join(temp.path, 'cloud'));
        await remote.write('123/440/slot', [1]);
        service = PageCloudService(
          paths: paths,
          settings: settings,
          configDirectory: p.join(temp.path, 'config'),
          credentialCodec: CredentialCodec(
            protect: (b) => b,
            unprotect: (b) => b,
          ),
          processReader: () async => [],
          remoteStore: remote,
        );
        await service.setSyncPath(p.join(temp.path, 'old folder'));
        final old = File(p.join(service.syncPath, '123', '999', 'slot'));
        await old.parent.create(recursive: true);
        await old.writeAsString('old folder');
        for (final id in [440, 570]) {
          final cache = File(
            p.join(
              settings.steamPath,
              'cloud_redirect',
              'storage',
              '123',
              '$id',
              'slot',
            ),
          );
          await cache.parent.create(recursive: true);
          await cache.writeAsString('cache');
        }
        await service.configureProvider('webdav', {
          'url': 'https://active.test',
          'auth': 'none',
        });
        final inactive = await service.saveStorage(
          name: 'Archive cloud',
          kind: 'webdav',
          values: {'url': 'https://archive.test', 'auth': 'none'},
        );
        inactiveId = inactive.id;
        await service.browseStorage(inactive.id);
      });
      try {
        await tester.pumpWidget(
          TestApp(
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: appui.buildAppTheme(),
            home: CloudPage(
              service: service,
              games: const [
                GameEntry(appId: 440, name: 'Repository game'),
                GameEntry(appId: 570, name: 'Cache-only game'),
                GameEntry(appId: 999, name: 'Old folder game'),
              ],
            ),
          ),
        );
        await _flush(tester, service);
        expect(find.byType(ui.SegmentedControl<String>), findsNothing);
        expect(
          find.byKey(const ValueKey('cloud-game-440-123')).last,
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('cloud-game-570-123')), findsNothing);
        expect(find.text('Old folder game'), findsNothing);
        expect(find.text('Browsing · Archive cloud'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('cloud-game-440-123')).last);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('cloud-save-remote')), findsOneWidget);
        expect(find.byKey(const ValueKey('cloud-save-cache')), findsNothing);
        final repositoryMenu = tester
            .widget<ui.ContextMenuRegion>(
              find.byKey(const ValueKey('cloud-save-remote')),
            )
            .menuItems!;
        expect(
          repositoryMenu
              .singleWhere((item) => item.label == 'Export repository copy')
              .onPressed,
          isNotNull,
        );
        expect(
          repositoryMenu.map((item) => item.label),
          isNot(contains('Export')),
        );
        Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold)))
            .pop();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('cloud-maintenance')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Plugin relay cache'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('cloud-cache-570-123')).last,
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(flapp.SideSheetScaffold),
            matching: find.text('Sync target · Current core configuration'),
          ),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('cloud-cache-570-123')).last,
        );
        await tester.pumpAndSettle();
        final cache = find.byKey(const ValueKey('cloud-save-cache'));
        expect(cache, findsOneWidget);
        expect(find.byKey(const ValueKey('cloud-save-remote')), findsNothing);
        final cacheMenu = tester.widget<ui.ContextMenuRegion>(cache).menuItems!;
        final labels = cacheMenu.map((item) => item.label);
        expect(
          labels,
          containsAll([
            'Open folder',
            'Back up selected save location',
            'Export',
            'Preview deletion',
          ]),
        );
        expect(labels, isNot(contains('Export repository copy')));
        expect(
          cacheMenu.singleWhere((item) => item.label == 'Export').onPressed,
          isNotNull,
        );
        expect(service.browsingStorageId, inactiveId);
        expect(service.activeStorageId, 'current');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await service.shutdown();
          service.dispose();
          settings.dispose();
        });
        await tester.pump();
        await tester.runAsync(() => temp.delete(recursive: true));
      }
    },
  );
}
