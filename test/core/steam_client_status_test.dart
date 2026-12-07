import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/steam_client_status.dart';
import 'package:fl_steam_lua/core/steam_process_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late SettingsStore settings;

  late SteamClientStatus status;
  var running = false, starts = 0, restarts = 0, reads = 0;
  Completer<void>? startGate;
  Object? queryError;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('steam-status-');
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', temporary.path);
    running = false;
    starts = 0;
    restarts = 0;
    reads = 0;

    startGate = null;
    queryError = null;
    status = SteamClientStatus(
      settings: settings,
      actions: SteamProcessActions(
        isRunning: () async {
          reads++;
          if (queryError != null) throw queryError!;
          return running;
        },
        start: () async {
          starts++;
          await startGate?.future;
          running = true;
        },
        restart: () async {
          restarts++;
          running = true;
        },
        stop: () async => fail('The status monitor must not stop Steam'),
      ),
    );
  });

  tearDown(() async {
    status.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  test(
    'activation queries current process state and dispatches one action',
    () async {
      await status.refresh();
      expect(status.running, isFalse);
      await status.activate();
      expect(starts, 1);
      expect(restarts, 0);
      expect(status.running, isTrue);
      // Click behavior uses a fresh process query rather than the displayed value.
      running = false;
      await status.activate();
      expect(starts, 2);
      expect(restarts, 0);
      await status.activate();
      expect(starts, 2);
      expect(restarts, 1);
      expect(status.busy, isFalse);
    },
  );

  test('repeated activation while starting is ignored', () async {
    startGate = Completer<void>();
    final first = status.activate();
    await Future<void>.delayed(Duration.zero);
    expect(status.busy, isTrue);
    await status.activate();
    expect(starts, 1);
    startGate!.complete();
    await first;
    expect(starts, 1);
    expect(status.running, isTrue);
  });

  test('refresh only notifies when the displayed state changes', () async {
    var notifications = 0;
    status.addListener(() => notifications++);
    await status.refresh();
    expect(notifications, 1);
    await status.refresh();
    expect(notifications, 1);
    running = true;
    await status.refresh();
    expect(notifications, 2);
    queryError = StateError('Query denied');
    await status.refresh();
    expect(notifications, 3);
    queryError = StateError('Query denied');
    await status.refresh();
    expect(notifications, 3);
    queryError = null;
    await status.refresh();
    expect(notifications, 4);
  });

  test(
    'failed process query leaves an unknown status without taking action',
    () async {
      queryError = StateError('fixture query failure');
      await status.refresh();
      expect(status.running, isNull);
      expect(status.error, same(queryError));
      await expectLater(status.activate(), throwsStateError);
      expect(starts, 0);
      expect(restarts, 0);
      expect(status.busy, isFalse);
    },
  );

  testWidgets('monitor ticks every five seconds and stop cancels polling', (
    tester,
  ) async {
    status.start();
    await tester.runAsync(status.refresh);
    final before = reads;
    await tester.pump(const Duration(seconds: 5));
    expect(reads, before + 1);
    status.stop();
    final stopped = reads;
    await tester.pump(const Duration(seconds: 10));
    expect(reads, stopped);
  });

  testWidgets(
    'background monitoring uses thirty seconds and foreground refreshes immediately',
    (tester) async {
      status.start();
      await status.refresh();
      try {
        expect(reads, 1);
        status.setForeground(false);
        await tester.pump(const Duration(seconds: 29));
        expect(reads, 1);
        status.setForeground(false);
        await tester.pump(const Duration(seconds: 1));
        expect(reads, 2);

        running = true;
        status.setForeground(true);
        await tester.pump();
        expect(reads, 3);
        expect(status.running, isTrue);
        await tester.pump(const Duration(seconds: 4));
        expect(reads, 3);
        await tester.pump(const Duration(seconds: 1));
        expect(reads, 4);
      } finally {
        status.stop();
      }
    },
  );
}
