import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_recovery_sheet.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

void main() {
  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 250 && !ready(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
    await tester.pumpAndSettle();
  }

  for (final confirm in [false, true]) {
    testWidgets(
      'legacy plugin recovery shows explicit target and handles confirmation: $confirm',
      (tester) async {
        late Directory root;
        late SettingsStore settings;
        late CloudService service;
        late File target;
        final tasks = TaskCenter();
        await tester.runAsync(() async {
          root = await Directory.systemTemp.createTemp('cloud-recovery-sheet-');
          final paths = AppPaths(p.join(root.path, 'app'));
          await paths.initialize();
          settings = SettingsStore(paths);
          final steam = await Directory(p.join(root.path, 'Steam')).create();
          await settings.set('steamPath', steam.path);
          service = CloudService(
            paths: paths,
            settings: settings,
            configDirectory: p.join(root.path, 'config'),
            processReader: () async => [],
          );
          await service.setSyncPath(p.join(root.path, 'saves'));
          target = File(p.join(steam.path, 'cloud_redirect.dll'));
          await target.writeAsBytes([77, 90, 1]);
          final backup = File(paths.file('backups/cloud-dll/older.dll'));
          await backup.parent.create(recursive: true);
          await backup.writeAsBytes([77, 90, 2]);
        });
        await tester.binding.setSurfaceSize(const Size(1200, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final texts = localizationsFor('en');
        try {
          await tester.pumpWidget(
            TestApp(
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: appLocalizationsDelegates,
              theme: appui.buildAppTheme(),
              home: Builder(
                builder: (context) => ui.TonalButton(
                  label: 'History',
                  onPressed: () => showCloudPluginBackupsSheet(
                    context,
                    service: service,
                    tasks: tasks,
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('History'));
          await tester.pump();
          await waitFor(
            tester,
            () => find
                .byWidgetPredicate(
                  (widget) =>
                      widget is ui.NullStatusSwitcher && !widget.isLoading,
                )
                .evaluate()
                .isNotEmpty,
          );
          final row = find.byType(ui.DecorationListItem);
          expect(row, findsOneWidget);
          await tester.runAsync(() => tester.tap(row));
          await tester.pump();
          await waitFor(
            tester,
            () => find
                .byKey(const ValueKey('cloud-confirm-operation'))
                .evaluate()
                .isNotEmpty,
          );
          expect(find.text(target.path), findsOneWidget);
          expect(
            find.textContaining(texts.cloudRecoveryLegacyPlugin),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('cloud-confirm-operation')),
            findsOneWidget,
          );
          if (confirm) {
            await tester.tap(
              find.byKey(const ValueKey('cloud-confirm-operation')),
            );
            await tester.pump();
            await waitFor(
              tester,
              () =>
                  tasks.tasks.isNotEmpty &&
                  tasks.runningCount == 0 &&
                  find.byType(ui.DecorationListItem).evaluate().length == 2 &&
                  find
                      .byWidgetPredicate(
                        (widget) =>
                            widget is ui.NullStatusSwitcher &&
                            !widget.isLoading,
                      )
                      .evaluate()
                      .isNotEmpty,
            );
            expect(tasks.tasks.single.status, TaskStatus.succeeded);
            expect(await tester.runAsync(target.readAsBytes), [77, 90, 2]);
            expect(find.byType(ui.DecorationListItem), findsNWidgets(2));
          } else {
            await tester.tap(find.text(texts.cancel));
            await tester.pumpAndSettle();
            expect(tasks.tasks, isEmpty);
            expect(await tester.runAsync(target.readAsBytes), [77, 90, 1]);
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            await service.shutdown();
            service.dispose();
            settings.dispose();
            await root.delete(recursive: true);
          });
          tasks.dispose();
        }
      },
    );
  }
}
