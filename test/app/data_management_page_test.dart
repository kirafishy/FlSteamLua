import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/data_management_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _StorageLanService extends LanTransferService {
  _StorageLanService({
    required super.paths,
    required super.settings,
    required super.library,
    required super.tasks,
  });

  int clears = 0;

  @override
  Future<({int bytes, int files})> chunkCacheStats() async =>
      (bytes: 0, files: 0);

  @override
  Future<void> clearChunkCache() async {
    clears++;
  }
}

class _StorageServices extends AppServices {
  _StorageServices(super.paths) {
    _lan = _StorageLanService(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
    );
  }

  late final _StorageLanService _lan;

  @override
  _StorageLanService get lanTransfer => _lan;

  @override
  void dispose() {
    super.lanTransfer.dispose();
    super.dispose();
  }
}

void main() {
  testWidgets('data management shows total and percentage breakdown', (
    tester,
  ) async {
    late Directory directory;
    late AppServices services;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('flsteam-data-ui-');
      services = AppServices(AppPaths(p.join(directory.path, 'app')));
      await services.paths.initialize();
      await services.settings.set('language', 'en');
      final cache = File(services.paths.file('cache/sample.bin'));
      await cache.parent.create(recursive: true);
      await cache.writeAsBytes(List.filled(2048, 1));
      final data = File(services.paths.file('data/sample.bin'));
      await data.writeAsBytes(List.filled(1024, 2));
      final backup = File(
        services.paths.file('kernel-packages/backup/snapshot/core.dll'),
      );
      await backup.parent.create(recursive: true);
      await backup.writeAsBytes(List.filled(1024, 3));
      final package = File(
        services.paths.file('kernel-packages/packages/core.zip'),
      );
      await package.parent.create(recursive: true);
      await package.writeAsBytes(List.filled(8192, 4));
      await services.lanTransfer.shutdown();
    });
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: ui.buildAppTheme(),
          home: DataManagementPage(services: services),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 &&
            find.text('Calculating storage usage').evaluate().isNotEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Storage usage'), findsOneWidget);
      expect(find.text('Storage locations'), findsOneWidget);
      expect(find.text('Cleanup'), findsOneWidget);
      expect(find.text('50%'), findsWidgets);
      expect(find.text('25%'), findsWidgets);
      expect(find.text('4.00 KB'), findsOneWidget);
      expect(find.text('3 files'), findsOneWidget);
      expect(find.byKey(const ValueKey('storage-location-cache')), findsOne);
      expect(find.byKey(const ValueKey('storage-location-data')), findsOne);
      final backupRow = find.byKey(
        const ValueKey('storage-location-kernel-backups'),
      );
      expect(backupRow, findsOneWidget);
      expect(
        find.descendant(
          of: backupRow,
          matching: find.text(localizationsFor('en').kernelOperationBackups),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: backupRow,
          matching: find.byType(ui.CommonPopupBox),
        ),
        findsNothing,
      );
      expect(
        tester.widget<ui.DecorationListItem>(backupRow).onPressed,
        isNotNull,
      );
      expect(
        find.descendant(
          of: backupRow,
          matching: find.textContaining(
            services.paths.file(p.join('kernel-packages', 'backup')),
          ),
        ),
        findsOneWidget,
      );
      expect(appStorageDirectories, isNot(contains('kernel-backups')));

      void expectStorageLayout() {
        final overview = find.ancestor(
          of: find.text('Storage usage'),
          matching: find.byType(ui.CommonCard),
        );
        final content = find.byWidget(
          tester.widget<ui.CommonCard>(overview).child,
        );
        final bar = find.byKey(const ValueKey('storage-usage-bar'));
        double valueRight(String name, String value) => tester
            .getTopRight(
              find.descendant(
                of: find.byKey(ValueKey('storage-location-$name')),
                matching: find.text(value),
              ),
            )
            .dx;
        expect(
          {
            'bar width': tester.getSize(bar).width,
            'number column offset':
                valueRight('cache', '50%') - valueRight('data', '25%'),
          },
          {
            'bar width': closeTo(tester.getSize(content).width, .01),
            'number column offset': closeTo(0, .01),
          },
        );
        expect(tester.takeException(), isNull);
      }

      expectStorageLayout();
      tester.view.physicalSize = const Size(600, 900);
      await tester.pump();
      expectStorageLayout();

      final clear = find.byWidgetPredicate(
        (widget) =>
            widget is ui.TonalButton &&
            widget.label.startsWith('Clear cache ·'),
      );
      await tester.scrollUntilVisible(clear, 400);
      await Scrollable.ensureVisible(tester.element(clear), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining(
          'Resuming these transfers will require retransmission.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Confirm'));
      await tester.pump();
      for (
        var attempt = 0;
        attempt < 50 && services.tasks.runningCount > 0;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(services.tasks.tasks.first.status, TaskStatus.failed);
      expect(services.tasks.tasks.first.error.toString(), contains('closed'));
      expect(
        await tester.runAsync(
          () => File(services.paths.file('cache/sample.bin')).exists(),
        ),
        isTrue,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      services.dispose();
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });

  testWidgets('clearing cache preserves counted kernel operation backups', (
    tester,
  ) async {
    late Directory directory;
    late _StorageServices services;
    late File backup;
    late File cache;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp(
        'flsteam-kernel-backups-',
      );
      services = _StorageServices(AppPaths(p.join(directory.path, 'app')));
      await services.paths.initialize();
      cache = File(services.paths.file('cache/temporary.bin'));
      await cache.writeAsBytes(List.filled(2048, 1));
      backup = File(
        services.paths.file('kernel-packages/backup/fixture/core.dll'),
      );
      await backup.parent.create(recursive: true);
      await backup.writeAsBytes(List.filled(1024, 2));
    });
    await tester.binding.setSurfaceSize(const Size(1100, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: ui.buildAppTheme(),
          home: DataManagementPage(services: services),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 &&
            find.text('Calculating storage usage').evaluate().isNotEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final clear = find.byWidgetPredicate(
        (widget) =>
            widget is ui.TonalButton &&
            widget.label.startsWith('Clear cache ·'),
      );
      await tester.scrollUntilVisible(clear, 400);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Confirm'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      for (
        var attempt = 0;
        attempt < 100 && services.tasks.runningCount > 0;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pump();
      for (
        var attempt = 0;
        attempt < 100 &&
            find.text('Calculating storage usage').evaluate().isNotEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(services.lanTransfer.clears, 1);
      expect(services.tasks.tasks.single.status, TaskStatus.succeeded);
      expect(await tester.runAsync(cache.exists), isFalse);
      expect(await tester.runAsync(backup.readAsBytes), List.filled(1024, 2));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      services.dispose();
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });

  for (final scenario in [
    'nonempty destination',
    'same as downloads',
    'inside downloads',
    'contains downloads',
  ]) {
    testWidgets('restoring cache rejects a $scenario', (tester) async {
      late Directory directory;
      late AppServices services;
      late String source;
      late String destination;
      File? document;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'flsteam-storage-location-ui-',
        );
        services = AppServices(AppPaths(p.join(directory.path, 'app')));
        await services.paths.initialize();
        await services.settings.set('language', 'en');
        source = p.join(directory.path, 'current-cache');
        await Directory(source).create();
        destination = p.join(services.paths.root, 'cache');
        await services.settings.setStorageLocation('cache', source);
        if (scenario == 'nonempty destination') {
          document = File(p.join(destination, 'report.txt'));
          await document!.writeAsString('user data');
        } else {
          final downloads = switch (scenario) {
            'same as downloads' => destination,
            'inside downloads' => p.dirname(destination),
            _ => p.join(destination, 'downloads'),
          };
          await Directory(downloads).create(recursive: true);
          await services.settings.setStorageLocation('downloads', downloads);
        }
        await services.lanTransfer.shutdown();
      });
      tester.view.physicalSize = const Size(1100, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      try {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            theme: ui.buildAppTheme(),
            home: ui.StatusManager(
              child: DataManagementPage(services: services),
            ),
          ),
        );
        for (
          var attempt = 0;
          attempt < 50 &&
              find.text('Calculating storage usage').evaluate().isNotEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        final texts = localizationsFor('en');
        final cacheRow = find.byKey(const ValueKey('storage-location-cache'));
        await tester.ensureVisible(cacheRow);
        await tester.tap(
          find.descendant(of: cacheRow, matching: find.byTooltip(texts.manage)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text(texts.restoreDefault));
        // Popup actions run after the return animation completes.
        await tester.pumpAndSettle();
        final error = scenario == 'nonempty destination'
            ? texts.chooseEmptyStorageFolder
            : texts.chooseSeparateStorageFolder;
        for (
          var attempt = 0;
          attempt < 50 && find.text(error).evaluate().isEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 450));

        expect(find.text(error), findsOneWidget);
        expect(find.byType(ui.CommonDialog), findsNothing);
        expect(services.paths.storageLocation('cache'), source);
        expect(services.settings.storageLocations['cache'], source);
        expect(services.tasks.tasks, isEmpty);
        expect(await tester.runAsync(() => Directory(source).exists()), isTrue);
        if (document != null) {
          expect(
            await tester.runAsync(() => document!.readAsString()),
            'user data',
          );
        }
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        services.dispose();
        await tester.runAsync(() => directory.delete(recursive: true));
      }
    });
  }
}
