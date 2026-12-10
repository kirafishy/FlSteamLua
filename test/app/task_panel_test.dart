import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:async';

import 'package:fl_steam_lua/app/task_panel.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_session.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  for (final interrupted in [TaskStatus.failed, TaskStatus.cancelled]) {
    testWidgets('interrupted $interrupted download retries in the same card', (
      tester,
    ) async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final resumed = Completer<void>();
      var attempts = 0;
      var opened = 0;
      await expectLater(
        tasks.run('Steam client fixture', (task) async {
          attempts++;
          task.setOutputPath(r'C:\Downloads\steam-client\fixture');
          task.reportProgress('Download fixture', .42);
          if (attempts == 1) {
            if (interrupted == TaskStatus.cancelled) {
              throw const TaskCancelled();
            }
            throw StateError('Interrupted fixture');
          }
          await resumed.future;
        }, retryable: true),
        throwsA(
          interrupted == TaskStatus.cancelled
              ? isA<TaskCancelled>()
              : isA<StateError>(),
        ),
      );
      final original = tasks.tasks.single;
      await tester.pumpWidget(
        TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
          home: TaskPanel(tasks: tasks, onTaskPressed: (_) => opened++),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Retry'), findsNothing);
      expect(attempts, 2);
      expect(opened, 0);
      expect(tasks.tasks.single, same(original));
      expect(original.status, TaskStatus.running);
      expect(find.text('42%'), findsOneWidget);
      resumed.complete();
      await tester.pumpAndSettle();
      expect(original.status, TaskStatus.succeeded);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ordinary failed tasks do not offer retry', (tester) async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    final task = tasks.begin('Ordinary fixture');
    tasks.fail(task, StateError('Fixture failed'));
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: TaskPanel(tasks: tasks),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completed task shows its full result summary', (tester) async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    const summary =
        'Fixture source\n'
        'Depot keys: 300 total, 12 added, 5 removed, 3 changed\n'
        'App tokens: 80 total, 7 added, 2 removed, 1 changed\n'
        'Skipped invalid entries: 0 depot keys, 13 app tokens';
    await tasks.run('Update fixture', (task) async {
      task.setResultSummary(summary);
      task.report('Update complete', 1);
    });
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
        home: TaskPanel(tasks: tasks),
      ),
    );
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.text(summary));
    expect(text.maxLines, isNull);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(find.text('Update complete'), findsNothing);
    expect(tester.takeException(), isNull);
  });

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
        TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
          home: Builder(
            builder: (context) => TestPage(
              child: TextButton(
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
      final row = find.byKey(const ValueKey('goldberg-generation-application'));
      final bounds = tester.getRect(row);
      for (final label in ['1 entries', 'Retrieved']) {
        final text = find.descendant(of: row, matching: find.text(label));
        expect(text, findsOneWidget);
        final textBounds = tester.getRect(text);
        expect(bounds.contains(textBounds.topLeft), isTrue);
        expect(bounds.contains(textBounds.bottomRight), isTrue);
        expect(
          tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
          isFalse,
        );
      }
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
      TestApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
        home: Builder(
          builder: (context) => TestPage(
            child: Center(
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
        TestApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          theme: appui.buildAppTheme(seedColor: const Color(0xff0000ff)),
          home: Builder(
            builder: (context) => TestPage(
              child: Center(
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
      final progress = tester.widget<ui.LinearProgressIndicator>(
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
