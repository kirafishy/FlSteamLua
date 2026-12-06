import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_paths.dart';
import '../core/settings_store.dart';
import '../core/steam_client_status.dart';
import '../core/task_center.dart';
import '../features/achievements/achievement_service.dart';
import '../features/cloud/cloud_service.dart';
import '../features/content_sources/content_import_service.dart';
import '../features/content_sources/content_resolver.dart';
import '../features/content_sources/content_source_registry.dart';
import '../features/kernel/kernel_service.dart';
import '../features/kernel/kernel_setup_service.dart';
import '../features/key_cache/key_cache_service.dart';
import '../features/lan_transfer/lan_transfer_service.dart';
import '../features/library/library_service.dart';
import '../features/logs/app_log_service.dart';
import '../features/logs/log_entry.dart';
import '../features/logs/log_service.dart';
import '../features/manifests/manifest_source_service.dart';
import '../features/network/network_preferences.dart';
import '../features/network/network_proxy.dart';
import '../features/patching/offline_patch_service.dart';
import '../features/patching/goldberg_game_info_service.dart';
import '../features/patching/patch_library.dart';
import '../features/patching/patching_service.dart';
import '../features/preferences/preferences_controller.dart';
import '../features/steam_protocol/steam_protocol_service.dart';
import '../features/store/store_service.dart';
import '../features/tools/tools_page.dart';
import '../platform/desktop/update_service.dart';
import '../platform/windows/dedicated_steam_launcher.dart';
import '../platform/windows/dedicated_steam_shortcut.dart';
import 'trainer_lifecycle.dart';
import 'data_management_service.dart';
import '../ui/localization.dart';

final appServicesProvider = Provider<AppServices>((ref) {
  throw StateError('AppServices must be installed at the application root');
});

