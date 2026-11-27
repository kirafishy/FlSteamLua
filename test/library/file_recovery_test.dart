import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/features/library/file_recovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late Directory lua;
  late AppPaths paths;
  late FileRecoveryStore store;
  late File target;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('file-recovery-');
    paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    lua = await Directory(
      p.join(temp.path, 'Steam', 'config', 'lua'),
    ).create(recursive: true);
    target = await File(
      p.join(lua.path, '440.lua'),
    ).writeAsString('original user Lua');
    store = FileRecoveryStore(paths: paths);
  });

  tearDown(() => temp.delete(recursive: true));

  test(
    'recorded backup restores exact target and leaves an undo backup',
    () async {
      await store.capture(target, operation: 'luaEdit', appId: 440);
      await target.writeAsString('edited user Lua');
      final backup = (await store.backups(appId: 440)).single;
      expect(backup.targetPath, target.path);
      expect(backup.digest, isNotNull);
      final preview = await store.preview(backup, allowedRoots: [lua.path]);
      expect(await target.readAsString(), 'edited user Lua');
      await store.restore(preview, allowedRoots: [lua.path]);
      expect(await target.readAsString(), 'original user Lua');
      final undo = (await store.backups()).firstWhere(
        (item) => item.operation == 'beforeRestore',
      );
      expect(await File(undo.path).readAsString(), 'edited user Lua');
    },
  );

  test('legacy backup needs an explicit allowed destination', () async {
    final old = File(paths.file('backups/lua/440.lua.123456.bak'));
    await old.parent.create(recursive: true);
    await old.writeAsString('historic Lua');
    final backup = (await store.backups(appId: 440)).single;
    expect(backup.targetPath, isNull);
    await expectLater(
      store.preview(backup, allowedRoots: [lua.path]),
      throwsFormatException,
    );
    final preview = await store.preview(
      backup,
      allowedRoots: [lua.path],
      targetPath: target.path,
    );
    expect(await target.readAsString(), 'original user Lua');
    await store.restore(preview, allowedRoots: [lua.path]);
    expect(await target.readAsString(), 'historic Lua');
  });

  test(
    'corrupt backup and destination outside configured roots are rejected',
    () async {
      final path = (await store.capture(target, operation: 'luaEdit'))!;
      final backup = (await store.backups()).single;
      await expectLater(
        store.preview(
          backup,
          allowedRoots: [lua.path],
          targetPath: p.join(temp.path, '440.lua'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      await File(path).writeAsString('tampered');
      await expectLater(
        store.preview(backup, allowedRoots: [lua.path]),
        throwsA(isA<FileSystemException>()),
      );
      expect(await target.readAsString(), 'original user Lua');
    },
  );

  test('changes since preview are not overwritten', () async {
    await store.capture(target, operation: 'luaEdit');
    final backup = (await store.backups()).single;
    final preview = await store.preview(backup, allowedRoots: [lua.path]);
    await target.writeAsString('new external edit');
    await expectLater(
      store.restore(preview, allowedRoots: [lua.path]),
      throwsA(isA<FileSystemException>()),
    );
    expect(await target.readAsString(), 'new external edit');
    expect(await store.backups(), hasLength(1));
  });

  test('partial write failure rolls the destination back', () async {
    await store.capture(target, operation: 'luaEdit');
    await target.writeAsString('keep current Lua');
    final backup = (await store.backups()).single;
    final failing = FileRecoveryStore(
      paths: paths,
      writer: (file, bytes) async {
        await file.writeAsString('partial failed write');
        throw const FileSystemException('Injected write failure');
      },
    );
    final preview = await failing.preview(backup, allowedRoots: [lua.path]);
    await expectLater(
      failing.restore(preview, allowedRoots: [lua.path]),
      throwsA(isA<FileSystemException>()),
    );
    expect(await target.readAsString(), 'keep current Lua');
    expect(
      (await store.backups()).where(
        (item) => item.operation == 'beforeRestore',
      ),
      hasLength(1),
    );
  });

  test(
    'configuration-only historical files are not exposed as content recovery',
    () async {
      final config = File(paths.file('backups/library/123-loginusers.vdf'));
      await config.parent.create(recursive: true);
      await config.writeAsString('old account configuration');
      final cfg = File(paths.file('backups/library/124-Steam.cfg'));
      await cfg.writeAsString('old switch');
      expect(await store.backups(), isEmpty);
      expect(await config.exists(), isTrue);
    },
  );
}
