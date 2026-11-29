import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/library/local_game_picker.dart';
import 'package:fl_steam_lua/features/patching/emulator_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_config.dart';
import 'package:fl_steam_lua/features/patching/goldberg_page.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Emulator extends EmulatorService {
  _Emulator({required super.paths, required super.patching});

  @override
  Future<List<String>> deploymentTargets(
    String gameDirectory, {
    TaskContext? context,
  }) async => [
    p.join('Binaries', 'Win64', 'steam_api64.dll'),
    p.join('Tools', 'steam_api.dll'),
  ];

  @override
  Future<String?> installedVersion() async => 'cached-test';
}

void main() {
  testWidgets('Goldberg separates cached state and uses configuration forms', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(760, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Directory temporary;
    late AppPaths paths;
    late SettingsStore settings;
    late PatchingService patching;
    late GameEntry game;
    await tester.runAsync(() async {
      temporary = await Directory.systemTemp.createTemp('goldberg-page-');
      paths = AppPaths(p.join(temporary.path, 'app'));
      await paths.initialize();
      settings = SettingsStore(paths);
      patching = PatchingService(paths: paths, settings: settings);
      final library = Directory(p.join(temporary.path, 'library'));
      final directory = await Directory(
        p.join(library.path, 'steamapps', 'common', 'Game'),
      ).create(recursive: true);
      await File(
        p.join(library.path, 'steamapps', 'appmanifest_123.acf'),
      ).writeAsString(
        '"AppState" { "appid" "123" "installdir" "Game" "buildid" "100" }',
      );
      game = GameEntry(
        appId: 123,
        name: 'Game',
        installPath: directory.path,
        libraryPath: library.path,
        isInstalled: true,
      );
    });
    final tasks = TaskCenter();
    final emulator = _Emulator(paths: paths, patching: patching);
    addTearDown(() async {
      emulator.close();
      settings.dispose();
      tasks.dispose();
      await temporary.delete(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) => LocalGameCatalog(games: [game], child: child!),
        home: GoldbergPage(
          paths: paths,
          settings: settings,
          tasks: tasks,
          game: game,
          patching: patching,
          emulator: emulator,
          goldberg: GoldbergConfigService(patching),
        ),
      ),
    );
    for (
      var attempt = 0;
      attempt < 50 && find.text('Downloaded: cached-test').evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Downloaded: cached-test'), findsOneWidget);
    expect(find.text('Not deployed to this game'), findsOneWidget);
    await tester.ensureVisible(find.text('Configuration location'));
    await tester.tap(find.text('Configuration location'));
    await tester.pumpAndSettle();
    expect(find.text(p.join('Tools', 'steam_settings')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Edit'));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.byType(ui.FormPage), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('goldberg-app-id')),
      '456',
    );
    await tester.tap(find.byTooltip('Choose a local game'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('game-picker-123')));
    await tester.pumpAndSettle();
    final appIdField = find.descendant(
      of: find.byKey(const ValueKey('goldberg-app-id')),
      matching: find.byType(TextFormField),
    );
    expect(tester.widget<TextFormField>(appIdField).controller!.text, '123');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Deploy to this game'));
    await tester.tap(find.text('Deploy to this game'));
    for (
      var attempt = 0;
      attempt < 50 &&
          find.text('Goldberg deployment targets').evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Goldberg deployment targets'), findsOneWidget);
    expect(find.byType(ui.CommonCheckBox), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(() => patching.installedPatches(game.installPath!)),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