class AppServices extends ChangeNotifier {
  AppServices(this.paths) {
    settings = SettingsStore(paths);
    _httpOverrides = AppHttpOverrides(
      settings,
      previous: HttpOverrides.current,
    );
    HttpOverrides.global = _httpOverrides;
    store = StoreService(settings: settings);
    network = NetworkPreferences(settings);
    dedicatedSteamLauncher = DedicatedSteamLauncher();
    dedicatedSteamShortcut = DedicatedSteamShortcut();
    library = LibraryService(
      paths: paths,
      settings: settings,
      dedicatedLauncher: dedicatedSteamLauncher,
      canApplyManifestOverrides: () async {
        await kernel.refreshInstallation();
        return kernel.installed.installed && kernel.installed.enabled;
      },
    );
    steamStatus = SteamClientStatus(
      actions: library.processActions,
      settings: settings,
    );
    achievements = AchievementService(accountReader: library.listAccounts);
    manifests = ManifestSourceService(paths: paths, settings: settings);
    keyCache = KeyCacheService(paths: paths, settings: settings);
    contentSources = ContentSourceRegistry(
      manifests: manifests,
      keyCache: keyCache,
      settings: settings,
    );
    kernel = KernelService(
      paths: paths,
      settings: settings,
      createDedicatedShortcut: () async {
        await dedicatedSteamLauncher.prepare(
          steamRoot: kernel.steamRoot,
          kernelRoot: kernel.installRoot,
        );
        return dedicatedSteamShortcut.create(
          appExecutable: Platform.resolvedExecutable,
          kernelRoot: kernel.installRoot,
        );
      },
      removeDedicatedShortcut: dedicatedSteamShortcut.remove,
      manifestCodeSources: () => contentSources.sources
          .where(
            (source) =>
                source.enabled &&
                source.capabilities.contains(
                  ContentCapability.manifestRequestCodes,
                ),
          )
          .toList(),
      resolveManifestRequestCode:
          ({
            required sourceId,
            required appId,
            required depotId,
            required gid,
          }) async {
            final payload = await contentSources.fetch(
              sourceId,
              appId,
              requestedCapabilities: {ContentCapability.manifestRequestCodes},
              manifestRequest: (depotId: depotId, manifestId: gid),
            );
            return payload.requestCodes
                .where(
                  (value) =>
                      value.depotId == depotId && value.manifestId == gid,
                )
                .firstOrNull
                ?.requestCode;
          },
    );
    contentResolver = ContentResolver(contentSources);
    contentImporter = ContentImportService(library: library);
    cloud = CloudService(
      paths: paths,
      settings: settings,
      kernelRoot: () => kernel.installRoot,
    );
    kernelSetup = KernelSetupService(
      kernel: kernel,
      cloud: cloud,
      steam: library.processActions,
    );
    steam = SteamProtocolService(paths: paths, settings: settings);
    lanTransfer = LanTransferService(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
    );
    tools = ToolsController(
      library: library,
      contentSources: contentSources,
      steam: steam,
      appPaths: paths,
      settings: settings,
      tasks: tasks,
      kernel: kernel,
    );
    patching = PatchingService(paths: paths, settings: settings);
    patches = PatchLibrary(paths: paths, onlineFix: tools.onlineFix);
    offlinePatch = OfflinePatchService(paths: paths, settings: settings);
    goldbergGameInfo = GoldbergGameInfoService(
      settings: settings,
      steam: steam,
    );
    preferences = PreferencesController(
      paths: paths,
      settings: settings,
      library: library,
      tasks: tasks,
      keyCacheUpdateDue: () => tasks.run(
        localizationsFor(settings.language).updateKeySubscriptions,
        (task) => keyCache.updateDue(task: task),
      ),
      kernelUpdateCheck: () async {
        await kernel.loadLocal();
        if (!kernel.installed.installed ||
            kernel.sourceMode == KernelSourceMode.local) {
          return;
        }
        await tasks.run(
          localizationsFor(settings.language).checkKernelUpdate,
          (task) => kernel.checkForUpdate(context: task),
        );
      },
      cloudPluginUpdateCheck: () async {
        final installed = await cloud.inspectPlugin();
        if (!installed.installed) return null;
        return tasks.run(
          localizationsFor(settings.language).checkCloudPluginUpdate,
          (task) async {
            final release = await cloud.refreshPluginRelease(context: task);
            final installation = await cloud.installedPluginMetadata();
            final currentVersion =
                installed.managedVersion ?? installed.version;
            final sourceChanged =
                installation != null &&
                installation.repository != release.repository.value;
            return currentVersion == null ||
                    sourceChanged ||
                    compareVersions(release.tag, currentVersion) > 0
                ? release
                : null;
          },
        );
      },
    );
    settings.addListener(_settingsChanged);
    applicationLog = AppLogService(paths: paths)..attachTasks(tasks);
    logs = LogService(
      application: applicationLog,
      kernelRoot: () => kernel.installRoot,
      steamRoot: () => settings.steamPath,
    );
    _trainerLifecycle = TrainerLifecycle(
      library: library,
      trainers: tools.trainers,
      tasks: tasks,
      settings: settings,
    );
  }

  final AppPaths paths;
  late final AppLogService applicationLog;
  late final LogService logs;
  late final SettingsStore settings;
  late final LibraryService library;
  late final ManifestSourceService manifests;
  late final KernelService kernel;
  late final KernelSetupService kernelSetup;
  late final KeyCacheService keyCache;
  late final ContentSourceRegistry contentSources;
  late final ContentResolver contentResolver;
  late final ContentImportService contentImporter;
  late final CloudService cloud;
  late final SteamProtocolService steam;
  late final LanTransferService lanTransfer;
  late final ToolsController tools;
  late final PatchingService patching;
  late final PatchLibrary patches;
  late final OfflinePatchService offlinePatch;
  late final GoldbergGameInfoService goldbergGameInfo;
  late final TrainerLifecycle _trainerLifecycle;
  late final PreferencesController preferences;
  late final DataManagementService dataManagement = DataManagementService(
    paths: paths,
    setStorageLocation: setStorageLocation,
    lanCacheStats: () => lanTransfer.chunkCacheStats(),
    clearLanCache: () => lanTransfer.clearChunkCache(),
    clearMemoryCache: () => keyCache.clearMemoryCache(),
    clearImageCache: () {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    },
  );
  final TaskCenter tasks = TaskCenter();
  late final StoreService store;
  late final NetworkPreferences network;
  late final DedicatedSteamLauncher dedicatedSteamLauncher;
  late final DedicatedSteamShortcut dedicatedSteamShortcut;
  late final AppHttpOverrides _httpOverrides;
  late final AchievementService achievements;
  late final SteamClientStatus steamStatus;
  bool initialized = false;
  final List<String> startupErrors = [];

