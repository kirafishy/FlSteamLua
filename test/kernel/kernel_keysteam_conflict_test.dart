import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary, steam, dedicated;
  late AppPaths paths;
  late SettingsStore settings;
  late KernelService service;
  var failInstall = false;
  Future<File> write(String path, String text) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(text);
  }

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('keysteam-conflict-');
    steam = await Directory(p.join(temporary.path, 'Steam')).create();
    dedicated = await Directory(p.join(temporary.path, 'dedicated')).create();
    paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    await write(p.join(steam.path, 'steam.exe'), 'fixture');
    failInstall = false;
    service = KernelService(
      paths: paths,
      settings: settings,
      dedicatedRoot: dedicated.path,
      isSteamRunning: () async => false,
      client: MockClient((_) async => http.Response('[]', 200)),
      fileWriter: (file, bytes) async {
        if (failInstall && p.basename(file.path) == 'OpenSteamTool.dll') {
          throw const FileSystemException('fixture install failure');
        }
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
      },
    );
    await service.loadLocal();
  });
  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });
  Future<KernelPackage> package() async {
    final zip = Archive()
      ..addFile(ArchiveFile.string('OpenSteamTool.dll', 'new core'))
      ..addFile(ArchiveFile.string('xinput1_4.dll', 'new side'))
      ..addFile(ArchiveFile.string('dwmapi.dll', 'entry'));
    final file = File(p.join(temporary.path, 'kernel.zip'));
    await file.writeAsBytes(ZipEncoder().encode(zip));
    return service.importLocal(file.path);
  }

  test(
    'wsock32 residual is scoped to Steam root and supports recovery',
    () async {
      final injection = await write(
        p.join(steam.path, 'wsock32.dll'),
        'MoeGhost',
      );
      final system = await write(
        p.join(temporary.path, 'Windows', 'System32', 'wsock32.dll'),
        'system',
      );
      final game = await write(
        p.join(steam.path, 'steamapps', 'common', 'game', 'wsock32.dll'),
        'game',
      );
      final bin = await write(p.join(steam.path, 'bin', 'wsock32.dll'), 'bin');
      final scan = await service.scanResiduals();
      final item = scan.items.singleWhere(
        (item) => item.relativePath == 'wsock32.dll',
      );
      expect(item.category, KernelResidualCategory.keySteam);
      expect(item.severity, KernelResidualSeverity.high);
      expect(
        scan.items.where((item) => item.displayName == 'wsock32.dll'),
        hasLength(1),
      );
      expect(
        (await service.scanForeignKernels()).single.owner,
        'KeySteamTool / MoeGhost',
      );
      final result = await service.executeResidualCleanup(
        service.createResidualCleanupPlan([item.id]),
      );
      expect(result.success, isTrue);
      expect(await injection.exists(), isFalse);
      expect(await system.readAsString(), 'system');
      expect(await game.readAsString(), 'game');
      expect(await bin.readAsString(), 'bin');
      final backup = (await service.recoveryBackups()).single;
      await service.restoreRecovery(await service.previewRecovery(backup));
      expect(await injection.readAsString(), 'MoeGhost');
    },
  );

  for (final fails in [false, true]) {
    test(
      'dedicated install handles Steam wsock32 and restores on failure=$fails',
      () async {
        await service.setInstallMode(KernelInstallMode.dedicatedDirectory);
        final injection = await write(
          p.join(steam.path, 'wsock32.dll'),
          'KeySteamTool',
        );
        final other = await write(
          p.join(steam.path, 'hid.dll'),
          'other untouched',
        );
        final candidate = await package();
        failInstall = fails;
        final result = await service.switchTo(candidate);
        expect(result.success, !fails);
        expect(await other.readAsString(), 'other untouched');
        expect(await injection.exists(), fails);
        if (fails) {
          expect(result.rollbackSucceeded, isTrue);
          expect(await injection.readAsString(), 'KeySteamTool');
        } else {
          expect(
            await File(
              p.join(dedicated.path, 'OpenSteamTool.dll'),
            ).readAsString(),
            'new core',
          );
          final backup = (await service.recoveryBackups()).singleWhere(
            (item) => item.kind == KernelRecoveryKind.residual,
          );
          await service.restoreRecovery(await service.previewRecovery(backup));
          expect(await injection.readAsString(), 'KeySteamTool');
        }
      },
    );
  }
}
