import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/features/family_sharing/family_sharing_controller.dart';
import 'package:fl_steam_lua/features/kernel/kernel_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'targets respond while commits are held and survive page listeners leaving',
    () async {
      final gate = Completer<void>();
      var stored = KernelFamilyShareSettings(appIds: [570]);
      final writes = <KernelFamilyShareSettings>[];
      final controller = FamilySharingController(
        root: r'C:\fixture\kernel',
        coordinator: ResourceCoordinator(),
        read: () async => stored,
        save: (value) async {
          writes.add(value);
          await gate.future;
          stored = value;
        },
      );
      addTearDown(controller.dispose);
      await controller.load();
      void pageListener() {}
      controller.addListener(pageListener);

      final enable = controller.setEnabled(true);
      final include = controller.setIncluded(730, true);
      expect(controller.value!.enabled, isTrue);
      expect(controller.value!.appIds, [570, 730]);
      expect(controller.confirmed!.enabled, isFalse);
      expect(controller.confirmed!.appIds, [570]);
      expect(controller.phaseFor(730), OperationPhase.waiting);
      await Future<void>.delayed(Duration.zero);
      expect(writes, hasLength(1));

      controller.removeListener(pageListener);
      gate.complete();
      await Future.wait([enable, include]);
      expect(writes, hasLength(2));
      expect(stored.enabled, isTrue);
      expect(stored.appIds, [570, 730]);
      expect(controller.isSaving, isFalse);
    },
  );

  test(
    'a failed edit rolls back only its own intent and keeps the next choice',
    () async {
      final gate = Completer<void>();
      const failure = FileSystemException('read-only configuration');
      var stored = KernelFamilyShareSettings(appIds: [570]);
      var writes = 0;
      final controller = FamilySharingController(
        root: r'C:\fixture\kernel',
        coordinator: ResourceCoordinator(),
        read: () async => stored,
        save: (value) async {
          if (++writes == 1) {
            await gate.future;
            throw failure;
          }
          stored = value;
        },
      );
      addTearDown(controller.dispose);
      await controller.load();

      final failed = expectLater(
        controller.setEnabled(true),
        throwsA(same(failure)),
      );
      final latest = controller.setEnabled(false);
      final independent = controller.setIncluded(730, true);
      expect(controller.value!.enabled, isFalse);
      expect(controller.value!.appIds, [570, 730]);
      gate.complete();
      await failed;
      await Future.wait([latest, independent]);
      expect(stored.enabled, isFalse);
      expect(stored.appIds, [570, 730]);
      expect(writes, 3);
      expect(
        controller.phaseFor(FamilySharingController.enabledKey),
        OperationPhase.succeeded,
      );
    },
  );

  test('controllers sharing a real config resource rebase without losing other entries', () async {
    final operations = ResourceCoordinator();
    final gate = Completer<void>();
    var stored = KernelFamilyShareSettings();
    var running = 0;
    var maxRunning = 0;
    FamilySharingController create() => FamilySharingController(
      root: r'C:\fixture\kernel',
      coordinator: operations,
      read: () async => stored,
      save: (value) async {
        running++;
        if (running > maxRunning) maxRunning = running;
        await gate.future;
        stored = value;
        running--;
      },
    );
    final first = create();
    final second = create();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await Future.wait([first.load(), second.load()]);
    final one = first.setIncluded(570, true);
    final two = second.setIncluded(730, true);
    await Future<void>.delayed(Duration.zero);
    expect(running, 1);
    gate.complete();
    await Future.wait([one, two]);
    expect(stored.appIds, [570, 730]);
    expect(maxRunning, 1);
  });
}
