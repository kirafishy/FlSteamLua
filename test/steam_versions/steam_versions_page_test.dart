import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/steam_versions/steam_version_service.dart';
import 'package:fl_steam_lua/features/steam_versions/steam_versions_page.dart';

import 'steam_version_service_test.dart' show fixture;
import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('download can retry after its detail page has closed', (
    tester,
  ) async {
    final page = await _VersionPageFixture.create(tester);
    await tester.pumpWidget(page.app());
    await tester.runAsync(() async {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('1792618285 · win64'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Download and verify'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    final task = page.tasks.tasks.first;
    expect(task.title, 'Download and verify');
    expect(task.status, TaskStatus.failed);
    expect(task.canRetry, isTrue);
    expect(task.outputPath, page.service.directory(page.version));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await expectLater(
        page.tasks.retry(task.id),
        throwsA(isA<HttpException>()),
      );
    });
    expect(page.tasks.tasks.first, same(task));
    expect(task.canRetry, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('operation feedback is not embedded in the version list', (
    tester,
  ) async {
    final page = await _VersionPageFixture.create(tester);
    page.service.lastError = 'Task cancelled';
    await tester.pumpWidget(page.app());
    await tester.pumpAndSettle();
    expect(find.text('Task cancelled'), findsNothing);
    expect(find.text('1792618285 · win64'), findsOneWidget);
  });

  testWidgets('version actions reflect local downloads and busy state', (
    tester,
  ) async {
    final page = await _VersionPageFixture.create(tester);
    await tester.pumpWidget(page.app());
    await tester.runAsync(() async {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('1792618285 · win64'));
    await tester.pumpAndSettle();

    Finder row(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byType(ui.DecorationListItem),
    );
    void checkAction(String title, {required bool enabled}) {
      final action = row(title);
      expect(
        tester.widget<ui.DecorationListItem>(action).onPressed,
        enabled ? isNotNull : isNull,
      );
      final masks = find.ancestor(
        of: action,
        matching: find.byType(ui.DisabledMask),
      );
      expect(masks, findsOneWidget);
      expect(tester.widget<ui.DisabledMask>(masks).status, !enabled);
    }

    checkAction('Download and verify', enabled: true);
    for (final title in [
      'Verify downloads',
      'Install this version',
      'Open folder',
      'Delete',
    ]) {
      checkAction(title, enabled: false);
    }

    await tester.runAsync(() async {
      final directory = Directory(page.service.directory(page.version));
      await directory.create(recursive: true);
      await File(p.join(directory.path, 'download.part')).writeAsString('part');
      await page.service.refreshLocal();
    });
    await tester.pumpAndSettle();
    checkAction('Open folder', enabled: true);
    checkAction('Delete', enabled: true);
    checkAction('Verify downloads', enabled: false);
    checkAction('Install this version', enabled: false);

    await tester.runAsync(() async {
      for (final file in page.files.entries) {
        await File(p.join(page.service.directory(page.version), file.key))
            .writeAsBytes(file.value);
      }
      await page.service.refreshLocal();
    });
    await tester.pumpAndSettle();
    checkAction('Verify downloads', enabled: true);
    checkAction('Install this version', enabled: true);

    final release = Completer<void>();
    final operation = page.service.operation(() => release.future);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    for (final title in [
      'Download and verify',
      'Verify downloads',
      'Install this version',
      'Open folder',
      'Delete',
    ]) {
      checkAction(title, enabled: false);
    }
    release.complete();
    await operation;
    await tester.pumpAndSettle();
    checkAction('Open folder', enabled: true);

    await tester.runAsync(() => page.service.removeDownload(page.version));
    await tester.pumpAndSettle();
    checkAction('Open folder', enabled: false);
    checkAction('Delete', enabled: false);
    expect(tester.takeException(), isNull);
  });
}

class _VersionPageFixture {
  _VersionPageFixture(this.service, this.tasks, this.version, this.files);

  final SteamVersionService service;
  final TaskCenter tasks;
  final SteamClientVersion version;
  final Map<String, List<int>> files;

  static Future<_VersionPageFixture> create(WidgetTester tester) async {
    final data = fixture('win64', '1792618285');
    late Directory root;
    late SettingsStore settings;
    late LibraryService library;
    late SteamVersionService service;
    final tasks = TaskCenter();
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('steam-version-actions-');
      final paths = AppPaths(p.join(root.path, 'app'));
      await paths.initialize();
      settings = SettingsStore(paths);
      await settings.set('language', 'en');
      library = LibraryService(
        paths: paths,
        settings: settings,
        processSnapshotReader: () async => [],
      );
      service = SteamVersionService(
        paths: paths,
        settings: settings,
        library: library,
        processReader: () async => [],
        builtInCatalog: () async => jsonEncode({
          'versions': [data.version.toJson()],
        }),
        client: MockClient((_) async => http.Response('missing', 404)),
      );
      await service.load();
    });
    tester.view.physicalSize = const Size(1000, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        service.dispose();
        library.dispose();
        settings.dispose();
        tasks.dispose();
        await root.delete(recursive: true);
      });
    });
    return _VersionPageFixture(service, tasks, data.version, data.files);
  }

  Widget app() => TestApp(
    locale: const Locale('en'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: SteamVersionsPage(service: service, tasks: tasks),
  );
}
