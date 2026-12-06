import 'dart:async';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/patching/goldberg_game_info_service.dart';
import 'package:fl_steam_lua/features/patching/goldberg_generation_session.dart';
import 'package:flutter_test/flutter_test.dart';

const _report = GoldbergGenerationReport(
  GoldbergGameInfoResult(files: {}, assets: {}, parts: []),
  0,
);

void main() {
  test('task owns the same generation progress and completed report', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    final gate = Completer<void>();
    var calls = 0;
    final session = GoldbergGenerationSession.start(
      tasks: tasks,
      title: 'Generate fixture',
      appId: 440,
      generate: (context) async {
        calls++;
        context.reportProgress('Fetching fixture', .4);
        await gate.future;
        return _report;
      },
    );

    expect(tasks.tasks, [session.task]);
    expect(session.task.details, same(session));
    expect(session.task.appId, 440);
    expect(session.task.progress, .4);
    gate.complete();
    expect(await session.result, same(_report));
    expect(await session.result, same(_report));
    expect(session.task.status, TaskStatus.succeeded);
    expect(calls, 1);
    tasks.clearCompleted();
    expect(tasks.tasks, isEmpty);
  });

  test('cancelled generation retains the same cancellation result', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    final gate = Completer<void>();
    final session = GoldbergGenerationSession.start(
      tasks: tasks,
      title: 'Generate fixture',
      appId: 440,
      generate: (context) async {
        await gate.future;
        context.checkCancelled();
        return _report;
      },
    );
    final result = expectLater(session.result, throwsA(isA<TaskCancelled>()));
    tasks.cancel(session.task.id);
    gate.complete();
    await result;
    expect(session.task.status, TaskStatus.cancelled);
    expect(session.task.details, same(session));
    await expectLater(session.result, throwsA(isA<TaskCancelled>()));
    expect(tasks.tasks, hasLength(1));
  });
}
