import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/kernel/kernel_recovery_sheet.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

void main() {
  for (final confirm in [false, true]) {
    testWidgets(
      'old residual recovery requires target and confirmation: $confirm',
      (tester) async {
        late Directory temp, steam;
        late KernelService service;
        late SettingsStore settings;
        late TaskCenter tasks;
        late File target;
        await tester.runAsync(() async {
          temp = await Directory.systemTemp.createTemp('kernel-recovery-ui-');
          steam = await Directory(p.join(temp.path, 'Steam')).create();
          await File(p.join(steam.path, 'steam.exe')).writeAsString('fixture');
          final paths = AppPaths(p.join(temp.path, 'app'));
          await paths.initialize();
          settings = SettingsStore(paths);
          await settings.set('steamPath', steam.path);
          tasks = TaskCenter();
          service = KernelService(
            paths: paths,
            settings: settings,
            isSteamRunning: () async => false,
            client: MockClient((_) async => http.Response('[]', 200)),
          );
          await service.loadLocal();
          final source = File(
            p.join(service.backupDirectory, 'residual-old', 'midimap.dll'),
          );
          await source.parent.create(recursive: true);
          await source.writeAsString('old contents');
          target = File(p.join(steam.path, 'midimap.dll'));
          await target.writeAsString('current contents');
        });
        await tester.binding.setSurfaceSize(const Size(1200, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final texts = localizationsFor('en');
        Future<void> waitFor(Finder finder) async {
          for (var attempt = 0; attempt < 100; attempt++) {
            // Build the route before yielding to real filesystem work. A
            // loading spinner cannot settle until that work has completed.
            await tester.pump(const Duration(milliseconds: 100));
            if (finder.evaluate().isNotEmpty) {
              await tester.pump(const Duration(milliseconds: 400));
              return;
            }
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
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
              builder: (_, child) => flapp.StatusManager(child: child!),
              home: TestPage(
                child: Builder(
                  builder: (context) => ui.TonalButton(
                    label: 'Recovery fixture',
                    onPressed: () => showKernelRecoverySheet(
                      context: context,
                      service: service,
                      tasks: tasks,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Recovery fixture'));
          await waitFor(find.text(texts.kernelRecoveryResidual));
          await tester.runAsync(() async {
            await tester.tap(find.text(texts.kernelRecoveryResidual));
          });
          await waitFor(find.text(texts.kernelRecoveryOldBackup));
          expect(find.text(texts.kernelRecoveryOldBackup), findsOneWidget);
          expect(tasks.tasks, isEmpty);
          await tester.runAsync(() async {
            expect(await target.readAsString(), 'current contents');
            // The path is SelectableText; select the row through its title so
            // the pointer performs navigation rather than text selection.
            await tester.tap(find.text(texts.steamInstallationFolder));
          });
          await waitFor(find.text(texts.kernelRecoveryConfirmation));
          expect(find.text(texts.kernelRecoveryConfirmation), findsOneWidget);
          expect(find.text(steam.path).hitTestable(), findsOneWidget);
          expect(find.text('midimap.dll'), findsOneWidget);
          if (!confirm) {
            await tester.tap(
              find.byKey(const ValueKey('side-sheet-close')).last,
            );
            await tester.pumpAndSettle();
            expect(tasks.tasks, isEmpty);
            expect(
              await tester.runAsync(target.readAsString),
              'current contents',
            );
          } else {
            await tester.runAsync(() async {
              await tester.tap(
                find.byKey(const ValueKey('kernel-recovery-confirm')),
              );
            });
            await waitFor(find.text(texts.kernelRecoveryBeforeRestore));
            expect(tasks.tasks.single.status, TaskStatus.succeeded);
            expect(await tester.runAsync(target.readAsString), 'old contents');
            expect(
              find.text(texts.kernelRecoveryBeforeRestore),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          service.dispose();
          settings.dispose();
          tasks.dispose();
          await tester.runAsync(() => temp.delete(recursive: true));
        }
      },
    );
  }
}
