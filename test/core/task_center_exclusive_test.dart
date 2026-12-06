import 'dart:async';

import 'package:fl_steam_lua/core/task_center.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final manual in [true, false]) {
    test(
      'exclusive run rejects an existing ${manual ? 'manual' : 'run'} task',
      () async {
        final tasks = TaskCenter();
        addTearDown(tasks.dispose);
        final release = Completer<void>();
        final active = manual ? tasks.begin('Active task') : null;
        final running = manual
            ? null
            : tasks.run('Active task', (_) => release.future);
        var started = false;

        await expectLater(
          tasks.run(
            'Move storage',
            (_) async => started = true,
            exclusive: true,
          ),
          throwsA(isA<TaskExclusiveException>()),
        );

        expect(started, isFalse);
        expect(tasks.tasks, hasLength(1));
        expect(tasks.runningCount, 1);
        if (active != null) tasks.complete(active);
        release.complete();
        await running;
        await tasks.run('Move storage', (_) async {}, exclusive: true);
        expect(tasks.tasks.first.status, TaskStatus.succeeded);
      },
    );
  }

  test('exclusive registration blocks synchronous listener starts', () async {
    final tasks = TaskCenter();
    addTearDown(tasks.dispose);
    final release = Completer<void>();
    var rejected = false;
    void onChanged() {
      if (tasks.runningCount == 0) return;
      try {
        tasks.begin('Reentrant task');
      } on TaskExclusiveException {
        rejected = true;
      }
    }

    tasks.addListener(onChanged);
    final running = tasks.run(
      'Move storage',
      (_) => release.future,
      exclusive: true,
    );
    expect(rejected, isTrue);
    expect(tasks.tasks, hasLength(1));
    tasks.removeListener(onChanged);
    release.complete();
    await running;
  });

  test(
    'exclusive work rejects run begin and retry without new records',
    () async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      var attempts = 0;
      await expectLater(
        tasks.run('Interrupted download', (_) async {
          attempts++;
          throw StateError('Interrupted');
        }, retryable: true),
        throwsStateError,
      );
      final interrupted = tasks.tasks.single;
      final release = Completer<void>();
      final moving = tasks.run(
        'Move storage',
        (_) => release.future,
        exclusive: true,
      );
      var started = false;

      await expectLater(
        tasks.run('New download', (_) async => started = true),
        throwsA(isA<TaskExclusiveException>()),
      );
      await expectLater(
        tasks.run('Second move', (_) async {}, exclusive: true),
        throwsA(isA<TaskExclusiveException>()),
      );
      expect(
        () => tasks.begin('New manual task'),
        throwsA(isA<TaskExclusiveException>()),
      );
      await expectLater(
        tasks.retry(interrupted.id),
        throwsA(isA<TaskExclusiveException>()),
      );

      expect(started, isFalse);
      expect(attempts, 1);
      expect(interrupted.status, TaskStatus.failed);
      expect(interrupted.canRetry, isTrue);
      expect(tasks.tasks, hasLength(2));
      release.complete();
      await moving;
    },
  );

  for (final outcome in [
    TaskStatus.succeeded,
    TaskStatus.failed,
    TaskStatus.cancelled,
  ]) {
    test('exclusive run releases after $outcome', () async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final release = Completer<void>();
      final running = tasks.run('Move storage', (task) async {
        await release.future;
        if (outcome == TaskStatus.failed) throw StateError('Failed move');
        task.checkCancelled();
      }, exclusive: true);
      final task = tasks.tasks.single;
      final finished = expectLater(
        running,
        outcome == TaskStatus.failed
            ? throwsStateError
            : outcome == TaskStatus.cancelled
            ? throwsA(isA<TaskCancelled>())
            : completes,
      );
      if (outcome == TaskStatus.cancelled) tasks.cancel(task.id);
      release.complete();
      await finished;

      expect(task.status, outcome);
      await tasks.run('Following task', (_) async {});
      final manual = tasks.begin('Following manual task');
      tasks.complete(manual);
      await tasks.run('Following move', (_) async {}, exclusive: true);
      expect(tasks.runningCount, 0);
    });

    test('exclusive retry reacquires and releases after $outcome', () async {
      final tasks = TaskCenter();
      addTearDown(tasks.dispose);
      final release = Completer<void>();
      var attempts = 0;
      await expectLater(
        tasks.run(
          'Move storage',
          (task) async {
            attempts++;
            if (attempts == 1) throw StateError('Initial failure');
            await release.future;
            if (outcome == TaskStatus.failed) throw StateError('Retry failure');
            task.checkCancelled();
          },
          exclusive: true,
          retryable: true,
        ),
        throwsStateError,
      );
      final original = tasks.tasks.single;
      final manual = tasks.begin('Other task');
      await expectLater(
        tasks.retry(original.id),
        throwsA(isA<TaskExclusiveException>()),
      );
      expect(attempts, 1);
      expect(original.status, TaskStatus.failed);
      tasks.complete(manual);

      final retry = tasks.retry(original.id);
      final finished = expectLater(
        retry,
        outcome == TaskStatus.failed
            ? throwsStateError
            : outcome == TaskStatus.cancelled
            ? throwsA(isA<TaskCancelled>())
            : completes,
      );
      expect(original.status, TaskStatus.running);
      expect(attempts, 2);
      await expectLater(
        tasks.retry(original.id),
        throwsA(isA<TaskExclusiveException>()),
      );
      expect(
        () => tasks.begin('Concurrent task'),
        throwsA(isA<TaskExclusiveException>()),
      );
      if (outcome == TaskStatus.cancelled) tasks.cancel(original.id);
      release.complete();
      await finished;

      expect(original.status, outcome);
      expect(tasks.tasks, hasLength(2));
      await tasks.run('Following task', (_) async {});
      expect(tasks.runningCount, 0);
    });
  }
}
