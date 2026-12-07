import 'dart:async';
import 'dart:io';

import 'package:fl_steam_lua/core/resource_coordinator.dart';
import 'package:fl_steam_lua/features/kernel/kernel_config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late KernelConfig first;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'kernel-config-contract-',
    );
    first = KernelConfig(p.join(directory.path, 'kernel'));
    await first.file.parent.create();
    await first.file.writeAsString(
      '# preserve\n[family_share]\nenabled = false\n',
    );
  });
  tearDown(() async {
    await ResourceCoordinator.shared.idle;
    await directory.delete(recursive: true);
  });

  test('two config instances serialize their whole read-modify-replace transaction', () async {
    final read = Completer<void>();
    final release = Completer<void>();
    final editing = first.edit((original) async {
      read.complete();
      await release.future;
      return KernelConfig.updateText(original, 'family_share', {
        'enabled': true,
      });
    });
    await read.future;
    final second = KernelConfig(first.steamPath);
    final updating = second.update('cloud', {'enabled': true});
    expect(first.readSync()['cloud'], isNull);
    release.complete();
    await Future.wait([editing, updating]);
    expect(first.readSync()['family_share']['enabled'], isTrue);
    expect(first.readSync()['cloud']['enabled'], isTrue);
    expect(await first.file.readAsString(), startsWith('# preserve\n'));
    expect(
      await first.file.parent
          .list()
          .where((file) => file.path.endsWith('.tmp'))
          .toList(),
      isEmpty,
    );
  });

  test('configurations at different paths commit independently', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final editing = first.edit((original) async {
      entered.complete();
      await release.future;
      return original;
    });
    await entered.future;
    final second = KernelConfig(p.join(directory.path, 'other-kernel'));
    await second.update('cloud', {'enabled': true});
    expect(second.readSync()['cloud']['enabled'], isTrue);
    release.complete();
    await editing;
  });

  test(
    'a failed transform releases its path and preserves original bytes',
    () async {
      final original = await first.file.readAsBytes();
      await expectLater(
        first.edit((_) => throw StateError('transform failed')),
        throwsStateError,
      );
      expect(await first.file.readAsBytes(), original);
      await KernelConfig(first.steamPath)
          .update('family_share', {'enabled': true});
      expect(first.readSync()['family_share']['enabled'], isTrue);
    },
  );
}
