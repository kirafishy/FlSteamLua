import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/game_file_verification.dart';
import 'package:fl_steam_lua/features/patching/game_file_verification_page.dart';
import 'package:fl_steam_lua/features/tools/tools_service.dart';
import 'package:fl_steam_lua/l10n/app_localizations.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureVerificationService extends GameFileVerificationService {
  _FixtureVerificationService(ToolsService tools) : super(tools: tools);

  late final GameFileVerificationResult result = GameFileVerificationResult(
    files: [
      for (var index = 0; index < 5000; index++)
        GameFileCheck(
          path: 'folder/file_$index.bin',
          state: GameFileState.unverified,
          actualSize: index,
        ),
    ],
    warnings: const [
      'Manifest comparison is unavailable; showing a file inventory only.',
    ],
    depotCount: 1,
    manifestCount: 0,
  );

  @override
  Future<GameFileVerificationResult> verify(
    GameEntry game, {
    TaskContext? context,
  }) async => result;
}

class _CancelledVerificationService extends GameFileVerificationService {
  _CancelledVerificationService(ToolsService tools) : super(tools: tools);

  @override
  Future<GameFileVerificationResult> verify(
    GameEntry game, {
    TaskContext? context,
  }) async => throw const TaskCancelled();
}

void main() {
  testWidgets('large verification results render through a lazy sliver', (
    tester,
  ) async {
    final temporary = Directory.systemTemp.createTempSync(
      'flsteam-verification-page-',
    );
    final paths = AppPaths(temporary.path);
    final settings = SettingsStore(paths);
    final tools = ToolsService(paths: paths, settings: settings);
    final tasks = TaskCenter();
    final service = _FixtureVerificationService(tools);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: ui.buildAppTheme(),
          home: GameFileVerificationPage(
            game: const GameEntry(
              appId: 123,
              name: 'Large fixture',
              installPath: r'C:\FixtureGame',
              isInstalled: true,
            ),
            tools: tools,
            tasks: tasks,
            verificationService: service,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Start verification'), findsOneWidget);
      await tester.tap(find.text('Start verification'));
      for (var attempt = 0; attempt < 10; attempt++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('Verification results').evaluate().isNotEmpty) break;
      }

      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(SliverList), findsOneWidget);
      expect(
        find.byType(ui.DecorationListItem).evaluate().length,
        lessThan(100),
        reason: 'Only visible result rows should be built.',
      );
      expect(service.result.files, hasLength(5000));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      tasks.dispose();
      tools.dispose();
      settings.dispose();
      temporary.deleteSync(recursive: true);
    }
  });

  testWidgets('cancelling a verification returns to the start state', (
    tester,
  ) async {
    final temporary = Directory.systemTemp.createTempSync(
      'flsteam-verification-cancel-page-',
    );
    final paths = AppPaths(temporary.path);
    final settings = SettingsStore(paths);
    final tools = ToolsService(paths: paths, settings: settings);
    final tasks = TaskCenter();
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: ui.buildAppTheme(),
          home: GameFileVerificationPage(
            game: const GameEntry(
              appId: 123,
              name: 'Cancel fixture',
              installPath: r'C:\FixtureGame',
              isInstalled: true,
            ),
            tools: tools,
            tasks: tasks,
            verificationService: _CancelledVerificationService(tools),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Start verification'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Start verification'), findsOneWidget);
      expect(find.text('Task cancelled'), findsNothing);
      expect(tasks.tasks.single.status, TaskStatus.cancelled);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      tasks.dispose();
      tools.dispose();
      settings.dispose();
      temporary.deleteSync(recursive: true);
    }
  });
}