  void _settingsChanged() {
    paths.configureStorageLocations(settings.storageLocations);
    applicationLog.setCaptureEnabled(settings.appLogCaptureEnabled);
    store.language = steamLanguageFor(settings.language);
    final region = settings
        .get<String>('storeCountryCode', 'CN')
        .trim()
        .toUpperCase();
    if (RegExp(r'^[A-Z]{2}$').hasMatch(region)) {
      store.countryCode = region;
    }
    unawaited(_syncDedicatedLaunchConfig());
  }

  Future<void> _syncDedicatedLaunchConfig() async {
    if (kernel.installMode != KernelInstallMode.dedicatedDirectory) return;
    try {
      await dedicatedSteamLauncher.prepare(
        steamRoot: kernel.steamRoot,
        kernelRoot: kernel.installRoot,
      );
    } catch (_) {}
  }

  Future<void> initialize() async {
    await paths.initialize();
    try {
      await settings.load();
    } catch (error) {
      startupErrors.add('Settings: $error');
    }
    paths.configureStorageLocations(settings.storageLocations);
    await paths.initialize();
    applicationLog.setCaptureEnabled(settings.appLogCaptureEnabled);
    await applicationLog.initialize();
    try {
      await kernel.syncManifestConfiguration();
    } catch (error) {
      startupErrors.add('Kernel manifest proxy: $error');
    }
    try {
      await library.scan();
      if (settings.steamPath.isEmpty && library.steamPath != null) {
        await settings.set('steamPath', library.steamPath!);
      }
    } catch (error) {
      startupErrors.add('Steam: $error');
    }
    try {
      await manifests.initialize();
    } catch (error) {
      startupErrors.add('Manifest sources: $error');
    }
    try {
      await tools.initialize();
    } catch (error) {
      startupErrors.add('Tools: $error');
    }
    try {
      await keyCache.load();
    } catch (error) {
      startupErrors.add('Key subscriptions: $error');
    }
    try {
      await lanTransfer.initializeIfReceiving();
    } catch (error) {
      startupErrors.add('LAN transfer: $error');
    }
    await library.startProcessMonitoring();
    steamStatus.start();
    try {
      await preferences.initialize();
    } catch (error) {
      startupErrors.add('Preferences: $error');
    }
    initialized = true;
    for (final error in startupErrors) {
      applicationLog.record(LogLevel.error, 'startup', error);
    }
    notifyListeners();
  }

  Future<void> setStorageLocation(String name, String? path) async {
    final previous = settings.storageLocations[name];
    await settings.setStorageLocation(name, path);
    try {
      paths.configureStorageLocations(settings.storageLocations);
      await paths.initialize();
      if (name == 'logs') await applicationLog.reopen();
    } catch (_) {
      await settings.setStorageLocation(name, previous);
      paths.configureStorageLocations(settings.storageLocations);
      rethrow;
    }
  }

  Future<void> shutdown() async {
    steamStatus.stop();
    tasks.requestCancellation();
    await cloud.shutdown();
    await preferences.shutdown();
    await library.stopProcessMonitoring();
    await _trainerLifecycle.stop();
    await tools.shutdown();
    await lanTransfer.shutdown();
    await tasks.cancelAndWait();
    await steam.stopCustomStatus();
    await achievements.close();
    logs.stop();
    await settings.flush();
    await applicationLog.flush();
  }

  @override
  void dispose() {
    logs.dispose();
    applicationLog.dispose();
    steamStatus.dispose();
    preferences.dispose();
    _trainerLifecycle.detach();
    settings.removeListener(_settingsChanged);
    patches.dispose();
    patching.dispose();
    offlinePatch.close();
    goldbergGameInfo.close();
    tools.dispose();
    lanTransfer.dispose();
    library.dispose();
    achievements.dispose();
    contentSources.dispose();
    manifests.dispose();
    kernelSetup.dispose();
    kernel.dispose();
    keyCache.dispose();
    cloud.dispose();
    steam.dispose();
    store.dispose();
    network.dispose();
    tasks.dispose();
    if (HttpOverrides.current == _httpOverrides) {
      HttpOverrides.global = _httpOverrides.previous;
    }
    settings.dispose();
    super.dispose();
  }
}
