import 'dart:async';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('failed retryable tasks resume in the original task record', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    final details = Object();
    final release = Completer<void>();
    var attempts = 0;
    await expectLater(
      tasks.run<int>(
        'Steam download',
        (context) async {
          attempts++;
          if (attempts == 1) {
            context.report('Resolving packages');
            context.reportProgress('Downloading packages', .4);
            context.setOutputPath('fixture/steam-client');
            throw StateError('Connection interrupted');
          }
          expect(context.task.error, isNull);
          expect(context.task.progress, .4);
          expect(context.task.outputPath, 'fixture/steam-client');
          await release.future;
          context.setResultSummary('Packages verified');
          return 42;
        },
        appId: 480,
        details: details,
        retryable: true,
      ),
      throwsStateError,
    );
    final original = tasks.tasks.single;
    expect(original.status, TaskStatus.failed);
    expect(original.canRetry, isTrue);
    final retried = tasks.retry(original.id);
    expect(tasks.tasks.single, same(original));
    expect(original.status, TaskStatus.running);
    expect(original.canRetry, isFalse);
    expect(original.appId, 480);
    expect(original.details, same(details));
    expect(original.logs, ['Resolving packages']);
    expect(tasks.runningCount, 1);
    await tasks.retry(original.id);
    expect(attempts, 2);
    release.complete();
    await retried;
    expect(original.status, TaskStatus.succeeded);
    expect(original.canRetry, isFalse);
    expect(original.progress, 1);
    expect(original.resultSummary, 'Packages verified');
    expect(tasks.runningCount, 0);
    await tasks.retry(original.id);
    expect(attempts, 2);
  });

  test('retry clears cancellation and can be cancelled again', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    final release = Completer<void>();
    var attempts = 0;
    await expectLater(
      tasks.run('Steam download', (context) async {
        attempts++;
        context.checkCancelled();
        if (attempts == 1) {
          context.reportProgress('Downloading packages', .3);
          tasks.cancel(context.task.id);
        } else {
          await release.future;
        }
        context.checkCancelled();
      }, retryable: true),
      throwsA(isA<TaskCancelled>()),
    );
    final task = tasks.tasks.single;
    expect(task.status, TaskStatus.cancelled);
    expect(task.canRetry, isTrue);
    final retry = tasks.retry(task.id);
    final retryResult = expectLater(retry, throwsA(isA<TaskCancelled>()));
    expect(task.status, TaskStatus.running);
    expect(task.cancellationRequested, isFalse);
    expect(task.progress, .3);
    var idle = false;
    final shutdown = tasks.cancelAndWait().then((_) => idle = true);
    expect(task.cancellationRequested, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(idle, isFalse);
    release.complete();
    await retryResult;
    await shutdown;
    expect(task.status, TaskStatus.cancelled);
    expect(task.canRetry, isTrue);
    expect(attempts, 2);
  });

  test('repeated retry failures retain the action and latest error', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    var attempts = 0;
    await expectLater(
      tasks.run(
        'Steam download',
        (_) async => throw StateError('Interrupted ${++attempts}'),
        retryable: true,
      ),
      throwsStateError,
    );
    final task = tasks.tasks.single;
    await expectLater(tasks.retry(task.id), throwsStateError);
    expect(task.canRetry, isTrue);
    expect('${task.error}', contains('Interrupted 2'));
    expect(tasks.tasks, hasLength(1));
    tasks.clearCompleted();
    expect(tasks.tasks, isEmpty);
  });

  test('ordinary failed tasks do not become retryable implicitly', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    var attempts = 0;
    await expectLater(
      tasks.run('Ordinary operation', (_) async {
        attempts++;
        throw StateError('Failed');
      }),
      throwsStateError,
    );
    final task = tasks.tasks.single;
    expect(task.canRetry, isFalse);
    await tasks.retry(task.id);
    expect(attempts, 1);
    final manual = tasks.begin('Manual operation');
    tasks.fail(manual, StateError('Failed'));
    expect(manual.task.canRetry, isFalse);
  });
}
