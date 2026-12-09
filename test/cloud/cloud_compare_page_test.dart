import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/remote/remote_store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/cached_covers.dart';
import '../helpers/prism_test_app.dart';

class _ComparisonService extends CloudService {
  _ComparisonService({
    required super.paths,
    required super.settings,
    required super.configDirectory,
    required super.remoteStore,
  }) : super(
         credentialCodec: CredentialCodec(
           protect: (bytes) => bytes,
           unprotect: (bytes) => bytes,
         ),
         processReader: () async => [],
       );

  // The test loads the real service inventory before mounting the page.
  @override
  Future<void> refreshIfNeeded({int? appId, TaskContext? context}) async {}
}

class _RepositoryStore implements RemoteStore {
  final savedAt = DateTime(2026, 11, 27, 20, 43, 58);
  static const fileName = 'Daedalic Entertainment GmbH/Barotrauma/slot.save';
  final bytes = utf8.encode('same saved game');

  @override
  Future<List<RemoteEntry>> list(String path) async => switch (path) {
    '' => [const RemoteEntry(path: '467385386', isDirectory: true)],
    '467385386' => [
      RemoteEntry(
        path: '467385386/602960',
        isDirectory: true,
        modifiedAt: DateTime(2026, 11, 6),
      ),
    ],
    '467385386/602960' => [
      RemoteEntry(
        path: '$path/state.cloudredirect',
        isDirectory: false,
        modifiedAt: savedAt,
      ),
    ],
    _ => throw StateError('Unexpected inventory request: $path'),
  };

  @override
  Future<Uint8List> read(String path) async {
    if (path != '467385386/602960/state.cloudredirect') {
      throw StateError('Unexpected file request: $path');
    }
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'files': {
            fileName: {
              'sha': sha1.convert(bytes).toString(),
              'size': bytes.length,
              'ts': savedAt.millisecondsSinceEpoch ~/ 1000,
            },
          },
        }),
      ),
    );
  }

  @override
  Future<void> delete(String path) async =>
      throw StateError('Unexpected delete');
  @override
  Future<void> write(String path, List<int> bytes) async =>
      throw StateError('Unexpected write');
  @override
  Future<void> testConnection() async => throw StateError('Unexpected probe');
}

void main() {
  testWidgets(
    'compares raw plugin cache and shows the current repository date',
    (tester) async {
      late Directory temp;
      late SettingsStore settings;
      late _ComparisonService service;
      final remote = _RepositoryStore();
      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('cloud-compare-page-');
        final paths = AppPaths(p.join(temp.path, 'app'));
        await paths.initialize();
        settings = SettingsStore(paths);
        await settings.set('language', 'en');
        await settings.set('steamPath', p.join(temp.path, 'Steam'));
        await seedCloudCovers(settings, [602960]);
        final cache = File(
          p.join(
            settings.steamPath,
            'cloud_redirect',
            'storage',
            '467385386',
            '602960',
            p.fromUri(Uri(path: _RepositoryStore.fileName)),
          ),
        );
        await cache.parent.create(recursive: true);
        await cache.writeAsBytes(remote.bytes);
        await cache.setLastModified(DateTime(2026, 11, 28));
        service = _ComparisonService(
          paths: paths,
          settings: settings,
          configDirectory: p.join(temp.path, 'config'),
          remoteStore: remote,
        );
        await service.configureProvider('webdav', {
          'url': 'https://example.test/dav',
          'username': 'fixture',
          'password': 'fixture',
        });
        await service.refresh();
      });
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await tester.pumpWidget(
          TestApp(
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: appui.buildAppTheme(),
            builder: (_, child) => flapp.StatusManager(child: child!),
            home: CloudPage(
              service: service,
              game: const GameEntry(appId: 602960, name: 'Barotrauma'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await waitForCloudCovers(tester);
        final texts = lookupAppLocalizations(const Locale('en'));
        expect(find.textContaining('2026-11-27 20:43:58'), findsOneWidget);
        expect(find.textContaining('2026-11-06'), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('cloud-game-602960-467385386')).last,
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.text(texts.cloudCompare));
        });
        for (
          var attempt = 0;
          find.text(texts.cloudManifestEqual).evaluate().isEmpty &&
              attempt < 200;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.text(texts.cloudManifestEqual), findsOneWidget);
        expect(find.text(texts.cloudSyncMetadataMissing), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await service.shutdown();
          service.dispose();
          settings.dispose();
          await temp.delete(recursive: true);
        });
      }
    },
  );
}
