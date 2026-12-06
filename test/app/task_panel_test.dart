import 'dart:async';

import 'package:fl_steam_lua/app/task_panel.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_session.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_sheet.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'generation task reopens running progress and the retained completed report',
    (tester) async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final gate = Completer<GoldbergGenerationReport>();
      var calls = 0;
      final session = GoldbergGenerationSession.start(
        tasks: tasks,
        title: 'Generate fixture',
        appId: 440,
        generate: (context) {
          calls++;
          context.reportProgress('Fetching definitions', .35);
          return gate.future;
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: ui.buildAppTheme(seedColor: Colors.blue),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => ui.showModalSideSheet<void>(
                  context: context,
                  builder: (_) => TaskPanel(tasks: tasks),
                ),
                child: const Text('open tasks'),
              ),
            ),
          ),
        ),
      );

      Future<void> openGeneration() async {
        await tester.tap(find.text('open tasks'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Generate fixture'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 400));
      }

      await openGeneration();
      final sheet = tester.widget<GoldbergGenerationSheet>(
        find.byType(GoldbergGenerationSheet),
      );
      expect(sheet.result, same(session.result));
      expect(sheet.task, same(session.task));
      expect(find.text('Fetching definitions'), findsOneWidget);
      expect(find.text('35%'), findsOneWidget);
      final sheetContext = tester.element(find.byType(GoldbergGenerationSheet));
      Navigator.of(sheetContext).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tasks.runningCount, 1);
      expect(session.task.cancellationRequested, isFalse);
      gate.complete(
        const GoldbergGenerationReport(
          GoldbergGameInfoResult(
            files: {},
            assets: {},
            parts: [
              GoldbergInfoPart(
                GoldbergInfoKind.application,
                GoldbergInfoStatus.complete,
                1,
              ),
            ],
          ),
          1,
        ),
      );
      await session.result;
      await tester.pumpAndSettle();
      await openGeneration();
      await tester.pumpAndSettle();
      final reopened = tester.widget<GoldbergGenerationSheet>(
        find.byType(GoldbergGenerationSheet),
      );
      expect(reopened.result, same(session.result));
      expect(reopened.task, same(session.task));
      expect(
        find.byKey(const ValueKey('goldberg-generation-application')),
        findsOneWidget,
      );
      expect(tasks.tasks, hasLength(1));
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('LAN task opens its session from the task panel', (tester) async {
    final tasks = TaskCenter();
    tasks.begin('Transfer fixture', actionId: 'session-1');
    TaskProgress? opened;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: ui.buildAppTheme(seedColor: Colors.blue),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => ui.showModalSideSheet<void>(
                  context: context,
                  builder: (_) => TaskPanel(
                    tasks: tasks,
                    onTaskPressed: (task) => opened = task,
                  ),
                ),
                child: const Text('open tasks'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open tasks'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Transfer fixture'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(opened?.actionId, 'session-1');
    tasks.dispose();
  });

  testWidgets(
    'completed download keeps a full progress bar and opens its output',
    (tester) async {
      final tasks = TaskCenter();
      final context = tasks.begin('Download fixture');
      context.setOutputPath(r'C:\Downloads\fixture.zip');
      tasks.complete(context);
      TaskProgress? opened;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: ui.buildAppTheme(seedColor: Colors.blue),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => ui.showModalSideSheet<void>(
                    context: context,
                    builder: (_) => TaskPanel(
                      tasks: tasks,
                      onTaskPressed: (task) => opened = task,
                    ),
                  ),
                  child: const Text('open tasks'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open tasks'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final progress = tester.widget<ui.CommonProgressBar>(
        find.byKey(ValueKey('task-progress-${context.task.id}')),
      );
      expect(progress.value, 1);
      expect(find.text('100%'), findsOneWidget);
      await tester.tap(find.text('Download fixture'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(opened?.outputPath, r'C:\Downloads\fixture.zip');
      tasks.dispose();
    },
  );
}
