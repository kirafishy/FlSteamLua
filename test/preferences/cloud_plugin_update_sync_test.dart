import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/release_repository.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/preferences/preferences_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late AppPaths paths;
  late SettingsStore settings;
  late CloudService cloud;
  late LibraryService library;
  late TaskCenter tasks;
  late http.Client client;
  PreferencesController? preferences;
  late CloudPluginRelease latest;
  var checks = 0;
  var failDownload = false;
  var failCheck = false;

  CloudPluginRelease release(String tag) {
    final repository = ReleaseRepository.parse(cloudPluginCommunityRepository);
    return CloudPluginRelease(
      repository: repository,
      tag: tag,
      dllUrl: repository.webUrl.resolve(
        '${repository.webUrl.path}/releases/download/$tag/cloud_redirect.dll',
      ),
      checksumUrl: repository.webUrl.resolve(
        '${repository.webUrl.path}/releases/download/$tag/cloud_redirect.dll.sha256',
      ),
    );
  }

  Future<void> waitForCandidate(CloudPluginRelease? value) async {
    final controller = preferences!;
    if (identical(controller.cloudPluginUpdateRelease, value)) return;
    final changed = Completer<void>();
    void inspect() {
      if (identical(controller.cloudPluginUpdateRelease, value) &&
          !changed.isCompleted) {
        changed.complete();
      }
    }

    controller.addListener(inspect);
    try {
      inspect();
      await changed.future.timeout(const Duration(seconds: 5));
    } finally {
      controller.removeListener(inspect);
    }
  }

  Future<void> start({Future<CloudPluginRelease?> Function()? check}) async {
    preferences = PreferencesController(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
      cloud: cloud,
      watchFiles: false,
      supportsStartup: false,
      cloudPluginUpdateCheck: () async {
        checks++;
        if (check != null) return check();
        await cloud.refreshPluginRelease(background: true);
        return latest;
      },
    );
    await preferences!.initialize();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('cloud-update-sync-');
    paths = AppPaths(p.join(root.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    final steam = await Directory(p.join(root.path, 'Steam')).create();
    await File(p.join(steam.path, 'steam.exe')).writeAsBytes([77, 90]);
    await settings.set('steamPath', steam.path);
    await settings.set('autoLibraryRefresh', false);
    await settings.set('autoCheckUpdates', false);
    await settings.set('autoCheckKernelUpdate', false);
    await settings.set('cloudPluginRepository', cloudPluginCommunityRepository);
    latest = release('v2.6.11');
    checks = 0;
    failDownload = false;
    failCheck = false;
    client = MockClient((request) async {
      if (request.url.path.endsWith('/releases')) {
        if (failCheck) return http.Response('check unavailable', 503);
        return http.Response('''
<div class="release-tag-item" data-tag="${latest.tag}">
  <textarea>Fixture release</textarea>
  <div class="releases-download-list">
    <div class="item"><a href="${latest.dllUrl}">DLL</a></div>
    <div class="item"><a href="${latest.checksumUrl}">SHA256</a></div>
  </div>
</div>''', 200);
      }
      if (failDownload) return http.Response('download unavailable', 503);
      final tag = request.url.pathSegments[4];
      final bytes = [77, 90, ...utf8.encode(tag)];
      return request.url.path.endsWith('.sha256')
          ? http.Response('${sha256.convert(bytes)}  cloud_redirect.dll\n', 200)
          : http.Response.bytes(bytes, 200);
    });
    cloud = CloudService(
      paths: paths,
      settings: settings,
      configDirectory: p.join(root.path, 'config'),
      credentialCodec: CredentialCodec(
        protect: (value) => Uint8List.fromList(value),
        unprotect: (value) => Uint8List.fromList(value),
      ),
      processReader: () async => const [],
      capabilityProbe: (_) async => const CloudPluginCapabilities(),
      client: client,
    );
    library = LibraryService(paths: paths, settings: settings);
    tasks = TaskCenter();
    await cloud.setSyncPath(p.join(root.path, 'saves'));
    await cloud.installPlugin(release: release('v2.6.10'));
  });

  tearDown(() async {
    await preferences?.shutdown();
    preferences?.dispose();
    preferences = null;
    await cloud.shutdown();
    cloud.dispose();
    library.dispose();
    tasks.dispose();
    settings.dispose();
    client.close();
    await root.delete(recursive: true);
  });

  test('manual cloud plugin check publishes the sidebar candidate without installation', () async {
    await settings.set(
      'cloudPluginUpdateLastCheckAt',
      DateTime.now().toUtc().toIso8601String(),
    );
    await start();
    expect(checks, 0);
    expect(preferences!.cloudPluginUpdateRelease, isNull);
    final revision = cloud.pluginRevision.value;
    var candidateNotifications = 0;
    void inspect() {
      if (preferences!.cloudPluginUpdateRelease != null) {
        candidateNotifications++;
      }
    }

    preferences!.addListener(inspect);
    try {
      final found = await cloud.refreshPluginRelease();
      expect(found.tag, latest.tag);
      expect(await cloud.pluginUpdateAvailable(found), isTrue);
      await waitForCandidate(found);
      expect(candidateNotifications, greaterThan(0));
      expect(cloud.pluginRevision.value, revision);
      expect((await cloud.installedPluginMetadata())!.tag, 'v2.6.10');
      expect(checks, 0);
    } finally {
      preferences!.removeListener(inspect);
    }
  });

  test('manual cloud plugin check works with automatic checks disabled and installation clears it', () async {
    await settings.set('autoCheckCloudPluginUpdate', false);
    await start();
    expect(preferences!.cloudPluginUpdateRelease, isNull);
    final found = await cloud.refreshPluginRelease();
    await waitForCandidate(found);
    expect(cloud.pluginReleaseChecked.value, same(found));
    expect(preferences!.autoCloudPluginUpdateCheck, isFalse);
    expect(checks, 0);

    await cloud.installPlugin(release: found);
    await waitForCandidate(null);
    expect((await cloud.installedPluginMetadata())!.tag, found.tag);
    expect(checks, 0);
  });

  for (final tag in ['v2.6.10', 'v2.6.9']) {
    test('manual check for $tag clears an obsolete newer candidate', () async {
      await settings.set('autoCheckCloudPluginUpdate', false);
      await start();
      final first = await cloud.refreshPluginRelease();
      await waitForCandidate(first);

      latest = release(tag);
      final found = await cloud.refreshPluginRelease();
      expect(await cloud.pluginUpdateAvailable(found), isFalse);
      await waitForCandidate(null);
      expect(cloud.pluginReleaseChecked.value, same(found));
      expect(checks, 0);
    });
  }

  test(
    'failed manual check does not publish an unconfirmed candidate',
    () async {
      await settings.set('autoCheckCloudPluginUpdate', false);
      await start();
      var resultNotifications = 0;
      void inspect() => resultNotifications++;
      cloud.pluginReleaseChecked.addListener(inspect);
      try {
        failCheck = true;
        await expectLater(
          cloud.refreshPluginRelease(),
          throwsA(isA<HttpException>()),
        );
        expect(cloud.pluginReleaseChecked.value, isNull);
        expect(preferences!.cloudPluginUpdateRelease, isNull);
        expect(resultNotifications, 0);
        expect(checks, 0);
      } finally {
        cloud.pluginReleaseChecked.removeListener(inspect);
      }
    },
  );

  test(
    'failed manual check retains the last confirmed sidebar candidate',
    () async {
      await settings.set('autoCheckCloudPluginUpdate', false);
      await start();
      final found = await cloud.refreshPluginRelease();
      await waitForCandidate(found);
      failCheck = true;
      await expectLater(
        cloud.refreshPluginRelease(),
        throwsA(isA<HttpException>()),
      );
      expect(cloud.pluginReleaseChecked.value, same(found));
      expect(preferences!.cloudPluginUpdateRelease, same(found));
      expect(checks, 0);
    },
  );

  test('cached page lookup does not publish a manual check result', () async {
    await settings.set('autoCheckCloudPluginUpdate', false);
    await start();
    final found = await cloud.cachedPluginRelease();
    expect(found.tag, latest.tag);
    expect(await cloud.cachedPluginRelease(), same(found));
    expect(cloud.pluginReleaseChecked.value, isNull);
    expect(preferences!.cloudPluginUpdateRelease, isNull);
    expect(checks, 0);
  });

  test(
    'an earlier automatic check cannot replace a later manual result',
    () async {
      final pending = Completer<CloudPluginRelease?>();
      final finished = Completer<void>();
      void inspect() {
        if (!finished.isCompleted &&
            settings
                .get<String>('cloudPluginUpdateLastCheckAt', '')
                .isNotEmpty) {
          finished.complete();
        }
      }

      settings.addListener(inspect);
      try {
        await start(check: () => pending.future);
        final found = await cloud.refreshPluginRelease();
        await waitForCandidate(found);
        pending.complete(release('v2.6.10'));
        await finished.future.timeout(const Duration(seconds: 5));
        expect(preferences!.cloudPluginUpdateRelease, same(found));
        expect(checks, 1);
      } finally {
        if (!pending.isCompleted) pending.complete();
        settings.removeListener(inspect);
      }
    },
  );

  test('install clears the candidate without another release lookup', () async {
    await start();
    await waitForCandidate(latest);
    final checksBeforeInstall = checks;
    await cloud.installPlugin(release: latest);
    expect((await cloud.installedPluginMetadata())!.tag, latest.tag);
    await waitForCandidate(null);
    expect(checks, checksBeforeInstall);
  });

  test('installing an older version preserves the newer candidate', () async {
    latest = release('v2.6.12');
    await start();
    await waitForCandidate(latest);
    await cloud.installPlugin(release: release('v2.6.11'));
    await preferences!.shutdown();
    expect(preferences!.cloudPluginUpdateRelease, same(latest));
    expect(checks, 1);
  });

  test('failed installation keeps the candidate and plugin revision', () async {
    await start();
    await waitForCandidate(latest);
    final revision = cloud.pluginRevision.value;
    failDownload = true;
    await expectLater(cloud.installPlugin(release: latest), throwsException);
    expect(cloud.pluginRevision.value, revision);
    expect((await cloud.installedPluginMetadata())!.tag, 'v2.6.10');
    expect(preferences!.cloudPluginUpdateRelease, same(latest));
    expect(checks, 1);
  });

  test('installation keeps a newer release found by a manual check', () async {
    await start();
    await waitForCandidate(latest);
    final installed = latest;
    latest = release('v2.6.12');
    final newer = await cloud.refreshPluginRelease();
    await cloud.installPlugin(release: installed);
    await waitForCandidate(newer);
    expect(checks, 1);
  });

  test('removal clears the candidate without checking releases', () async {
    await start();
    await waitForCandidate(latest);
    await cloud.removePlugin();
    await waitForCandidate(null);
    expect((await cloud.inspectPlugin()).installed, isFalse);
    expect(checks, 1);
  });

  test('restoring an old plugin reuses the known release candidate', () async {
    await start();
    await waitForCandidate(latest);
    await cloud.installPlugin(release: latest);
    await waitForCandidate(null);
    final backup = (await cloud.pluginBackups()).singleWhere(
      (backup) => backup.version == 'v2.6.10',
    );
    await cloud.restorePluginBackup(await cloud.previewPluginRestore(backup));
    final known = cloud.latestPluginRelease;
    await waitForCandidate(known);
    expect(known?.tag, latest.tag);
    expect((await cloud.installedPluginMetadata())!.tag, 'v2.6.10');
    expect(checks, 1);
  });

  test(
    'pending release check cannot restore an already installed candidate',
    () async {
      final pending = Completer<CloudPluginRelease?>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete();
      });
      await start(check: () => pending.future);
      var obsoletePublished = false;
      preferences!.addListener(() {
        obsoletePublished |= preferences!.cloudPluginUpdateRelease != null;
      });
      await cloud.installPlugin(release: latest);
      pending.complete(latest);
      final checked = Completer<void>();
      void inspect() {
        if (settings
                .get<String>('cloudPluginUpdateLastCheckAt', '')
                .isNotEmpty &&
            !checked.isCompleted) {
          checked.complete();
        }
      }

      settings.addListener(inspect);
      try {
        inspect();
        await checked.future.timeout(const Duration(seconds: 5));
        expect(preferences!.cloudPluginUpdateRelease, isNull);
        expect(obsoletePublished, isFalse);
      } finally {
        settings.removeListener(inspect);
      }
      expect(checks, 1);
    },
  );

  test('pending newer release remains available after a different version installs', () async {
    final pending = Completer<CloudPluginRelease?>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete();
    });
    await start(check: () => pending.future);
    await cloud.installPlugin(release: latest);
    final newer = release('v2.6.12');
    pending.complete(newer);
    await waitForCandidate(newer);
    expect(checks, 1);
  });

  test('ordinary refreshes do not trigger release lookups', () async {
    await start();
    await waitForCandidate(latest);
    final revision = cloud.pluginRevision.value;
    await cloud.refresh(includeRemote: false);
    await cloud.refreshStatus();
    expect(cloud.pluginRevision.value, revision);
    expect(preferences!.cloudPluginUpdateRelease, same(latest));
    expect(checks, 1);
  });

  test('disabling automatic checks preserves the known candidate after restoration', () async {
    await start();
    await waitForCandidate(latest);
    await preferences!.setAutoCloudPluginUpdateCheck(false);
    await cloud.installPlugin(release: release('v2.6.9'));
    await preferences!.shutdown();
    expect(preferences!.cloudPluginUpdateRelease, same(latest));
    expect(checks, 1);
  });
}
