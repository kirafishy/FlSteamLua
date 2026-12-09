import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/patch_files_sheet.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

class _ObservedPatchingService extends PatchingService {
  _ObservedPatchingService({required super.paths, required super.settings});

  PatchFilesSnapshot? initialSnapshot;

  @override
  Future<PatchFilesSnapshot> inspectFiles(
    PatchTarget target,
    String installationId,
  ) async =>
      initialSnapshot ?? await super.inspectFiles(target, installationId);
}

void main() {
  late Directory temporary;
  late Directory game;
  late SettingsStore settings;
  late _ObservedPatchingService patching;
  late PatchTarget target;
  late TaskCenter tasks;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('patch-files-sheet-');
    game = await Directory(p.join(temporary.path, 'game')).create();
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    patching = _ObservedPatchingService(paths: paths, settings: settings);
    target = PatchTarget(appId: 123, directory: game.path, gameVersion: '100');
    tasks = TaskCenter();
  });

  tearDown(() async {
    tasks.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  Future<ManagedPatchInstallation> install(Map<String, String> files) async {
    final plan = await patching.prepareFiles(
      target,
      {
        for (final entry in files.entries)
          entry.key: Uint8List.fromList(utf8.encode(entry.value)),
      },
      downloadId: 'fixture',
      kind: 'v38',
    );
    return (await patching.executeInstall(plan)).installation;
  }

  Future<BuildContext> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext host;
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            host = context;
            return const TestPage(child: SizedBox.expand());
          },
        ),
      ),
    );
    return host;
  }

  Future<void> drain(WidgetTester tester, bool Function() completed) async {
    await tester.pump();
    for (var attempt = 0; attempt < 160 && !completed(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(completed(), isTrue, reason: 'File operation did not complete.');
    await tester.pumpAndSettle();
  }

  bool ready(WidgetTester tester) {
    final refresh = find.byKey(const ValueKey('patch-files-refresh'));
    return refresh.evaluate().isNotEmpty &&
        tester.widget<flapp.SideSheetHeaderButton>(refresh).onPressed != null;
  }

  Finder action(String kind, String path) =>
      find.byKey(ValueKey('patch-$kind-$path'));

  Future<void> confirm(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(ui.AlertDialog),
        matching: find.text(label),
      ),
    );
    await tester.pump();
  }

  testWidgets('restore requires confirmation and reapply updates file state', (
    tester,
  ) async {
    final launcher = File(p.join(game.path, 'launcher.exe'));
    final installed = (await tester.runAsync(() async {
      await launcher.writeAsString('original launcher');
      return install({
        'launcher.exe': 'patched launcher',
        'helper.dll': 'helper',
      });
    }))!;
    final host = await mount(tester);
    final closed = showPatchFilesSheet(
      host,
      service: patching,
      tasks: tasks,
      target: target,
      installation: installed,
    );
    await drain(tester, () => ready(tester));
    await tester.tap(action('restore', 'launcher.exe'));
    await drain(
      tester,
      () => find.byType(ui.AlertDialog).evaluate().isNotEmpty,
    );
    expect(tasks.tasks, isEmpty);
    expect(await tester.runAsync(launcher.readAsString), 'patched launcher');
    expect(
      tester.widget<IconButton>(action('restore', 'launcher.exe')).onPressed,
      isNull,
    );
    await confirm(tester, 'Cancel');
    await drain(tester, () => ready(tester));
    expect(tasks.tasks, isEmpty);
    expect(await tester.runAsync(launcher.readAsString), 'patched launcher');

    await tester.tap(action('restore', 'launcher.exe'));
    await drain(
      tester,
      () => find.byType(ui.AlertDialog).evaluate().isNotEmpty,
    );
    await confirm(tester, 'Confirm');
    await drain(tester, () => ready(tester));
    expect(await tester.runAsync(launcher.readAsString), 'original launcher');
    expect(find.text('Kept by your choice'), findsOneWidget);
    expect(tasks.tasks.single.status, TaskStatus.succeeded);
    expect(
      tester.widget<IconButton>(action('restore', 'launcher.exe')).onPressed,
      isNull,
    );

    await tester.tap(action('reapply', 'launcher.exe'));
    await drain(
      tester,
      () => find.byType(ui.AlertDialog).evaluate().isNotEmpty,
    );
    await confirm(tester, 'Confirm');
    await drain(tester, () => ready(tester));
    expect(await tester.runAsync(launcher.readAsString), 'patched launcher');
    expect(find.text('Kept by your choice'), findsNothing);
    expect(tasks.tasks, hasLength(2));
    expect(
      tasks.tasks.every((task) => task.status == TaskStatus.succeeded),
      isTrue,
    );
    expect(
      tester.widget<IconButton>(action('reapply', 'launcher.exe')).onPressed,
      isNull,
    );
    Navigator.of(host).pop();
    await tester.pumpAndSettle();
    await closed;
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'inspection is read-only and toolbar search finds lazy file rows',
    (tester) async {
      final installed = (await tester.runAsync(() async {
        final installed = await install({
          for (var index = 0; index < 100; index++)
            'resource-${index.toString().padLeft(3, '0')}.dll': 'patch-$index',
        });
        await File(p.join(game.path, 'resource-001.dll')).delete();
        await File(p.join(game.path, 'resource-099.dll'))
            .writeAsString('external');
        patching.initialSnapshot = await patching.inspectFiles(
          target,
          installed.id,
        );
        return installed;
      }))!;
      final host = await mount(tester);
      final closed = showPatchFilesSheet(
        host,
        service: patching,
        tasks: tasks,
        target: target,
        installation: installed,
      );
      await tester.pumpAndSettle();
      expect(find.text('Missing file'), findsOneWidget);
      expect(find.text('resource-099.dll'), findsNothing);
      expect(
        find.byType(ui.DecorationListItem).evaluate().length,
        lessThan(30),
      );
      expect(tasks.tasks, isEmpty);
      tester
          .widget<flapp.SideSheetScaffold>(find.byType(flapp.SideSheetScaffold))
          .searchState!
          .onSearch('resource-099');
      await tester.pumpAndSettle();
      expect(find.text('resource-099.dll'), findsOneWidget);
      expect(find.text('Modified externally'), findsOneWidget);
      expect(find.text('resource-001.dll'), findsNothing);
      expect(tasks.tasks, isEmpty);
      expect(
        await tester.runAsync(
          () => File(p.join(game.path, 'resource-099.dll')).readAsString(),
        ),
        'external',
      );
      Navigator.of(host).pop();
      await tester.pumpAndSettle();
      await closed;
      expect(tester.takeException(), isNull);
    },
  );
}
