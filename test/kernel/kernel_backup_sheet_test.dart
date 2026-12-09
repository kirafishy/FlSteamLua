import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/kernel/kernel_backup_sheet.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _BackupService extends KernelService {
  _BackupService({required super.paths, required super.settings});

  final values = <KernelBackup>[];
  final deleted = <String>[];
  final selectedLimits = <int>[];
  var limit = 10;
  var pruneCalls = 0;
  Completer<void>? deletion;

  @override
  List<KernelBackup> get backups => List.unmodifiable(values);

  @override
  int get backupRetentionCount => limit;

  @override
  Future<void> setBackupRetentionCount(int value) async {
    selectedLimits.add(value);
    limit = value;
    notifyListeners();
  }

  @override
  Future<int> pruneBackups() async {
    pruneCalls++;
    values.removeWhere((backup) => backup.id == 'older');
    notifyListeners();
    return 1;
  }

  @override
  Future<void> deleteBackup(String id) async {
    deleted.add(id);
    await deletion?.future;
    values.removeWhere((backup) => backup.id == id);
    notifyListeners();
  }
}

KernelBackup _backup(String id, {bool protected = false}) => KernelBackup(
  id: id,
  createdAt: DateTime(2026, 11, 27, 12),
  reason: 'Backup $id',
  files: const ['OpenSteamTool.dll'],
  protectedFromCleanup: protected,
);

void main() {
  late Directory directory;
  late SettingsStore settings;
  late _BackupService service;
  KernelBackup? selectedBackup;
  final texts = localizationsFor('en');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('kernel-backup-sheet-');
    final paths = AppPaths(directory.path);
    settings = SettingsStore(paths);
    service = _BackupService(paths: paths, settings: settings);
    selectedBackup = null;
  });

  tearDown(() async {
    service.dispose();
    settings.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: appui.buildAppTheme(),
        builder: (_, child) => flapp.StatusManager(child: child!),
        home: TestPage(
          child: Builder(
            builder: (context) => ui.TonalButton(
              label: 'Open backup fixture',
              onPressed: () async {
                selectedBackup = await showKernelBackupSheet(
                  context: context,
                  service: service,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open backup fixture'));
    await tester.pumpAndSettle();
  }

  testWidgets('empty backup sheet can change retention without pruning', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(ui.NullStatus), findsOneWidget);
    expect(find.text(texts.kernelBackupKeepCount(10)), findsOneWidget);
    expect(
      tester
          .widget<flapp.SideSheetHeaderButton>(
            find.byKey(const ValueKey('prune-kernel-backups')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('kernel-backup-retention')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(texts.kernelBackupKeepCount(20)));
    await tester.pumpAndSettle();
    expect(service.selectedLimits, [20]);
    expect(service.pruneCalls, 0);
    expect(find.text(texts.kernelBackupKeepCount(20)), findsOneWidget);
    expect(find.text(texts.kernelBackupRetentionSaved), findsOneWidget);
    expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pruning requires confirmation and retains protected backup', (
    tester,
  ) async {
    service.limit = 1;
    service.values.addAll([
      _backup('latest'),
      _backup('older'),
      _backup('failed', protected: true),
    ]);
    await open(tester);
    expect(find.text(texts.kernelBackupProtected), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('prune-kernel-backups')));
    await tester.pumpAndSettle();
    expect(find.text(texts.kernelBackupPruneConfirmation(1)), findsOneWidget);
    expect(service.pruneCalls, 0);
    await tester.tap(find.text(texts.cancel));
    await tester.pumpAndSettle();
    expect(service.pruneCalls, 0);
    expect(find.text('Backup older'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('prune-kernel-backups')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(texts.confirm));
    await tester.pumpAndSettle();
    expect(service.pruneCalls, 1);
    expect(find.text('Backup older'), findsNothing);
    expect(find.text('Backup latest'), findsOneWidget);
    expect(find.text('Backup failed'), findsOneWidget);
    expect(find.text(texts.kernelBackupPruned(1)), findsOneWidget);
    expect(selectedBackup, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('manual deletion confirms, prevents overlap and closes the gap', (
    tester,
  ) async {
    final remaining = _backup('latest');
    service.values.addAll([_backup('failed', protected: true), remaining]);
    await open(tester);
    final delete = find.byKey(const ValueKey('delete-kernel-backup-failed'));
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(texts.kernelBackupDeleteConfirmation),
      findsOneWidget,
    );
    await tester.tap(find.text(texts.cancel));
    await tester.pumpAndSettle();
    expect(service.deleted, isEmpty);

    final before = tester.getTopLeft(find.text('Backup latest'));
    service.deletion = Completer<void>();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text(texts.confirm));
    await tester.pumpAndSettle();
    expect(service.deleted, ['failed']);
    expect(tester.widget<IconButton>(delete).onPressed, isNull);
    expect(
      tester
          .widget<flapp.SideSheetHeaderButton>(
            find.byKey(const ValueKey('kernel-backup-retention')),
          )
          .onPressed,
      isNull,
    );
    service.deletion!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Backup failed'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Backup latest')).dy,
      lessThan(before.dy),
    );
    expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);

    await tester.tap(find.text('Backup latest'));
    await tester.pumpAndSettle();
    expect(selectedBackup, same(remaining));
    expect(find.byType(flapp.SideSheetScaffold), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
