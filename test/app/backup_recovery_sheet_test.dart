import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/data_management_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('data management exposes file, kernel and cloud recovery', (
    tester,
  ) async {
    late Directory directory;
    late AppServices services;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('recovery-hub-');
      services = AppServices(AppPaths(directory.path));
      await services.paths.initialize();
      await services.settings.set('language', 'en');
      await services.lanTransfer.shutdown();
    });
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final texts = localizationsFor('en');
    Future<void> waitFor(Finder finder) async {
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        if (finder.evaluate().isNotEmpty) return;
      }
      expect(finder, findsWidgets);
    }

    try {
      await tester.pumpWidget(
        TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          theme: appui.buildAppTheme(),
          home: DataManagementPage(services: services),
        ),
      );
      await waitFor(find.text('0 files'));
      await tester.tap(find.byKey(const ValueKey('operation-backup-recovery')));
      await tester.pumpAndSettle();
      expect(find.text(texts.operationBackupRecovery), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recover-files')));
      await waitFor(find.text(texts.fileRecoveryEmpty));
      Navigator.of(tester.element(find.text(texts.fileRecoveryEmpty))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('recover-kernel-data')));
      await waitFor(find.text(texts.kernelRecoveryHistory));
      Navigator.of(tester.element(find.text(texts.kernelRecoveryHistory)))
          .pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('recover-cloud-data')));
      await tester.pumpAndSettle();
      expect(find.text(texts.cloudMigrationBackups), findsOneWidget);
      expect(find.text(texts.cloudPluginBackups), findsOneWidget);
      expect(services.tasks.tasks, isEmpty);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await services.shutdown();
        services.dispose();
        await directory.delete(recursive: true);
      });
    }
  });
}
