import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/kernel/kernel_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

List<int> _core(String version) => [
  255,
  255,
  255,
  255,
  0,
  0,
  0,
  0,
  ...ascii.encode(version),
  0,
];

void main() {
  late Directory temporary;
  late Directory steam;
  late SettingsStore settings;
  late KernelService service;
  var requests = 0;
  var failWrite = false;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('kernel-update-state-');
    steam = await Directory(p.join(temporary.path, 'Steam')).create();
    await File(p.join(steam.path, 'steam.exe')).writeAsString('fixture');
    await File(p.join(steam.path, 'OpenSteamTool.dll'))
        .writeAsBytes(_core('1.9.0'));
    await File(p.join(steam.path, 'xinput1_4.dll')).writeAsString('fixture');
    await File(p.join(steam.path, 'dwmapi.dll')).writeAsString('fixture');
    final paths = AppPaths(p.join(temporary.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('steamPath', steam.path);
    await settings.set('kernelRepository', kernelMaintainedRepository);
    final package = ZipEncoder().encode(
      Archive()
        ..addFile(
          ArchiveFile(
            'OpenSteamTool.dll',
            _core('2.0.0').length,
            _core('2.0.0'),
          ),
        )
        ..addFile(ArchiveFile.string('xinput1_4.dll', 'fixture'))
        ..addFile(ArchiveFile.string('dwmapi.dll', 'fixture')),
    );
    requests = 0;
    failWrite = false;
    service = KernelService(
      paths: paths,
      settings: settings,
      isSteamRunning: () async => false,
      fileWriter: (file, bytes) async {
        if (failWrite) throw const FileSystemException('Fixture write denied');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
      },
      client: MockClient((request) async {
        requests++;
        if (request.url.path.contains('/releases/download/')) {
          return http.Response.bytes(package, 200);
        }
        if (request.url.path.endsWith('/releases')) {
          return http.Response(
            jsonEncode([
              {
                'tag_name': 'v2.0.0',
                'draft': false,
                'assets': [
                  {
                    'name': 'OpenSteamTool-Release.zip',
                    'size': package.length,
                    'browser_download_url':
                        '$kernelMaintainedRepository/releases/download/v2.0.0/OpenSteamTool-Release.zip',
                  },
                ],
              },
            ]),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'full_name': kernelMaintainedRepository,
            'default_branch': 'main',
          }),
          200,
        );
      }),
    );
    await service.loadLocal();
  });

  tearDown(() async {
    service.dispose();
    settings.dispose();
    await temporary.delete(recursive: true);
  });

  test('installing the checked kernel clears its update flag without another lookup', () async {
    final update = (await service.checkForUpdate())!;
    expect(update.hasUpdate, isTrue);
    final result = await service.switchTo(update.package);
    expect(result.success, isTrue);
    expect(service.installed.version, '2.0.0');
    final lookups = requests;
    expect(service.updateInfo?.hasUpdate, isFalse);
    expect(service.updateInfo?.localVersion, '2.0.0');
    await service.refreshInstallation();
    expect(requests, lookups);
  });

  test(
    'refreshing an externally updated kernel recalculates the known update',
    () async {
      await service.checkForUpdate();
      final lookups = requests;
      await File(p.join(steam.path, 'OpenSteamTool.dll'))
          .writeAsBytes(_core('2.0.1'));
      await service.refreshInstallation();
      expect(service.updateInfo?.hasUpdate, isFalse);
      expect(service.updateInfo?.localVersion, '2.0.1');
      expect(requests, lookups);
    },
  );

  test('restoring an older kernel brings the known update back', () async {
    final update = (await service.checkForUpdate())!;
    final installed = await service.switchTo(update.package);
    expect(installed.success, isTrue);
    expect(service.updateInfo?.hasUpdate, isFalse);
    final lookups = requests;
    expect((await service.restore(installed.backupId!)).success, isTrue);
    expect(service.updateInfo?.hasUpdate, isTrue);
    expect(service.updateInfo?.localVersion, '1.9.0');
    expect(requests, lookups);
  });

  test(
    'a failed installation keeps the update for the restored version',
    () async {
      final update = (await service.checkForUpdate())!;
      failWrite = true;
      final result = await service.switchTo(update.package);
      expect(result.success, isFalse);
      expect(result.rollbackSucceeded, isTrue);
      expect(service.installed.version, '1.9.0');
      expect(service.updateInfo?.hasUpdate, isTrue);
    },
  );
}
