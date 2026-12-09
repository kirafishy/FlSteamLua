import '../features/library/game_picker_sheet.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/game_entry.dart';
import '../core/task_center.dart';
import '../features/achievements/achievements_page.dart';
import '../features/cloud/cloud_page.dart';
import '../features/cloud/cloud_redirect_plugin_page.dart';
import '../features/cloud/cloud_service.dart';
import '../features/cloud/cloud_workflows.dart';
import '../features/dlc_management/lua_dlc_page.dart';
import '../features/family_sharing/family_sharing_page.dart';
import '../features/kernel/kernel_settings_page.dart';
import '../features/lan_transfer/lan_transfer_models.dart';
import '../features/lan_transfer/lan_transfer_page.dart';
import '../features/library/game_file_validation.dart';
import '../features/patching/patching_page.dart';
import '../features/patching/offline_patch_page.dart';
import '../features/patching/game_patch_navigation_page.dart';
import '../features/steam_protocol/steam_account_page.dart';
import '../features/steam_protocol/steam_avatar.dart';
import '../features/steam/steam_close_action.dart';
import '../features/store/store_page.dart';
import '../features/store/store_service.dart';
import '../features/tools/tools_page.dart';
import '../features/tools/steam_extraction_pages.dart';
import '../features/tools/online/online_pages.dart';
import '../features/content_sources/content_import_dialog.dart';
import '../features/content_sources/direct_content_entry_dialog.dart';
import '../features/content_sources/content_sources_page.dart';
import '../platform/desktop/update_service.dart';
import '../ui/ui.dart' as ui;
import 'app_services.dart';
import 'app_window_header.dart';
import 'dashboard_page.dart';
import 'game_detail_page.dart';
import 'library_page.dart';
import 'settings_page.dart';
import 'task_panel.dart';
import 'widgets.dart';
import '../ui/localization.dart';

