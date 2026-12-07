import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_migration_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/library/game_card.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/migration_store.dart';

void main() {
  late Directory directory;
  late SettingsStore settings;
  late CloudService service;
  late TaskCenter tasks;
  late FixtureStore remote;
  late String destinationId;
  const games = [
    GameEntry(
      appId: 440,
      name: 'Alpha',
      coverUrl: 'https://fixture.invalid/440.png',
    ),
    GameEntry(
      appId: 570,
      name: 'Beta',
      coverUrl: 'https://fixture.invalid/570.png',
    ),
  ];

  Future<void> setup(WidgetTester tester) => tester
      .runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'cloud-remote-results-',
        );
        final paths = AppPaths(p.join(directory.path, 'app'));
        await paths.initialize();
        for (final game in games) {
          final digest = sha256.convert(utf8.encode(game.imageUrl));
          final file = File(paths.file('cache/covers/network-$digest.img'));
          await file.parent.create(recursive: true);
          await File('assets/branding/app.png').copy(file.path);
        }
        settings = SettingsStore(paths);
        await settings.set('language', 'en');
        await settings.set('steamPath', p.join(directory.path, 'steam'));
        tasks = TaskCenter();
        remote = FixtureStore();
        service = CloudService(
          paths: paths,
          settings: settings,
          configDirectory: p.join(directory.path, 'config'),
          remoteStore: remote,
          processReader: () async => [],
          credentialCodec: CredentialCodec(
            protect: (bytes) => bytes,
            unprotect: (bytes) => bytes,
          ),
        );
        await service.setSyncPath(p.join(directory.path, 'source'));
        destinationId = (await service.saveStorage(
          name: 'Destination',
          kind: 's3',
          values: {
            'endpoint': 'https://example.test',
            'bucket': 'fixture',
            'access_key_id': 'fixture',
            'secret_access_key': 'fixture',
          },
        )).id;
      })
      .then((_) {});

  Future<void> cleanup(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await service.shutdown();
      service.dispose();
      settings.dispose();
      tasks.dispose();
      await directory.delete(recursive: true);
    });
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  Future<void> settleIO(WidgetTester tester) async {
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (i >= 10 && !tester.binding.hasScheduledFrame) return;
    }
    fail('Remote page operation exceeded the bounded IO pump');
  }

  Future<void> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: ui.StatusManager(
          child: CloudMigrationPage(
            service: service,
            tasks: tasks,
            games: games,
          ),
        ),
      ),
    );
    await settleIO(tester);
  }

  testWidgets('partial migration retains retry results and fails its task', (
    tester,
  ) async {
    await setup(tester);
    try {
      await tester.runAsync(() async {
        final first = File(p.join(service.syncPath, '123', '440', 'first'));
        await first.parent.create(recursive: true);
        await first.writeAsBytes([1]);
        await File(p.join(first.parent.path, 'second')).writeAsBytes([2]);
        remote.failWrite = '123/440/first';
      });
      await openPage(tester);
      expect(find.byType(ui.CommonSwitch), findsNothing);
      expect(find.byType(ui.FormRow), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cloud-migration-start')));
      await settleIO(tester);
      expect(
        find.byKey(const ValueKey('cloud-confirm-operation')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('cloud-confirm-operation')));
      await settleIO(tester);

      expect(tasks.tasks.first.title, 'Storage migration');
      expect(tasks.tasks.first.status, TaskStatus.failed);
      expect(tasks.tasks.first.logs.last, 'Completed 1 · Skipped 0 · Failed 1');
      expect(find.text('Retry failed items'), findsOneWidget);
      expect(remote.files['123/440/second'], [2]);
      expect(remote.files.containsKey('123/440/first'), isFalse);
      expect(find.text('Activate destination storage'), findsNothing);
      expect(service.activeStorageId, isNot(destinationId));
      await tester.tap(find.byKey(const ValueKey('cloud-migration-retry')));
      await settleIO(tester);
      await tester.tap(find.byKey(const ValueKey('cloud-confirm-operation')));
      await settleIO(tester);
      expect(tasks.tasks.first.status, TaskStatus.succeeded);
      expect(remote.files['123/440/first'], [1]);
      expect(
        find.byKey(const ValueKey('cloud-migration-activate')),
        findsOneWidget,
      );
      expect(service.activeStorageId, isNot(destinationId));
      expect(tester.takeException(), isNull);
    } finally {
      await cleanup(tester);
    }
  });

  testWidgets(
    'scans automatically with cover selection, name search and side-by-side storage swapping',
    (tester) async {
      await setup(tester);
      try {
        await tester.runAsync(() async {
          for (final path in [
            '123/440/save',
            '456/570/save',
            '123/0/stats.json',
          ]) {
            final file = File(p.join(service.syncPath, p.fromUri(path)));
            await file.parent.create(recursive: true);
            await file.writeAsString('source');
          }
          remote.files['999/570/cloud-save'] = [1];
        });
        await openPage(tester);
        expect(find.text('Selected 3 / 3'), findsOneWidget);
        expect(find.byType(GameCoverImage), findsNWidgets(2));
        expect(find.byType(ui.FormRow), findsNothing);
        expect(find.byType(ui.FormPage), findsNothing);
        expect(find.byType(ui.CommonSwitch), findsNothing);
        expect(find.byKey(const ValueKey('scaffold-title-menu')), findsNothing);
        final confirmFinder = find.byKey(
          const ValueKey('cloud-migration-start'),
        );
        final confirm = tester.widget<ui.DashboardIconButton>(confirmFinder);
        expect(confirm.glyph, ui.AppGlyphs.check);
        expect(confirm.selected, isTrue);
        expect(confirm.onPressed, isNotNull);
        final confirmGroup = find.byKey(
          const ValueKey('cloud-migration-confirm-group'),
        );
        expect(
          tester
              .widget<ui.CommonScaffold>(find.byType(ui.CommonScaffold))
              .trailingAction,
          same(tester.widget(confirmGroup)),
        );
        expect(
          find.ancestor(
            of: confirmFinder,
            matching: find.byType(ui.CommonToolbarGroup),
          ),
          findsOneWidget,
        );
        expect(tester.getTopLeft(confirmFinder).dy, lessThan(72));
        final sourceCard = find.byKey(const ValueKey('cloud-migration-source'));
        final destinationCard = find.byKey(
          const ValueKey('cloud-migration-destination'),
        );
        expect(
          tester.getTopLeft(sourceCard).dy,
          tester.getTopLeft(destinationCard).dy,
        );
        expect(tester.getSize(sourceCard), tester.getSize(destinationCard));
        tester
            .widget<ui.CommonScaffold>(find.byType(ui.CommonScaffold))
            .searchState!
            .onSearch('Beta');
        await tester.pumpAndSettle();
        expect(find.text('Beta'), findsOneWidget);
        expect(find.text('Alpha'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('cloud-migration-clear')));
        await tester.pumpAndSettle();
        expect(find.text('Selected 0 / 3'), findsOneWidget);
        expect(
          tester.widget<ui.DashboardIconButton>(confirmFinder).onPressed,
          isNull,
        );
        await tester.tap(
          find.byKey(const ValueKey('cloud-migration-select-all')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Selected 1 / 3'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('cloud-migration-swap')));
        await settleIO(tester);
        expect(
          find.byKey(const ValueKey('cloud-migration-game-999/570')),
          findsOneWidget,
        );
        expect(find.text('Selected 1 / 1'), findsOneWidget);
        expect(service.activeStorageId, isNot(destinationId));
        expect(tester.takeException(), isNull);
      } finally {
        await cleanup(tester);
      }
    },
  );

  testWidgets('storage cards open a side selector and keep their content', (
    tester,
  ) async {
    await setup(tester);
    try {
      final thirdId = (await tester.runAsync(
        () => service.saveStorage(
          name: 'Another destination',
          kind: 'folder',
          values: {'folder': p.join(directory.path, 'another')},
        ),
      ))!.id;
      await tester.runAsync(() async {
        final file = File(p.join(service.syncPath, '123', '440', 'first'));
        await file.parent.create(recursive: true);
        await file.writeAsBytes([1]);
        final other = File(
          p.join(directory.path, 'another', '456', '570', 'save'),
        );
        await other.parent.create(recursive: true);
        await other.writeAsBytes([2]);
      });
      await openPage(tester);
      final source = find.byKey(const ValueKey('cloud-migration-source'));
      final destination = find.byKey(
        const ValueKey('cloud-migration-destination'),
      );
      expect(
        find.ancestor(
          of: destination,
          matching: find.byType(ui.CommonPopupBox),
        ),
        findsNothing,
      );
      await tester.tap(destination);
      await tester.pumpAndSettle();
      final sheet = find.byType(ui.SideSheetScaffold);
      expect(sheet, findsOneWidget);
      expect(find.byType(ui.CommonPopupMenu), findsNothing);
      expect(
        find.descendant(of: destination, matching: find.text('Destination')),
        findsOneWidget,
      );
      expect(tester.widget<ui.CommonCard>(destination).onPressed, isNotNull);
      final selected = find.byKey(
        ValueKey('cloud-migration-storage-$destinationId'),
      );
      expect(
        find.descendant(of: selected, matching: find.byType(ui.SelectionCheck)),
        findsOneWidget,
      );
      final sourceOption = find.byKey(
        const ValueKey('cloud-migration-storage-current'),
      );
      expect(
        tester.widget<ui.DecorationListItem>(sourceOption).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(find.byType(ui.SideSheetScaffold), findsNothing);
      expect(
        find.descendant(of: destination, matching: find.text('Destination')),
        findsOneWidget,
      );
      final scans = tasks.tasks.length;
      await tester.tap(destination);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('cloud-migration-storage-$thirdId')),
      );
      await settleIO(tester);
      expect(find.byType(ui.SideSheetScaffold), findsNothing);
      expect(tasks.tasks.length, scans);
      expect(
        find.descendant(
          of: destination,
          matching: find.text('Another destination'),
        ),
        findsOneWidget,
      );
      await tester.tap(destination);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('cloud-migration-storage-$destinationId')),
      );
      await settleIO(tester);
      await tester.tap(source);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('cloud-migration-storage-$thirdId')),
      );
      await settleIO(tester);
      expect(find.byType(ui.SideSheetScaffold), findsNothing);
      expect(
        find.byKey(const ValueKey('cloud-migration-game-456/570')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cloud-migration-game-123/440')),
        findsNothing,
      );
      expect(service.activeStorageId, 'current');
      expect(tester.takeException(), isNull);
    } finally {
      await cleanup(tester);
    }
  });

  testWidgets('scan failure uses shared feedback without an inline error box', (
    tester,
  ) async {
    await setup(tester);
    try {
      remote.failList = '';
      await openPage(tester);
      await tester.tap(find.byKey(const ValueKey('cloud-migration-swap')));
      await settleIO(tester);
      final texts = AppLocalizations.of(
        tester.element(find.byType(CloudMigrationPage)),
      );
      expect(tasks.tasks.first.status, TaskStatus.failed);
      expect(tasks.tasks.first.error, isNotNull);
      expect(find.text(texts.cloudMigrationScanFailed), findsOneWidget);
      expect(find.text(texts.remoteOperationFailedHint), findsOneWidget);
      expect(find.byType(ui.CommonNotice), findsNothing);
      expect(find.textContaining('incomplete page'), findsNothing);
      remote.failList = null;
      await tester.tap(find.widgetWithText(ui.TonalButton, texts.refresh));
      await settleIO(tester);
      expect(tasks.tasks.first.status, TaskStatus.succeeded);
      expect(find.text(texts.cloudMigrationScanFailed), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await cleanup(tester);
    }
  });

  testWidgets(
    'cancelled copy retains completed files and can retry the unfinished files',
    (tester) async {
      await setup(tester);
      try {
        await tester.runAsync(() async {
          for (final name in ['first', 'second']) {
            final file = File(p.join(service.syncPath, '123', '440', name));
            await file.parent.create(recursive: true);
            await file.writeAsBytes([1]);
          }
          remote.onWrite = (_) => tasks.cancel(tasks.tasks.first.id);
        });
        await openPage(tester);
        await tester.tap(find.byKey(const ValueKey('cloud-migration-start')));
        await settleIO(tester);
        await tester.tap(find.byKey(const ValueKey('cloud-confirm-operation')));
        await settleIO(tester);
        expect(tasks.tasks.first.status, TaskStatus.cancelled);
        expect(remote.files, hasLength(1));
        expect(
          find.byKey(const ValueKey('cloud-migration-retry')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('cloud-migration-activate')),
          findsNothing,
        );
        remote.onWrite = null;
        await tester.tap(find.byKey(const ValueKey('cloud-migration-retry')));
        await settleIO(tester);
        await tester.tap(find.byKey(const ValueKey('cloud-confirm-operation')));
        await settleIO(tester);
        expect(tasks.tasks.first.status, TaskStatus.succeeded);
        expect(remote.files, hasLength(2));
        await tester.runAsync(() async {
          expect(
            await File(
              p.join(service.syncPath, '123', '440', 'first'),
            ).readAsBytes(),
            [1],
          );
          expect(
            await File(
              p.join(service.syncPath, '123', '440', 'second'),
            ).readAsBytes(),
            [1],
          );
        });
        expect(service.activeStorageId, isNot(destinationId));
        expect(tester.takeException(), isNull);
      } finally {
        await cleanup(tester);
      }
    },
  );
}
