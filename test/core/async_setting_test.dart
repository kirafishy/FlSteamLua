import 'dart:async';

import 'package:fl_steam_lua/core/async_setting.dart';
import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ResourceCoordinator coordinator;
  final resource = ResourceScope.named('setting', ['value']);
  setUp(() => coordinator = ResourceCoordinator());
  tearDown(() async {
    await coordinator.idle;
    coordinator.dispose();
  });

  test(
    'intent changes immediately while the confirmed value waits for IO',
    () async {
      final saved = Completer<bool>();
      final state = AsyncSetting(
        false,
        coordinator: coordinator,
        resources: [ResourceAccess.write(resource)],
        save: (_) => saved.future,
      );
      addTearDown(state.dispose);
      final operation = state.set(true);
      expect(state.target, isTrue);
      expect(state.confirmed, isFalse);
      expect(state.phase, OperationPhase.running);
      saved.complete(true);
      expect(await operation, isTrue);
      expect(state.confirmed, isTrue);
      expect(state.phase, OperationPhase.succeeded);
      expect(state.isPending, isFalse);
    },
  );

  test('an earlier failure preserves a newer intent and the later success clears error', () async {
    final first = Completer<int>();
    final second = Completer<int>();
    final calls = <int>[];
    final state = AsyncSetting(
      0,
      coordinator: coordinator,
      resources: [ResourceAccess.write(resource)],
      save: (target) {
        calls.add(target);
        return target == 1 ? first.future : second.future;
      },
    );
    addTearDown(state.dispose);
    final operation = state.set(1);
    final error = StateError('permission denied');
    final failed = expectLater(operation, throwsA(same(error)));
    final latest = state.set(2);
    expect(state.target, 2);
    expect(state.phase, OperationPhase.waiting);
    first.completeError(error);
    await failed;
    expect(state.target, 2);
    expect(state.confirmed, 0);
    expect(state.error, same(error));
    expect(calls, [1, 2]);
    second.complete(2);
    await latest;
    expect(state.confirmed, 2);
    expect(state.error, isNull);
    expect(state.phase, OperationPhase.succeeded);
  });

  test(
    'failed latest write falls back to the most recent confirmed value',
    () async {
      final second = Completer<int>();
      final state = AsyncSetting(
        0,
        coordinator: coordinator,
        resources: [ResourceAccess.write(resource)],
        save: (target) async {
          if (target == 1) return 1;
          return second.future;
        },
      );
      addTearDown(state.dispose);
      await state.set(1);
      final operation = state.set(2);
      final failed = expectLater(operation, throwsStateError);
      second.completeError(StateError('disk full'));
      await failed;
      expect(state.target, 1);
      expect(state.confirmed, 1);
      expect(state.phase, OperationPhase.failed);
      expect('${state.error}', contains('disk full'));
    },
  );

  test('external confirmation updates actual state while preserving pending intent', () async {
    final saved = Completer<int>();
    final state = AsyncSetting(
      0,
      coordinator: coordinator,
      resources: [ResourceAccess.write(resource)],
      save: (_) => saved.future,
    );
    addTearDown(state.dispose);
    final operation = state.set(2);
    state.acceptConfirmed(1);
    expect(state.confirmed, 1);
    expect(state.target, 2);
    saved.complete(2);
    await operation;
    expect(state.target, 2);
  });

  test('accepted work completes after its observer is disposed', () async {
    final saved = Completer<bool>();
    final state = AsyncSetting(
      false,
      coordinator: coordinator,
      resources: [ResourceAccess.write(resource)],
      save: (_) => saved.future,
    );
    final operation = state.set(true);
    state.dispose();
    saved.complete(true);
    expect(await operation, isTrue);
    expect(state.confirmed, isTrue);
  });

  test('dynamic claims are captured for each accepted intent', () async {
    var current = ResourceScope.named('file', ['first']);
    final original = current;
    final nextResource = ResourceScope.named('file', ['next']);
    final block = Completer<void>();
    final active = coordinator.run([
      ResourceAccess.write(original),
    ], () => block.future);
    final calls = <int>[];
    final state = AsyncSetting<int>.prepared(
      0,
      coordinator: coordinator,
      prepare: (target) => (
        resources: [
          ResourceAccess.write(resource),
          ResourceAccess.write(current),
        ],
        commit: () async {
          calls.add(target);
          return target;
        },
      ),
    );
    addTearDown(state.dispose);
    final first = state.set(1);
    current = nextResource;
    final second = state.set(2);
    expect(calls, isEmpty);
    block.complete();
    await Future.wait([active, first, second]);
    expect(calls, [1, 2]);
    expect(state.confirmed, 2);
  });

  test(
    'a target listener cannot commit a later intent before the accepted one',
    () async {
      final saved = Completer<int>();
      final calls = <int>[];
      final state = AsyncSetting(
        0,
        coordinator: coordinator,
        resources: [ResourceAccess.write(resource)],
        save: (target) async {
          calls.add(target);
          if (target == 1) return saved.future;
          return target;
        },
      );
      addTearDown(state.dispose);
      Future<int>? following;
      state.addListener(() {
        if (state.target != 1 || following != null) return;
        following = Future.value(0);
        following = state.set(2);
      });
      final first = state.set(1);
      expect(state.target, 2);
      expect(calls, [1]);
      saved.complete(1);
      await first;
      await following;
      expect(calls, [1, 2]);
      expect(state.confirmed, 2);
    },
  );
}