enum _ShellTab {
  dashboard,
  library,
  store,
  achievements,
  cloud,
  familySharing,
  tools,
  settings,
  contentSources,
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.services});
  final AppServices services;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _storeActivation = OptionalMethodChannel(
    'flsteamlua/store_activation',
  );
  Future<void> _storeRequests = Future.value();
  final _navigators = List.generate(
    _ShellTab.values.length,
    (_) => GlobalKey<NavigatorState>(),
  );
  late final PageController _pages;
  late final ValueNotifier<int> _activePage;
  final _libraryRequests = ValueNotifier<int>(0);
  late final _pageNavigators = List.generate(
    _navigators.length,
    (index) => Navigator(
      key: _navigators[index],
      onGenerateRoute: (_) => MaterialPageRoute(
        builder: (context) => ui.SheetCoverSnapshot(
          cover: ui.sheetCoverOf(context),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              services.settings,
              services.library,
              if (index == 1) _libraryRequests,
            ]),
            builder: (_, _) => _page(index),
          ),
        ),
      ),
    ),
  );
  late int _index;
  late bool _rememberLastTab;
  int _navigationDirection = 1;
  int _navigationNonce = 0;
  int _libraryTab = 0;
  int _libraryTabRequest = 0;
  late bool _sidebarExpanded;
  late bool _sidebarPersisted;
  final Set<String> _promptedLanOffers = {};
  final Set<String> _promptedUpdates = {};
  AppServices get services => widget.services;

  @override
  void initState() {
    super.initState();
    _rememberLastTab = services.settings.rememberLastTab;
    final initial = _rememberLastTab
        ? _ShellTab.values.asNameMap()[services.settings.lastTab]
        : null;
    _index = (initial ?? _ShellTab.dashboard).index;
    _pages = PageController(initialPage: _index);
    _activePage = ValueNotifier(_index)..addListener(_saveActiveTab);
    _sidebarExpanded = services.settings.sidebarExpanded;
    _sidebarPersisted = _sidebarExpanded;
    services.addListener(_servicesChanged);
    services.settings.addListener(_settingsChanged);
    services.lanTransfer.addListener(_lanTransferChanged);
    services.preferences.addListener(_updateStateChanged);
    services.kernel.addListener(_updateStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showStartupErrors();
      _updateStateChanged();
      if (Platform.isWindows) {
        _storeActivation.setMethodCallHandler((call) async {
          if (call.method == 'pending') _handleStoreRequests();
        });
        _handleStoreRequests();
      }
    });
  }

  void _handleStoreRequests() {
    // Keep later clicks queued while the user is working through a preview.
    _storeRequests = _storeRequests
        .then((_) async {
          while (mounted) {
            final id = await _storeActivation.invokeMethod<int>('takePending');
            if (id == null || !mounted) return;
            final game = GameEntry(
              appId: id,
              name: context.l10n.appIdFallback('$id'),
            );
            await _addStoreGame(
              game,
              resolveStoreDetails: false,
              useRootNavigator: true,
            );
          }
        })
        .catchError((Object error) {
          if (mounted) ui.showAppError(context, error);
        });
  }

  void _showStartupErrors() {
    final errors = List<String>.of(services.startupErrors);
    if (errors.isEmpty) return;
    services.startupErrors.clear();
    ui.showAppFeedback(
      context,
      context.l10n.startupConfigurationIncomplete(errors.length.toString()),
      level: ui.MessageLevel.error,
      actionState: ui.MessageActionState(
        actionText: context.l10n.details,
        action: () => ui.AppDialogs.alert(
          context,
          title: context.l10n.startupConfiguration,
          message: errors.join('\n'),
        ),
      ),
    );
  }

  void _servicesChanged() {
    if (mounted) _showStartupErrors();
  }

  void _settingsChanged() {
    final remember = services.settings.rememberLastTab;
    if (remember != _rememberLastTab) {
      _rememberLastTab = remember;
      if (remember) _saveActiveTab();
    }
    final persisted = services.settings.sidebarExpanded;
    if (persisted == _sidebarPersisted) return;
    _sidebarPersisted = persisted;
    if (mounted) setState(() => _sidebarExpanded = persisted);
  }

  void _saveActiveTab() {
    if (_rememberLastTab) {
      final tab = _ShellTab.values[_activePage.value];
      unawaited(
        showAction(context, () => services.settings.saveLastTab(tab.name)),
      );
    }
  }

  void _lanTransferChanged() {
    if (!mounted) return;
    final offers = services.lanTransfer.offers;
    _promptedLanOffers.retainAll(offers.map((offer) => offer.bundleId));
    final pending = offers
        .where((offer) => !_promptedLanOffers.contains(offer.bundleId))
        .firstOrNull;
    if (pending == null) return;
    _promptedLanOffers.add(pending.bundleId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_openIncomingLanTransfer(pending));
    });
  }

  void _updateStateChanged() {
    if (!mounted) return;
    final appRelease = services.preferences.updateRelease;
    if (appRelease != null) {
      _notifyUpdateOnce(
        'app:${appRelease.url}',
        context.l10n.applicationUpdateAvailable(appRelease.version),
        () => unawaited(_showApplicationUpdate(appRelease)),
        context.l10n.applicationUpdates,
      );
    }
    final kernelInfo = services.kernel.updateInfo;
    if (kernelInfo?.hasUpdate == true) {
      _notifyUpdateOnce(
        'kernel:${kernelInfo!.package.repository}:${kernelInfo.package.version}',
        context.l10n.kernelUpdateNotification(kernelInfo.package.version),
        () => unawaited(_showKernelUpdate()),
        context.l10n.kernel,
      );
    }
    final cloudRelease = services.preferences.cloudPluginUpdateRelease;
    if (cloudRelease != null) {
      _notifyUpdateOnce(
        'cloud:${cloudRelease.id}',
        context.l10n.cloudPluginUpdateNotification(cloudRelease.tag),
        () => unawaited(_showCloudPluginUpdate(cloudRelease)),
        context.l10n.cloudRedirectPlugin,
      );
    }
  }

  void _notifyUpdateOnce(
    String key,
    String message,
    VoidCallback action,
    String actionText,
  ) {
    if (!_promptedUpdates.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ui.showAppFeedback(
        context,
        message,
        level: ui.MessageLevel.warning,
        actionState: ui.MessageActionState(
          actionText: actionText,
          action: action,
        ),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openIncomingLanTransfer(LanTransferOffer offer) async {
    final session = await showLanTransferReceiveSheet(
      context,
      service: services.lanTransfer,
      offer: offer,
    );
    if (session == null || !mounted) return;
    _push(
      LanTransferSessionPage(
        service: services.lanTransfer,
        settings: services.settings,
        session: session,
      ),
    );
  }

  void _toggleSidebar() {
    final next = !_sidebarExpanded;
    setState(() => _sidebarExpanded = next);
    _sidebarPersisted = next;
    unawaited(services.settings.set('sidebarExpanded', next));
  }

  @override
  void dispose() {
    if (Platform.isWindows) _storeActivation.setMethodCallHandler(null);
    services.removeListener(_servicesChanged);
    services.settings.removeListener(_settingsChanged);
    services.lanTransfer.removeListener(_lanTransferChanged);
    services.preferences.removeListener(_updateStateChanged);
    services.kernel.removeListener(_updateStateChanged);
    _pages.dispose();
    _activePage.dispose();
    _libraryRequests.dispose();
    super.dispose();
  }

  void _select(int index) => setState(() {
    if (_index != index) {
      _navigationDirection = index > _index ? 1 : -1;
      _navigationNonce++;
    }
    _index = index;
    _activePage.value = index;
    _pages.jumpToPage(index);
  });

  void _openLibrary(int tab) => setState(() {
    _libraryTab = tab;
    _libraryTabRequest++;
    _libraryRequests.value = _libraryTabRequest;
    _index = 1;
    _navigationDirection = 1;
    _navigationNonce++;
    _activePage.value = 1;
    _pages.jumpToPage(1);
  });

  Future<void> _push(Widget page, {bool useRootNavigator = false}) async =>
      (useRootNavigator
              ? Navigator.of(context, rootNavigator: true)
              : _navigators[_index].currentState!)
          .push(
            ui.buildAppPageRoute<void>(
              builder: (_) => page,
              reduceMotion: MediaQuery.disableAnimationsOf(context),
            ),
          );

  Widget _secondary(String title, Widget page) => Scaffold(body: page);

  Widget _detail(GameEntry game) => GameDetailPage(
    services: services,
    game: game,
    onDestination: _destination,
    onOpenGame: (context, game) => Navigator.of(context).push(
      ui.buildAppPageRoute<void>(
        builder: (_) => _detail(game),
        reduceMotion: MediaQuery.disableAnimationsOf(context),
      ),
    ),
  );

  void _destination(String destination, GameEntry game) {
    final target = switch (destination) {
      'achievements' => 3,
      'cloud' => 4,
      _ => -1,
    };
    if (target >= 0) {
      _push(
        target == 3
            ? AchievementsPage(
                service: services.achievements,
                library: services.library,
                steamRunningReader: services.library.isSteamRunning,
                games: services.library.games,
                steamPath: services.settings.steamPath,
                settings: services.settings,
                selectedGame: game,
                language: services.settings.language,
              )
            : CloudPage(
                service: services.cloud,
                library: services.library,
                game: game,
                games: services.library.games,
                tasks: services.tasks,
                steamProcess: services.library.processActions,
              ),
      );
    } else if (destination == 'lua_dlc_management') {
      _openLuaDlcManagement(game);
    } else if (destination == 'key_cache') {
      _openKeyCache(game);
    } else if (destination == 'patch_settings') {
      _openPatches(game);
    } else if (destination == 'lua_extraction') {
      _push(
        LuaExtractionPage(
          paths: services.paths,
          settings: services.settings,
          tasks: services.tasks,
          steam: services.steam,
          game: game,
        ),
      );
    } else if (destination == 'denuvo_extraction') {
      _push(
        DenuvoExtractionPage(
          library: services.library,
          paths: services.paths,
          settings: services.settings,
          tasks: services.tasks,
          achievements: services.achievements,
          game: game,
          games: services.library.games,
        ),
      );
    } else if (destination == 'trainers') {
      _openTrainers(game);
    } else if (destination == 'onlinefix') {
      _openOnlineFix(game);
    } else if (destination == 'manifest_sources') {
      _openManifestSources();
    } else {
      _openTools(game);
    }
  }

  void _settings() => _select(_ShellTab.settings.index);

  Future<void> _showApplicationUpdate(ApplicationRelease release) =>
      showApplicationUpdateFlow(
        context: context,
        services: services,
        release: release,
      );

  Future<void> _showKernelUpdate() async {
    final info = services.kernel.updateInfo;
    if (info?.hasUpdate != true || !mounted) return;
    final package = info!.package;
    if (await showKernelUpdateSheet(context, info) != true ||
        !mounted ||
        !await confirmAndStopSteam(context, services.library.processActions) ||
        !mounted) {
      return;
    }
    try {
      final result = await services.tasks.run(
        context.l10n.switchKernel,
        (task) => services.kernel.switchTo(package, context: task),
      );
      if (!mounted) return;
      if (!result.success) {
        ui.showAppError(context, result.message);
        return;
      }
      ui.showAppSuccess(context, result.message);
      try {
        await services.kernel.checkForUpdate();
      } catch (_) {}
    } on TaskCancelled {
      if (mounted) {
        ui.showAppFeedback(context, context.l10n.operationCancelled);
      }
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  Future<void> _showCloudPluginUpdate(CloudPluginRelease release) =>
      showAction(context, () async {
        final status = await services.cloud.inspectPlugin();
        final installation = await services.cloud.installedPluginMetadata();
        if (!mounted) return;
        final download = await showCloudPluginUpdateSheet(
          context,
          release: release,
          status: status,
          installation: installation,
        );
        if (download != true || !mounted) return;
        if (!await confirmCloudOperation(
              context,
              title: context.l10n.installOrUpdatePlugin,
              details: [(context.l10n.path, status.path)],
              steam: services.library.processActions,
              stopSteam: true,
              backup: status.installed,
            ) ||
            !mounted) {
          return;
        }
        await runCloudOperation(
          context,
          services.cloud,
          title: context.l10n.installOrUpdatePlugin,
          tasks: services.tasks,
          action: (task) =>
              services.cloud.installPlugin(context: task, release: release),
          success: context.l10n.cloudConfigurationSavedRestart,
        );
      });

  Future<void> _steamFiles() => _push(SteamFilesPage(services: services));

  Future<void> _chooseToolGame() async {
    final game = await showGamePickerSheet(context, services.library.games);
    if (game != null && mounted) _openTools(game);
  }

  void _showTasks() => ui.showModalSideSheet<void>(
    context: context,
    builder: (_) => TaskPanel(
      tasks: services.tasks,
      onTaskPressed: (task) {
        final outputPath = task.outputPath;
        if (task.status == TaskStatus.succeeded && outputPath != null) {
          final path = outputPath;
          unawaited(_openTaskOutput(path));
          return;
        }
        final actionId = task.actionId;
        if (actionId == null) return;
        final session = services.lanTransfer.sessionForTask(actionId);
        if (session == null) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _push(
            LanTransferSessionPage(
              service: services.lanTransfer,
              settings: services.settings,
              session: session,
            ),
          );
        });
      },
      onCancelTask: (task) {
        final actionId = task.actionId;
        if (actionId != null) {
          unawaited(
            showAction(
              context,
              () => services.lanTransfer.cancelTask(actionId),
            ),
          );
        }
      },
    ),
  );

  Future<void> _openTaskOutput(String path) async {
    try {
      final type = await FileSystemEntity.type(path);
      if (type == FileSystemEntityType.notFound) {
        if (mounted) {
          ui.showAppError(context, context.l10n.outputDirectoryDoesNotExist);
        }
        return;
      }
      if (type == FileSystemEntityType.directory) {
        await Process.start('explorer.exe', [
          Directory(path).absolute.path,
        ], mode: ProcessStartMode.detached);
      } else {
        await Process.start('explorer.exe', [
          '/select,${File(path).absolute.path}',
        ], mode: ProcessStartMode.detached);
      }
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  void _openLuaDlcManagement(GameEntry game) => _push(
    LuaDlcPage(
      game: game,
      library: services.library,
      store: services.store,
      sources: services.contentSources,
      resolver: services.contentResolver,
      tasks: services.tasks,
    ),
  );

  void _openKeyCache([GameEntry? game]) {
    if (game == null) {
      _openManifestSources();
    } else {
      _addStoreGame(game);
    }
  }

  void _openManifestSources() => _select(_ShellTab.contentSources.index);

  void _openTrainers([GameEntry? game]) => _push(
    TrainerToolsPage(
      appPaths: services.paths,
      settings: services.settings,
      tasks: services.tasks,
      game: game,
      service: services.tools.trainers,
    ),
  );

  void _openOnlineFix([GameEntry? game]) => _push(
    GamePatchDownloadPage(
      tasks: services.tasks,
      tools: services.tools.service,
      library: services.patches,
      patching: services.patching,
      initialSource: PatchAcquisitionSource.onlineFix,
      game: game,
      games: services.library.games,
    ),
  );

  void _openPatches([GameEntry? game]) => _push(
    GamePatchNavigationPage(
      game: game,
      onOpenDownloads: (game) => _push(
        GamePatchDownloadPage(
          tasks: services.tasks,
          tools: services.tools.service,
          library: services.patches,
          patching: services.patching,
          game: game,
          games: services.library.games,
        ),
      ),
      onOpenLocalPatches: (game) => _push(
        PatchManagerPage(
          paths: services.paths,
          settings: services.settings,
          tasks: services.tasks,
          tools: services.tools.service,
          library: services.patches,
          patching: services.patching,
          game: game,
          games: services.library.games,
          onVerifyFiles: _validateGameFiles,
          currentAccountReader: () async =>
              (await services.library.listAccounts())
                  .where((account) => account.mostRecent)
                  .firstOrNull,
        ),
      ),
      onOpenOfflinePatch: _openOfflinePatch,
    ),
  );

  void _openOfflinePatch(GameEntry? game) => _push(
    OfflinePatchPage(
      service: services.offlinePatch,
      infoGenerator: services.goldbergGameInfo,
      tasks: services.tasks,
      game: game,
      games: services.library.games,
      loadSteamAccounts: services.library.listAccounts,
      loadGameSteamLanguage: services.library.readGameSteamLanguage,
    ),
  );

  Future<void> _validateGameFiles(GameEntry game) => requestGameFileValidation(
    context,
    game: game,
    library: services.library,
    tasks: services.tasks,
  );

  void _openFeature(String feature) {
    switch (feature) {
      case 'content_sources':
      case 'manifests':
      case 'subscriptions':
        _openManifestSources();
      case 'key_cache':
        _openKeyCache();
      case 'trainers':
        _openTrainers();
      case 'onlinefix':
        _openOnlineFix();
      case 'kernel':
        _push(
          KernelSettingsPage(
            service: services.kernel,
            tasks: services.tasks,
            settings: services.settings,
            steamProcess: services.library.processActions,
          ),
        );
      case 'cloud':
        _select(_ShellTab.cloud.index);
      case 'family_sharing':
        _select(_ShellTab.familySharing.index);
      case 'achievements':
        _select(_ShellTab.achievements.index);
      case 'settings':
        _settings();
      default:
        _openTools();
    }
  }

  void _openTools([GameEntry? game]) {
    if (game == null) {
      _select(_ShellTab.tools.index);
      return;
    }
    _push(
      _secondary(
        context.l10n.tools2,
        ToolsPage(
          appPaths: services.paths,
          settings: services.settings,
          tasks: services.tasks,
          selectedGame: game,
          games: services.library.games,
          controller: services.tools,
          onOpenPatches: _openPatches,
          onChooseGame: _chooseToolGame,
          lanTransfer: services.lanTransfer,
          steam: services.steam,
          achievements: services.achievements,
          onGameChanged: () => services.library.scan(),
          logs: services.logs,
        ),
      ),
    );
  }

  Future<void> _addStoreGame(
    GameEntry game, {
    String? initialLuaSourceId,
    bool resolveStoreDetails = true,
    bool useRootNavigator = false,
  }) async {
    if (resolveStoreDetails) {
      late final StoreGameDetails resolvedDetails;
      try {
        resolvedDetails = await services.store.details(game.appId);
      } catch (error) {
        if (mounted) ui.showAppError(context, error);
        return;
      }
      if (!mounted) return;
      if (resolvedDetails.isDlc) {
        final parent = resolvedDetails.parentGame;
        if (parent == null) {
          ui.showAppError(context, context.l10n.baseGameUnavailable);
          return;
        }
        ui.showAppFeedback(context, context.l10n.dlcAddRedirectedToBaseGame);
        await _push(
          _detail(parent.toGameEntry()),
          useRootNavigator: useRootNavigator,
        );
        return;
      }
      game = resolvedDetails.toGameEntry();
    }
    if (services.settings.steamPath.isEmpty) {
      await _push(
        SteamFilesPage(services: services),
        useRootNavigator: useRootNavigator,
      );
      if (!mounted || services.settings.steamPath.isEmpty) return;
    }
    if (!mounted) return;
    final result = await showContentImportDialog(
      context,
      registry: services.contentSources,
      resolver: services.contentResolver,
      importer: services.contentImporter,
      tasks: services.tasks,
      appId: game.appId,
      gameName: game.name,
      initialLuaSourceId: initialLuaSourceId,
    );
    if (result != null &&
        result.written.isNotEmpty &&
        (game.coverUrl ?? '').isNotEmpty) {
      await services.library.updateGameMetadata(
        game.appId,
        name: game.name,
        coverUrl: game.coverUrl,
      );
    }
  }

  Future<void> _directContentEntry() async {
    final selection = await showDirectContentEntryDialog(context);
    if (selection == null || !mounted) return;
    await _addStoreGame(selection.game, resolveStoreDetails: false);
  }

  Widget _page(int index) => switch (_ShellTab.values[index]) {
    _ShellTab.dashboard => DashboardPage(
      services: services,
      onNavigate: _select,
      detailBuilder: _detail,
      onSettings: _steamFiles,
      onOpenFeature: _openFeature,
      onLibraryTab: _openLibrary,
      onShowTasks: _showTasks,
    ),
    _ShellTab.library => LibraryPage(
      services: services,
      detailBuilder: _detail,
      onSettings: _steamFiles,
      onDestination: _destination,
      initialTab: _libraryTab,
      tabRequest: _libraryTabRequest,
    ),
    _ShellTab.store => StorePage(
      service: services.store,
      language: services.settings.language,
      onOpenGame: (game) => _navigators[2].currentState?.push(
        ui.buildAppPageRoute<void>(builder: (_) => _detail(game)),
      ),
      onAddGame: _addStoreGame,
      onDirectEntry: _directContentEntry,
    ),
    _ShellTab.achievements => AchievementsPage(
      service: services.achievements,
      library: services.library,
      steamRunningReader: services.library.isSteamRunning,
      games: services.library.games,
      steamPath: services.settings.steamPath,
      settings: services.settings,
      language: services.settings.language,
    ),
    _ShellTab.cloud => CloudPage(
      service: services.cloud,
      library: services.library,
      games: services.library.games,
      tasks: services.tasks,
      steamProcess: services.library.processActions,
    ),
    _ShellTab.familySharing => FamilySharingPage(
      kernel: services.kernel,
      games: services.library.games,
      onOpenKernel: () => _openFeature('kernel'),
    ),
    _ShellTab.tools => ToolsPage(
      appPaths: services.paths,
      settings: services.settings,
      tasks: services.tasks,
      games: services.library.games,
      controller: services.tools,
      onOpenPatches: _openPatches,
      onChooseGame: _chooseToolGame,
      lanTransfer: services.lanTransfer,
      steam: services.steam,
      achievements: services.achievements,
      logs: services.logs,
      onGameChanged: () => services.library.scan(),
    ),
    _ShellTab.settings => SettingsPage(services: services, onOpenPage: _push),
    _ShellTab.contentSources => ContentSourcesPage(
      registry: services.contentSources,
      tasks: services.tasks,
      onImportLocal: () => importLibraryFiles(context, services),
    ),
  };

  Widget _taskFooter(double progress) {
    final count = services.tasks.runningCount;
    return _FooterButton(
      icon: Icons.download_outlined,
      glyph: ui.AppGlyphs.logs,
      label: context.l10n.tasks,
      progress: progress,
      compactBadgeCount: count == 0 ? null : count,
      trailing: count == 0
          ? null
          : Badge(
              label: Text('$count'),
              child: const SizedBox.square(dimension: 20),
            ),
      onTap: _showTasks,
    );
  }

  Widget _updateFooter(double progress) => ListenableBuilder(
    listenable: Listenable.merge([services.preferences, services.kernel]),
    builder: (context, _) {
      final release = services.preferences.updateRelease;
      final kernel = services.kernel.updateInfo;
      final cloud = services.preferences.cloudPluginUpdateRelease;
      final hasKernelUpdate = kernel?.hasUpdate == true;
      final count =
          (release == null ? 0 : 1) +
          (hasKernelUpdate ? 1 : 0) +
          (cloud == null ? 0 : 1);
      if (count == 0) return const SizedBox.shrink();
      return ui.CommonPopupBox(
        popupBuilder: (_) => ui.CommonPopupMenu(
          items: [
            if (release != null)
              ui.CommonPopupMenuItem(
                label: context.l10n.applicationUpdateAvailable(release.version),
                glyph: ui.AppGlyphs.export,
                onPressed: () => unawaited(_showApplicationUpdate(release)),
              ),
            if (hasKernelUpdate)
              ui.CommonPopupMenuItem(
                label: context.l10n.kernelUpdateNotification(
                  kernel!.package.version,
                ),
                glyph: ui.AppGlyphs.memory,
                onPressed: () => unawaited(_showKernelUpdate()),
              ),
            if (cloud != null)
              ui.CommonPopupMenuItem(
                label: context.l10n.cloudPluginUpdateNotification(cloud.tag),
                glyph: ui.AppGlyphs.cloudSync,
                onPressed: () => unawaited(_showCloudPluginUpdate(cloud)),
              ),
          ],
        ),
        targetBuilder: (open) => ui.SidebarFooterButton(
          icon: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload, size: 20),
          label: context.l10n.availableUpdates,
          progress: progress,
          compactBadgeCount: count,
          trailing: Badge(
            label: Text('$count'),
            child: const SizedBox.square(dimension: 20),
          ),
          onTap: open,
        ),
      );
    },
  );

  Widget Function(double) _accountFooterBuilder() {
    final current = services.library.accounts
        .where((account) => account.mostRecent)
        .firstOrNull;
    final label = current == null
        ? context.l10n.steamAccount
        : current.personaName.isEmpty
        ? current.accountName
        : current.personaName;
    final avatar = SteamAvatar(
      path: current == null ? null : services.library.avatarPath(current),
      size: 20,
    );
    return (progress) => ui.CommonPopupBox(
      popupBuilder: (_) => ui.CommonPopupMenu(
        items: [
          for (final account in services.library.accounts)
            ui.CommonPopupMenuItem(
              label: account.personaName.isEmpty
                  ? account.accountName
                  : account.personaName,
              subtitle: account.accountName,
              leading: SteamAvatar(
                path: services.library.avatarPath(account),
                size: 20,
              ),
              checked: account.mostRecent,
              onPressed: () => showAction(
                context,
                () => services.library.switchAccount(account.accountName),
              ),
            ),
          ui.CommonPopupMenuItem(
            label: context.l10n.accountManagement,
            section: services.library.accounts.isEmpty
                ? null
                : const ui.CommonPopupMenuSection(),
            onPressed: () =>
                _push(SteamAccountManagerPage(library: services.library)),
          ),
          ui.CommonPopupMenuItem(
            label: context.l10n.addSteamAccount,
            onPressed: () =>
                showAction(context, () => services.library.openSteamLogin()),
          ),
        ],
      ),
      targetBuilder: (open) => ui.SidebarFooterButton(
        icon: avatar,
        label: label,
        progress: progress,
        onTap: open,
        trailing: const Icon(Icons.chevron_right_rounded, size: 18),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      services.settings,
      services.settingsController,
      services.library,
      services.tasks,
    ]),
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      final expanded =
          _sidebarExpanded && MediaQuery.sizeOf(context).width >= 900;
      final destinations = [
        ui.SidebarDestination(
          icon: Icons.space_dashboard_outlined,
          glyph: ui.AppGlyphs.dashboard,
          label: context.l10n.dashboard,
        ),
        ui.SidebarDestination(
          icon: Icons.grid_view_outlined,
          glyph: ui.AppGlyphs.profiles,
          label: context.l10n.library,
        ),
        ui.SidebarDestination(
          icon: Icons.storefront_outlined,
          glyph: ui.AppGlyphs.resources,
          label: context.l10n.store,
        ),
        ui.SidebarDestination(
          icon: Icons.emoji_events_outlined,
          glyph: ui.AppGlyphs.star,
          label: context.l10n.achievements,
        ),
        ui.SidebarDestination(
          icon: Icons.cloud_outlined,
          glyph: ui.AppGlyphs.cloudSync,
          label: context.l10n.cloudSaves,
        ),
        ui.SidebarDestination(
          icon: Icons.groups_outlined,
          selectedIcon: Icons.groups,
          label: context.l10n.familySharing,
        ),
      ];
      return Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.digit1, control: true):
              _NavigateIntent(0),
          SingleActivator(LogicalKeyboardKey.digit2, control: true):
              _NavigateIntent(1),
          SingleActivator(LogicalKeyboardKey.digit3, control: true):
              _NavigateIntent(2),
          SingleActivator(LogicalKeyboardKey.digit4, control: true):
              _NavigateIntent(3),
          SingleActivator(LogicalKeyboardKey.digit5, control: true):
              _NavigateIntent(4),
          SingleActivator(LogicalKeyboardKey.digit6, control: true):
              _NavigateIntent(5),
        },
        child: Actions(
          actions: {
            _NavigateIntent: CallbackAction<_NavigateIntent>(
              onInvoke: (intent) {
                _select(intent.index);
                return null;
              },
            ),
          },
          child: Scaffold(
            body: Column(
              children: [
                AppWindowHeader(services: services, onOpenPage: _push),
                Expanded(
                  child: Stack(
                    children: [
                      if (services.settingsController.sidebarBlur.value)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(-.8, -.85),
                                radius: 1.35,
                                colors: [
                                  scheme.primary.withValues(alpha: .12),
                                  scheme.surface,
                                ],
                              ),
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          _buildSidebar(
                            context,
                            scheme,
                            expanded,
                            destinations,
                          ),
                          Expanded(child: _buildPageArea(context)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _buildSidebar(
    BuildContext context,
    ColorScheme scheme,
    bool expanded,
    List<ui.SidebarDestination> destinations,
  ) {
    final floating = services.settingsController.sidebarFloating.value;
    final blur = services.settingsController.sidebarBlur.value;
    final radius = BorderRadius.circular(floating ? 20 : 0);
    final accountFooter = _accountFooterBuilder();
    Widget pane = Material(
      color: blur
          ? scheme.chromeSurface.withValues(alpha: .78)
          : scheme.chromeSurface,
      shape: floating
          ? RoundedSuperellipseBorder(borderRadius: radius)
          : BorderDirectional(end: Divider.createBorderSide(context)),
      clipBehavior: Clip.antiAlias,
      child: ui.NavigationSidebar(
        destinations: destinations,
        selectedIndex: _index < destinations.length ? _index : -1,
        expanded: expanded,
        onSelected: _select,
        onToggle: _toggleSidebar,
        footerBuilder: (progress) => _sidebarFooter(progress, accountFooter),
        reduceMotion: MediaQuery.disableAnimationsOf(context),
      ),
    );
    if (blur) {
      pane = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: pane,
        ),
      );
    }
    return Padding(
      key: const ValueKey('sidebar-shell'),
      padding: floating
          ? const EdgeInsetsDirectional.fromSTEB(8, 8, 8, 8)
          : EdgeInsets.zero,
      child: pane,
    );
  }

  Widget _sidebarFooter(
    double progress,
    Widget Function(double) accountFooter,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _FooterButton(
        icon: Icons.rss_feed,
        glyph: ui.AppGlyphs.link,
        label: context.l10n.contentSources,
        progress: progress,
        selected: _index == _ShellTab.contentSources.index,
        onTap: _openManifestSources,
      ),
      _FooterButton(
        icon: Icons.widgets_outlined,
        glyph: ui.AppGlyphs.tools,
        label: context.l10n.tools2,
        progress: progress,
        selected: _index == _ShellTab.tools.index,
        onTap: _openTools,
      ),
      _taskFooter(progress),
      _updateFooter(progress),
      _FooterButton(
        icon: Icons.settings_outlined,
        glyph: ui.AppGlyphs.settings,
        label: context.l10n.settings,
        progress: progress,
        selected: _index == _ShellTab.settings.index,
        onTap: _settings,
      ),
      accountFooter(progress),
      const SizedBox(height: 10),
    ],
  );

  Widget _buildPageArea(BuildContext context) => _buildAnimatedPages(context);

  Widget _buildAnimatedPages(BuildContext context) {
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        services.settingsController.tabAnimation.value == 'none';
    // FlClash HomePage uses a PageView with kept-alive navigation stacks.
    // Offstage still lays out every hidden page on each sidebar width tick.
    return PageView.builder(
      controller: _pages,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _navigators.length,
      itemBuilder: (context, index) => ui.KeepScope(
        key: ValueKey(index),
        child: ColoredBox(
          key: ValueKey('shell-page-surface-$index'),
          color: ui.SurfaceLevel.page.colorOf(Theme.of(context).colorScheme),
          child: ClipRect(
            child: ValueListenableBuilder<int>(
              valueListenable: _activePage,
              builder: (context, selected, child) => TickerMode(
                enabled: selected == index,
                child: ExcludeFocus(
                  excluding: selected != index,
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey('page-$index-$_navigationNonce'),
                    tween: Tween(begin: 0, end: 1),
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, child) {
                      final slide =
                          services.settingsController.tabAnimation.value ==
                          'slide';
                      return Opacity(
                        opacity: slide ? .82 + .18 * value : value,
                        child: Transform.translate(
                          offset: slide
                              ? Offset(
                                  18 * _navigationDirection * (1 - value),
                                  0,
                                )
                              : Offset.zero,
                          child: child,
                        ),
                      );
                    },
                    child: _PageSizeHold(
                      active: selected == index,
                      child: child!,
                    ),
                  ),
                ),
              ),
              child: _pageNavigators[index],
            ),
          ),
        ),
      ),
    );
  }
}

// Adapted from FlClash KeyboardInsetHold: a retained desktop tab does not need
// window-size notifications until it becomes visible again.
class _PageSizeHold extends StatefulWidget {
  const _PageSizeHold({required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  State<_PageSizeHold> createState() => _PageSizeHoldState();
}

class _PageSizeHoldState extends State<_PageSizeHold> {
  Size? _visibleSize;
  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (widget.active || _visibleSize == null) _visibleSize = media.size;
    return MediaQuery(
      data: media.copyWith(size: _visibleSize),
      child: widget.child,
    );
  }
}

class _NavigateIntent extends Intent {
  const _NavigateIntent(this.index);
  final int index;
}

class _FooterButton extends StatelessWidget {
  const _FooterButton({
    required this.icon,
    required this.label,
    required this.progress,
    required this.onTap,
    this.glyph,
    this.trailing,
    this.compactBadgeCount,
    this.selected = false,
  });

  final IconData icon;
  final ui.Glyph? glyph;
  final String label;
  final double progress;
  final VoidCallback onTap;
  final Widget? trailing;
  final int? compactBadgeCount;
  final bool selected;

  Widget get _icon =>
      glyph == null ? Icon(icon, size: 20) : ui.GlyphIcon(glyph!, size: 20);

  @override
  Widget build(BuildContext context) => ui.SidebarFooterButton(
    icon: _icon,
    label: label,
    progress: progress,
    onTap: onTap,
    trailing: trailing,
    compactBadgeCount: compactBadgeCount,
    selected: selected,
  );
}
