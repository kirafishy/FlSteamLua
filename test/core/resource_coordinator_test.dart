import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late ResourceCoordinator coordinator;
  final gameA = ResourceScope.named('lua', ['kernel', '570']);
  final gameB = ResourceScope.named('lua', ['kernel', '730']);

  setUp(() => coordinator = ResourceCoordinator());
  tearDown(() async {
    await coordinator.idle;
    coordinator.dispose();
  });

  test(
    'independent writes execute while another resource is suspended',
    () async {
      final release = Completer<void>();
      final first = coordinator.run([
        ResourceAccess.write(gameA),
      ], () => release.future);
      var started = false;
      await coordinator.run([
        ResourceAccess.write(gameB),
      ], () async => started = true);
      expect(started, isTrue);
      expect(coordinator.isBusy(gameA), isTrue);
      expect(coordinator.isBusy(gameB), isFalse);
      release.complete();
      await first;
    },
  );

  test(
    'conflicting writes retain acceptance order and release after failure',
    () async {
      final release = Completer<void>();
      final events = <int>[];
      final first = coordinator.run([ResourceAccess.write(gameA)], () async {
        events.add(1);
        await release.future;
        throw StateError('write failed');
      });
      final failure = expectLater(first, throwsStateError);
      final second = coordinator.run([
        ResourceAccess.write(gameA),
      ], () async => events.add(2));
      final third = coordinator.run([
        ResourceAccess.write(gameA),
      ], () async => events.add(3));
      expect(events, [1]);
      release.complete();
      await Future.wait([failure, second, third]);
      expect(events, [1, 2, 3]);
      expect(coordinator.hasPending(gameA), isFalse);
    },
  );

  test(
    'readers share a scope but a queued writer precedes later readers',
    () async {
      final release = Completer<void>();
      final events = <String>[];
      final first = coordinator.run([
        ResourceAccess.read(gameA),
      ], () => release.future);
      await coordinator.run([
        ResourceAccess.read(gameA),
      ], () async => events.add('reader'));
      final writer = coordinator.run([
        ResourceAccess.write(gameA),
      ], () async => events.add('writer'));
      final reader = coordinator.run([
        ResourceAccess.read(gameA),
      ], () async => events.add('later reader'));
      expect(events, ['reader']);
      release.complete();
      await Future.wait([first, writer, reader]);
      expect(events, ['reader', 'writer', 'later reader']);
    },
  );

  test(
    'multi-resource claims acquire atomically without reserving idle siblings',
    () async {
      final release = Completer<void>();
      final events = <String>[];
      final first = coordinator.run([
        ResourceAccess.write(gameA),
      ], () => release.future);
      final combined = coordinator.run([
        ResourceAccess.write(gameA),
        ResourceAccess.write(gameB),
      ], () async => events.add('combined'));
      final later = coordinator.run([
        ResourceAccess.write(gameB),
      ], () async => events.add('later'));
      final independent = ResourceScope.named('lua', ['kernel', '999']);
      await coordinator.run([
        ResourceAccess.write(independent),
      ], () async => events.add('independent'));
      expect(events, ['independent']);
      release.complete();
      await Future.wait([first, combined, later]);
      expect(events, ['independent', 'combined', 'later']);
    },
  );

  test('directory writes exclude children and application writes exclude everything', () async {
    final root = ResourceScope.file(
      p.join(Directory.current.path, '.temp', 'kernel'),
    );
    final file = ResourceScope.file(
      p.join(Directory.current.path, '.temp', 'kernel', 'opensteamtool.toml'),
    );
    final sibling = ResourceScope.file(
      p.join(Directory.current.path, '.temp', 'kernel-other'),
    );
    expect(root.contains(file), isTrue);
    expect(root.overlaps(sibling), isFalse);
    final release = Completer<void>();
    final first = coordinator.run([
      ResourceAccess.read(file),
    ], () => release.future);
    var directoryStarted = false;
    final directory = coordinator.run([
      ResourceAccess.write(root),
    ], () async => directoryStarted = true);
    var migrationStarted = false;
    final migration = coordinator.run([
      ResourceAccess.write(ResourceScope.application()),
    ], () async => migrationStarted = true);
    var laterStarted = false;
    final later = coordinator.run([
      ResourceAccess.write(gameB),
    ], () async => laterStarted = true);
    expect(directoryStarted, isFalse);
    expect(migrationStarted, isFalse);
    expect(laterStarted, isFalse);
    release.complete();
    await Future.wait([first, directory, migration, later]);
    expect(directoryStarted && migrationStarted && laterStarted, isTrue);
  });

  test('Windows path claims share case and normalized spelling', () {
    final file = p.join(
      Directory.current.path,
      '.temp',
      'Kernel',
      'config.toml',
    );
    final normalized = ResourceScope.file(
      p.join(p.dirname(file), '.', 'config.toml'),
    );
    expect(normalized, ResourceScope.file(file));
    if (Platform.isWindows) {
      expect(normalized, ResourceScope.file(file.toUpperCase()));
    }
  });

  test(
    'nested calls reuse declared write and child read permissions',
    () async {
      final root = ResourceScope.file(
        p.join(Directory.current.path, '.temp', 'kernel'),
      );
      final child = ResourceScope.file(
        p.join(Directory.current.path, '.temp', 'kernel', 'config.toml'),
      );
      final value = await coordinator.run(
        [ResourceAccess.write(root)],
        () => coordinator.run([
          ResourceAccess.read(root),
          ResourceAccess.write(child),
        ], () async => 42),
      );
      expect(value, 42);
    },
  );

  test(
    'nested upgrades and undeclared resources fail instead of deadlocking',
    () async {
      await coordinator.run([ResourceAccess.read(gameA)], () async {
        await expectLater(
          coordinator.run([ResourceAccess.write(gameA)], () async {}),
          throwsStateError,
        );
        await expectLater(
          coordinator.run([ResourceAccess.write(gameB)], () async {}),
          throwsStateError,
        );
      });
      await coordinator.run([ResourceAccess.write(gameA)], () async {});
    },
  );

  test(
    'async work outliving its parent reacquires released permissions',
    () async {
      final later = Completer<void>();
      late Future<void> inherited;
      var started = false;
      await coordinator.run([ResourceAccess.write(gameA)], () async {
        inherited = () async {
          await later.future;
          await coordinator.run([
            ResourceAccess.write(gameA),
          ], () async => started = true);
        }();
      });
      final release = Completer<void>();
      final active = coordinator.run([
        ResourceAccess.write(gameA),
      ], () => release.future);
      later.complete();
      await Future<void>.delayed(Duration.zero);
      expect(started, isFalse);
      release.complete();
      await Future.wait([active, inherited]);
      expect(started, isTrue);
    },
  );

  test(
    'operation notifications queue new work outside the held zone',
    () async {
      final release = Completer<void>();
      Future<void>? following;
      var started = false;
      final active = coordinator.run([ResourceAccess.write(gameA)], () async {
        coordinator.publish(() {
          following = coordinator.run([
            ResourceAccess.write(gameA),
          ], () async => started = true);
        });
        expect(started, isFalse);
        await release.future;
      });
      expect(started, isFalse);
      release.complete();
      await active;
      await following;
      expect(started, isTrue);
    },
  );

  test(
    'reentrant listeners cannot start a conflicting operation early',
    () async {
      final release = Completer<void>();
      Future<void>? reentrant;
      var started = false;
      void changed() {
        if (reentrant != null || !coordinator.isBusy(gameA)) return;
        // Set the guard before run publishes the additional waiting claim.
        reentrant = Future.value();
        reentrant = coordinator.run([
          ResourceAccess.write(gameA),
        ], () async => started = true);
      }

      coordinator.addListener(changed);
      final active = coordinator.run([
        ResourceAccess.write(gameA),
      ], () => release.future);
      expect(started, isFalse);
      coordinator.removeListener(changed);
      release.complete();
      await active;
      await reentrant;
      expect(started, isTrue);
    },
  );

  test(
    'queued actions retain the context where the operation was accepted',
    () async {
      final key = Object();
      final release = Completer<void>();
      final active = coordinator.run([
        ResourceAccess.write(gameA),
      ], () => release.future);
      final queued = runZoned(
        () => coordinator.run([
          ResourceAccess.write(gameA),
        ], () async => Zone.current[key]),
        zoneValues: {key: 'accepted'},
      );
      runZoned(release.complete, zoneValues: {key: 'released'});
      await active;
      expect(await queued, 'accepted');
    },
  );
}
