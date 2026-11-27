import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../core/game_entry.dart';
import '../../core/steam_process_actions.dart';
import '../../core/storage_manager.dart';
import '../../core/task_center.dart';
import '../../ui/ui.dart' as ui;
import '../../ui/context.dart';
import '../../ui/localization.dart';
import '../patching/ticket_authorization.dart';
import '../library/library_service.dart';
import '../library/game_card.dart';
import '../steam_protocol/steam_avatar.dart';
import 'cloud_service.dart';
import 'cloud_backups_sheet.dart';
import 'cloud_storage_page.dart';
import 'cloud_redirect_plugin_page.dart';
import 'cloud_steam760_page.dart';
import 'cloud_cleanup_page.dart';
import 'cloud_migration_page.dart';
import 'cloud_stats_page.dart';
import 'cloud_save_diagnostics_sheet.dart';
import 'cloud_workflows.dart';

DateTime? _latestCloudSaveAt(Iterable<CloudSave> saves) {
  DateTime? latest;
  for (final save in saves) {
    final modifiedAt = save.modifiedAt;
    if (modifiedAt != null && (latest == null || modifiedAt.isAfter(latest))) {
      latest = modifiedAt;
    }
  }
  return latest;
}

String _formatCloudSaveAt(BuildContext context, DateTime? value) =>
    value == null
    ? context.l10n.notRecorded
    : value.toLocal().toString().split('.').first;

class CloudPage extends StatefulWidget {
  const CloudPage({
    super.key,
    required this.service,
    this.game,
    this.games = const [],
    this.tasks,
    this.steamProcess,
    this.library,
  });
  final CloudService service;
  final GameEntry? game;
  final List<GameEntry> games;
  final TaskCenter? tasks;
  final SteamProcessActions? steamProcess;
  final LibraryService? library;
  @override
  State<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<CloudPage> {
  late final _search = ui.AppBarSearchState(
    onSearch: (v) => setState(() => _query = v.trim().toLowerCase()),
  );
  String _query = '', _account = '';
  CloudService get service => widget.service;
  Map<String, ({SteamLocalAccount account, String? avatar})> _accounts = {};
  void _readAccounts() {
    final library = widget.library;
    _accounts = {
      if (library != null)
        for (final account in library.accounts)
          (BigInt.parse(account.steamId) & BigInt.from(0xffffffff)).toString():
              (account: account, avatar: library.avatarPath(account)),
    };
  }

  void _accountsChanged() {
    if (mounted) setState(_readAccounts);
  }

  String _accountLabel(String id) {
    final account = _accounts[id]?.account;
    return account == null
        ? id
        : account.personaName.isNotEmpty
        ? account.personaName
        : account.accountName;
  }

  @override
  void initState() {
    super.initState();
    service.addListener(_changed);
    _readAccounts();
    widget.library?.addListener(_accountsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialLoad());
    });
  }

  Future<void> _initialLoad() async {
    if (widget.steamProcess != null && await widget.steamProcess!.isRunning()) {
      final steamId = WindowsTicketRegistry.activeSteamId();
      if (steamId != null && mounted) {
        _account = (BigInt.parse(steamId) & BigInt.from(0xffffffff)).toString();
      }
    }
    if (!mounted) return;
    await _refresh(automatic: true);
  }

  @override
  void didUpdateWidget(covariant CloudPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library?.removeListener(_accountsChanged);
      widget.library?.addListener(_accountsChanged);
      _readAccounts();
    }
    if (oldWidget.service != service) {
      oldWidget.service.removeListener(_changed);
      service.addListener(_changed);
    }
  }

  @override
  void dispose() {
    service.removeListener(_changed);
    widget.library?.removeListener(_accountsChanged);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh({bool automatic = false}) async {
    await runCloudOperation(
      context,
      service,
      title: context.l10n.refreshCloudSaves,
      tasks: widget.tasks,
      appId: widget.game?.appId,
      mutation: false,
      announce: false,
      showErrorFeedback: () => _visibleSaves.isNotEmpty,
      action: (task) => automatic
          ? service.refreshIfNeeded(appId: widget.game?.appId, context: task)
          : service.refresh(appId: widget.game?.appId, context: task),
    );
  }

  GameEntry _game(int id) => widget.game?.appId == id
      ? widget.game!
      : widget.games.where((game) => game.appId == id).firstOrNull ??
            widget.library?.games
                .where((game) => game.appId == id)
                .firstOrNull ??
            GameEntry(appId: id, name: 'App $id');

  String _gameName(int id) => _game(id).name;

  Iterable<CloudSave> get _visibleSaves => service.saves.where(
    (save) =>
        (widget.game == null || save.appId == widget.game!.appId) &&
        save.storageId == service.browsingStorageId &&
        save.location != CloudSaveLocation.cache &&
        (_account.isEmpty || save.accountId == _account) &&
        '${_gameName(save.appId)} ${save.appId} ${save.accountId}'
            .toLowerCase()
            .contains(_query),
  );

  void _backups([int? appId]) => ui.showModalSideSheet(
    context: context,
    builder: (_) => CloudBackupsSheet(
      service: service,
      appId: appId ?? widget.game?.appId,
      gameName: _gameName,
      tasks: widget.tasks,
      steam: widget.steamProcess,
    ),
  );
  void _caches() => ui.showModalSideSheet(
    context: context,
    builder: (_) => _CloudCacheSheet(
      service: service,
      appId: widget.game?.appId,
      account: _account,
      gameName: _gameName,
      tasks: widget.tasks,
      steam: widget.steamProcess,
    ),
  );
  Future<void> _storages() async {
    final browsed = await Navigator.of(context).push(
      ui.buildAppPageRoute(
        builder: (_) => CloudStoragePage(
          service: service,
          appId: widget.game?.appId,
          tasks: widget.tasks,
          steam: widget.steamProcess,
        ),
      ),
    );
    if (mounted && browsed != true) await _refresh(automatic: true);
  }

  void _plugin() => Navigator.of(context).push(
    ui.buildAppPageRoute(
      builder: (_) => CloudRedirectPluginPage(
        service: service,
        tasks: widget.tasks,
        steamProcess: widget.steamProcess,
      ),
    ),
  );

  Future<void> _steam760() async {
    try {
      await service.refreshPluginCapabilities(force: true);
      if (!mounted || !service.supportsSteam760) return;
      await Navigator.of(context).push(
        ui.buildAppPageRoute(
          builder: (_) => CloudSteam760Page(
            service: service,
            tasks: widget.tasks,
            steamProcess: widget.steamProcess,
            games: [
              ...widget.games,
              if (widget.game != null) widget.game!,
              ...?widget.library?.games,
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    }
  }

  void _showGame(int appId, String account) => ui.showModalSideSheet(
    context: context,
    builder: (_) => _GameSaveSheet(
      service: service,
      storageId: service.browsingStorageId,
      appId: appId,
      account: account,
      name: _gameName(appId),
      tasks: widget.tasks,
      steam: widget.steamProcess,
    ),
  );
  Future<void> _filterAccount() async {
    final accounts = {
      ..._accounts.keys,
      ...service.saves.map((v) => v.accountId),
    }.toList()..sort();
    final selected = await ui.showModalSideSheet<String>(
      context: context,
      builder: (sheet) => ui.SideSheetScaffold(
        title: context.l10n.cloudAccountFilter,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
            16,
            ui.SideSheetScaffold.headerHeight + 16,
            16,
            24,
          ),
          children: [
            ui.generateSection(
              items: [
                for (final id in ['', ...accounts])
                  ui.DecorationListItem(
                    leading: id.isEmpty
                        ? const ui.GlyphIcon(ui.AppGlyphs.account)
                        : SteamAvatar(path: _accounts[id]?.avatar, size: 28),
                    title: Text(
                      id.isEmpty
                          ? sheet.l10n.cloudAllAccounts
                          : _accountLabel(id),
                    ),
                    subtitle: id.isNotEmpty && _accounts.containsKey(id)
                        ? Text(id)
                        : null,
                    trailing: id == _account
                        ? const ui.GlyphIcon(ui.AppGlyphs.checkCircle)
                        : null,
                    onPressed: () => Navigator.of(sheet).pop(id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) setState(() => _account = selected);
  }

  @override
  Widget build(BuildContext context) {
    final groups = <(int, String), List<CloudSave>>{};
    for (final save in _visibleSaves) {
      groups.putIfAbsent((save.appId, save.accountId), () => []).add(save);
    }
    final rows = groups.entries.toList()
      ..sort((a, b) => _gameName(a.key.$1).compareTo(_gameName(b.key.$1)));
    final status = service.status;
    return ui.CommonScaffold(
      title: widget.game == null
          ? context.l10n.cloudSaves
          : '${widget.game!.name} · ${context.l10n.cloudSaves}',
      searchState: _search,
      searchHint: context.l10n.searchGamesOrAppid,
      isLoading: service.loading,
      actionGroups: [
        [
          ui.DashboardIconButton(
            key: const ValueKey('cloud-stats-entry'),
            glyph: ui.AppGlyphs.star,
            tooltip: context.l10n.cloudRemoteStats,
            onPressed: service.busy
                ? null
                : () => Navigator.of(context).push(
                    ui.buildAppPageRoute(
                      builder: (_) => CloudStatsPage(
                        service: service,
                        games: [
                          ...widget.games,
                          if (widget.game != null) widget.game!,
                        ],
                        library: widget.library,
                        tasks: widget.tasks,
                      ),
                    ),
                  ),
          ),
          if (service.supportsSteam760)
            ui.DashboardIconButton(
              key: const ValueKey('cloud-steam760-entry'),
              glyph: ui.AppGlyphs.cloudSync,
              tooltip: context.l10n.cloud760Title,
              onPressed: service.busy ? null : _steam760,
            ),
          ui.CommonPopupBox(
            targetBuilder: (open) => ui.DashboardIconButton(
              key: const ValueKey('cloud-maintenance'),
              glyph: ui.AppGlyphs.wrench,
              tooltip: context.l10n.manage,
              onPressed: service.busy ? null : open,
            ),
            popupBuilder: (_) => ui.CommonPopupMenu(
              items: [
                ui.CommonPopupMenuItem(
                  label: context.l10n.cloudPluginCache,
                  glyph: ui.AppGlyphs.memory,
                  onPressed: _caches,
                ),
                ui.CommonPopupMenuItem(
                  label: context.l10n.cloudCleanupTitle,
                  glyph: ui.AppGlyphs.delete,
                  onPressed: () => Navigator.of(context).push(
                    ui.buildAppPageRoute(
                      builder: (_) => CloudCleanupPage(
                        service: service,
                        steam: widget.steamProcess,
                        tasks: widget.tasks,
                        games: widget.games,
                      ),
                    ),
                  ),
                ),
                ui.CommonPopupMenuItem(
                  label: context.l10n.cloudRemoteMigration,
                  glyph: ui.AppGlyphs.cloudSync,
                  onPressed: () => Navigator.of(context).push(
                    ui.buildAppPageRoute(
                      builder: (_) => CloudMigrationPage(
                        service: service,
                        games: widget.games,
                        library: widget.library,
                        tasks: widget.tasks,
                        steam: widget.steamProcess,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        [
          ui.DashboardIconButton(
            key: const ValueKey('cloud-account-filter'),
            glyph: ui.AppGlyphs.account,
            selected: _account.isNotEmpty,
            iconSize: _account.isEmpty ? 18 : 28,
            icon: _account.isEmpty
                ? null
                : SteamAvatar(
                    key: ValueKey('cloud-avatar-$_account'),
                    path: _accounts[_account]?.avatar,
                    size: 28,
                  ),
            tooltip: _account.isEmpty
                ? context.l10n.cloudAllAccounts
                : '${context.l10n.cloudAccountFilter} · ${_accountLabel(_account)} ($_account)',
            onPressed: _filterAccount,
          ),
          ui.DashboardIconButton(
            glyph: ui.AppGlyphs.clock,
            tooltip: context.l10n.saveBackups,
            onPressed: () => _backups(),
          ),
        ],
        [
          ui.DashboardIconButton(
            key: const ValueKey('cloud-plugin-management'),
            glyph: ui.AppGlyphs.layers,
            tooltip: context.l10n.cloudRedirectPlugin,
            onPressed: service.busy ? null : _plugin,
          ),
          ui.DashboardIconButton(
            key: const ValueKey('cloud-configure'),
            glyph: ui.AppGlyphs.settings,
            tooltip: context.l10n.cloudStorages,
            onPressed: service.busy ? null : _storages,
          ),
          ui.DashboardIconButton(
            glyph: ui.AppGlyphs.refresh,
            tooltip: context.l10n.refresh,
            onPressed: service.loading || service.busy ? null : _refresh,
          ),
        ],
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, ui.pageContentTopInset, 16, 24),
        children: [
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                key: const ValueKey('cloud-storage-status'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload),
                title: Text(
                  '${context.l10n.cloudBrowsing} · ${service.browsingStorage.name}',
                ),
                subtitle: Text(
                  [
                    '${context.l10n.cloudActiveTarget} · ${service.storage(service.activeStorageId).name}',
                    if (service.checkedAt != null)
                      '${context.l10n.cloudLastChecked} · ${_formatCloudSaveAt(context, service.checkedAt)}',
                  ].join('\n'),
                ),
                onPressed: service.busy ? null : _storages,
                trailing: ui.MetaChip(
                  label: status.pendingRestart
                      ? context.l10n.cloudPendingRestart
                      : status.enabled
                      ? context.l10n.configurationEnabled
                      : context.l10n.disabled,
                ),
              ),
            ],
          ),
          const ui.ListSectionGap(),
          if (rows.isEmpty && !service.loading)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 300),
              child: ui.NullStatus(
                scrollable: false,
                label: service.lastError != null
                    ? context.l10n.cloudLoadFailed
                    : _query.isNotEmpty
                    ? context.l10n.noSearchResults
                    : context.l10n.noRedirectedSavesFound,
                description: service.lastError,
                illustration: service.lastError != null
                    ? ui.NullStatusIllustration.error
                    : _query.isNotEmpty
                    ? ui.NullStatusIllustration.search
                    : ui.NullStatusIllustration.data,
                action: service.lastError == null
                    ? null
                    : ui.TonalButton(
                        label: context.l10n.retry,
                        onPressed: service.busy ? null : _refresh,
                      ),
              ),
            ),
          ui.AnimatedEntries(
            grouped: true,
            children: [
              for (final row in rows)
                ui.DecorationListItem(
                  key: ValueKey('cloud-game-${row.key.$1}-${row.key.$2}'),
                  leading: ClipRRect(
                    key: ValueKey(
                      'cloud-game-cover-${row.key.$1}-${row.key.$2}',
                    ),
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 72,
                      height: 48,
                      child: GameCoverImage(
                        game: _game(row.key.$1),
                        settings: service.settings,
                      ),
                    ),
                  ),
                  title: Text(_gameName(row.key.$1)),
                  subtitle: Text(
                    [
                      _accountLabel(row.key.$2) == row.key.$2
                          ? row.key.$2
                          : '${_accountLabel(row.key.$2)} · ${row.key.$2}',
                      '${context.l10n.cloudLastSaved} · ${_formatCloudSaveAt(context, _latestCloudSaveAt(row.value))}',
                    ].join('\n'),
                  ),
                  trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                  onPressed: () => _showGame(row.key.$1, row.key.$2),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GameSaveSheet extends StatefulWidget {
  const _GameSaveSheet({
    required this.service,
    required this.storageId,
    required this.appId,
    required this.account,
    required this.name,
    this.tasks,
    this.steam,
  });
  final CloudService service;
  final String storageId;
  final int appId;
  final String account, name;
  final TaskCenter? tasks;
  final SteamProcessActions? steam;
  @override
  State<_GameSaveSheet> createState() => _GameSaveSheetState();
}

class _GameSaveSheetState extends State<_GameSaveSheet> {
  CloudService get service => widget.service;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    service.addListener(_changed);
  }

  @override
  void dispose() {
    service.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<CloudSave> get _saves => service.saves
      .where(
        (v) =>
            v.appId == widget.appId &&
            v.accountId == widget.account &&
            v.storageId == widget.storageId,
      )
      .toList();

  String _locationTag(BuildContext context, CloudSave save) =>
      save.location == CloudSaveLocation.cache
      ? context.l10n.cloudPluginCache
      : service.storage(save.storageId).name;

  ui.Glyph _locationGlyph(CloudSave save) => switch (save.location) {
    CloudSaveLocation.folder => ui.AppGlyphs.resources,
    CloudSaveLocation.remote => ui.AppGlyphs.cloudSync,
    CloudSaveLocation.cache => ui.AppGlyphs.memory,
  };

  bool _canPull(CloudSave save) =>
      save.isRemote &&
      save.storageId == service.activeStorageId &&
      service.status.pluginInstalled;

  List<ui.CommonPopupMenuItem> _saveMenu(
    BuildContext context,
    CloudSave save,
    bool busy,
  ) => [
    if (!save.isRemote)
      ui.CommonPopupMenuItem(
        label: context.l10n.openFolder,
        glyph: ui.AppGlyphs.openExternal,
        onPressed: busy ? null : () => _action('open', save),
      ),
    ui.CommonPopupMenuItem(
      label: context.l10n.backUpThisGame,
      glyph: ui.AppGlyphs.upload,
      onPressed: busy ? null : () => _action('backup', save),
    ),
    ui.CommonPopupMenuItem(
      label: save.isRepository
          ? context.l10n.cloudExportRepository
          : context.l10n.export,
      glyph: ui.AppGlyphs.export,
      onPressed: busy ? null : () => _action('export', save),
    ),
    if (save.isRepository)
      ui.CommonPopupMenuItem(
        label: context.l10n.diagnostics,
        glyph: ui.AppGlyphs.info,
        onPressed: busy ? null : () => _action('diagnostics', save),
      ),
    if (save.isRemote && save.isRepository)
      ui.CommonPopupMenuItem(
        label: context.l10n.cloudPull,
        subtitle: save.storageId == service.activeStorageId
            ? context.l10n.cloudPullHint
            : context.l10n.cloudSyncActiveOnly,
        glyph: ui.AppGlyphs.cloudDownload,
        onPressed: busy || !_canPull(save) ? null : () => _action('pull', save),
      ),
    if (save.location == CloudSaveLocation.folder &&
        service.provider != 'folder' &&
        service.repositoryStorage(service.activeStorageId))
      ui.CommonPopupMenuItem(
        label: context.l10n.cloudRepositoryCopy,
        glyph: ui.AppGlyphs.sync,
        onPressed: busy ? null : () => _action('upload', save),
      ),
    ui.CommonPopupMenuItem(
      label: context.l10n.previewDeletion,
      glyph: ui.AppGlyphs.delete,
      danger: true,
      onPressed: busy ? null : () => _action('delete', save),
    ),
  ];

  Widget _saveCard(BuildContext context, CloudSave save, bool busy) {
    final error = service.locationErrors[save.id];
    final sync = service.syncResults[save.id];
    return ui.ContextMenuRegion(
      key: ValueKey('cloud-save-${save.location.name}'),
      menuItems: _saveMenu(context, save, busy),
      child: ui.DecorationListItem(
        leading: ui.GlyphIcon(_locationGlyph(save), size: 20),
        title: SelectableText(save.path),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              save.detailsLoaded
                  ? '${save.fileCount} ${context.l10n.files} · ${formatStorageBytes(save.size)}'
                  : context.l10n.cloudLoadFiles,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ui.MetaChip(label: _locationTag(context, save)),
                ui.MetaChip(
                  label:
                      '${context.l10n.cloudLastSaved} · ${_formatCloudSaveAt(context, save.modifiedAt)}',
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${context.l10n.failed} · $error',
                  style: ui.AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.colorScheme.error),
                ),
              ),
            if (sync != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${context.l10n.cloudSyncVerified} · '
                  '${sync.at.toLocal().toString().split('.').first}',
                ),
              ),
          ],
        ),
        onPressed: busy ? null : () => _action('files', save),
        trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
      ),
    );
  }

  Future<void> _action(String action, CloudSave save) async {
    setState(() => _busy = true);
    try {
      if (action == 'open') {
        await service.openSave(save);
        return;
      }
      if (action == 'files') {
        await ui.showModalSideSheet(
          context: context,
          builder: (_) => CloudFilesSheet(
            title: context.l10n.cloudLoadFiles,
            load: () => service.inspectSave(save),
          ),
        );
        return;
      }
      if (action == 'diagnostics') {
        await ui.showModalSideSheet(
          context: context,
          builder: (_) =>
              CloudSaveDiagnosticsSheet(service: service, save: save),
        );
        return;
      }
      String title;
      Future<void> Function(TaskContext?) operation;
      var backup = false;
      var stop = false;
      String? explanation;
      final details = <(String, String)>[
        (context.l10n.cloudGameAccount, '${widget.name} · ${save.accountId}'),
        (_locationTag(context, save), save.path),
      ];
      if (action == 'backup') {
        title = context.l10n.backUpThisGame;
        stop = !save.isRemote;
        operation = (task) async {
          await service.backup(save.appId, selection: save, context: task);
        };
      } else if (action == 'delete') {
        title = context.l10n.deleteThisGameSSaves;
        stop = !save.isRemote || !service.requiresSteamSession(save.storageId);
        backup = true;
        final preview = await service.previewDelete(
          save.appId,
          selection: save,
        );
        if (!mounted) return;
        details.add((
          context.l10n.files,
          '${preview.fileCount} · ${formatStorageBytes(preview.size)}',
        ));
        details.add((context.l10n.backupFolder, preview.backupDirectory));
        operation = (task) async {
          await service.delete(preview, context: task);
        };
      } else if (action == 'export') {
        title = save.isRepository
            ? context.l10n.cloudExportRepository
            : context.l10n.export;
        explanation = save.isRepository ? context.l10n.cloudExportHint : null;
        final folder = await FilePicker.platform.getDirectoryPath();
        if (folder == null || !mounted) return;
        final destination = p.join(folder, save.accountId, '${save.appId}');
        details.add((context.l10n.cloudDestination, destination));
        operation = (task) =>
            service.download(save, destination, context: task);
      } else if (action == 'upload') {
        title = context.l10n.cloudRepositoryCopy;
        stop = true;
        backup = true;
        final target = await service.targetFor(service.activeStorageId);
        if (!mounted) return;
        details.add((context.l10n.cloudDestination, target.summary));
        operation = (task) => service.upload(save, context: task);
      } else {
        title = context.l10n.cloudPull;
        stop = true;
        backup = true;
        explanation = context.l10n.cloudPullHint;
        final target = await service.targetFor(save.storageId);
        if (!mounted) return;
        details.add((
          context.l10n.cloudDestination,
          '${target.summary}\n${p.join(service.settings.steamPath, 'cloud_redirect', 'storage', save.accountId, '${save.appId}')}',
        ));
        operation = (task) async {
          await service.synchronize(save, context: task);
        };
      }
      if (!mounted) return;
      if (!await confirmCloudOperation(
        context,
        title: title,
        details: details,
        steam: widget.steam,
        stopSteam: stop,
        backup: backup,
        explanation: explanation,
      )) {
        return;
      }
      if (!mounted) return;
      await runCloudOperation(
        context,
        service,
        title: title,
        action: operation,
        tasks: widget.tasks,
        appId: save.appId,
        success: action == 'pull' ? context.l10n.cloudSyncVerified : null,
      );
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _compare(CloudSave local, CloudSave remote) async {
    setState(() => _busy = true);
    try {
      final result = await service.compareRepository(local, remote);
      if (!mounted) return;
      await ui.showModalSideSheet(
        context: context,
        builder: (sheet) => ui.SideSheetScaffold(
          title: sheet.l10n.cloudCompare,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(
              16,
              ui.SideSheetScaffold.headerHeight + 16,
              16,
              24,
            ),
            children: [
              ui.ListFooter(text: sheet.l10n.cloudCompareHint),
              if (result.localOnly.isEmpty &&
                  result.remoteOnly.isEmpty &&
                  result.changed.isEmpty)
                ui.NullStatus(
                  label: sheet.l10n.cloudManifestEqual,
                  scrollable: false,
                ),
              for (final group in [
                (sheet.l10n.cloudLocalOnly, result.localOnly),
                (sheet.l10n.cloudRemoteOnly, result.remoteOnly),
                (sheet.l10n.cloudChangedFiles, result.changed),
              ])
                if (group.$2.isNotEmpty)
                  ui.generateSection(
                    title: group.$1,
                    items: [
                      for (final file in group.$2)
                        ui.DecorationListItem(title: SelectableText(file)),
                    ],
                  ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saves = _saves;
    final repositories =
        saves.where((v) => v.location != CloudSaveLocation.cache).toList()
          ..sort((a, b) {
            final location = a.location.index.compareTo(b.location.index);
            return location == 0 ? a.path.compareTo(b.path) : location;
          });
    final caches =
        saves.where((v) => v.location == CloudSaveLocation.cache).toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final local =
        repositories.where((v) => !v.isRemote).firstOrNull ??
        caches.firstOrNull;
    final remote = repositories.where((v) => v.isRemote).firstOrNull;
    final busy = _busy || service.busy;
    return ui.SideSheetScaffold(
      title: widget.name,
      actions: [
        ui.SideSheetHeaderButton(
          tooltip: context.l10n.saveBackups,
          icon: const ui.GlyphIcon(ui.AppGlyphs.clock),
          onPressed: () => ui.showModalSideSheet(
            context: context,
            builder: (_) => CloudBackupsSheet(
              service: service,
              appId: widget.appId,
              gameName: (_) => widget.name,
              tasks: widget.tasks,
              steam: widget.steam,
            ),
          ),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          ui.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                title: Text(context.l10n.accountId),
                subtitle: Text('${widget.account} · App ${widget.appId}'),
              ),
            ],
          ),
          if (saves.isEmpty)
            ui.NullStatus(
              label: context.l10n.noRedirectedSavesFound,
              scrollable: false,
            ),
          if (repositories.isNotEmpty)
            ui.generateSection(
              title: context.l10n.cloudRepositoryGroup,
              items: [
                for (final save in repositories) _saveCard(context, save, busy),
              ],
            ),
          if (caches.isNotEmpty)
            ui.generateSection(
              title: context.l10n.cloudPluginCache,
              items: [
                for (final save in caches) _saveCard(context, save, busy),
              ],
            ),
          if (local != null && remote != null && remote.isRepository)
            ui.generateSection(
              items: [
                ui.DecorationListItem(
                  title: Text(context.l10n.cloudCompare),
                  onPressed: busy ? null : () => _compare(local, remote),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _CloudCacheSheet extends StatefulWidget {
  const _CloudCacheSheet({
    required this.service,
    required this.gameName,
    required this.account,
    this.appId,
    this.tasks,
    this.steam,
  });

  final CloudService service;
  final String Function(int) gameName;
  final String account;
  final int? appId;
  final TaskCenter? tasks;
  final SteamProcessActions? steam;

  @override
  State<_CloudCacheSheet> createState() => _CloudCacheSheetState();
}

class _CloudCacheSheetState extends State<_CloudCacheSheet> {
  @override
  void initState() {
    super.initState();
    widget.service.addListener(_changed);
  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final caches =
        service.saves
            .where(
              (save) =>
                  save.location == CloudSaveLocation.cache &&
                  save.storageId == service.activeStorageId &&
                  (widget.appId == null || save.appId == widget.appId) &&
                  (widget.account.isEmpty || save.accountId == widget.account),
            )
            .toList()
          ..sort((a, b) {
            final name = widget
                .gameName(a.appId)
                .compareTo(widget.gameName(b.appId));
            return name == 0 ? a.accountId.compareTo(b.accountId) : name;
          });
    return ui.SideSheetScaffold(
      title: context.l10n.cloudPluginCache,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          ui.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          ui.ListFooter(
            text:
                '${context.l10n.cloudActiveTarget} · ${service.storage(service.activeStorageId).name}',
          ),
          if (caches.isEmpty)
            ui.NullStatus(
              label: context.l10n.noRedirectedSavesFound,
              scrollable: false,
            ),
          ui.AnimatedEntries(
            grouped: true,
            children: [
              for (final save in caches)
                ui.DecorationListItem(
                  key: ValueKey('cloud-cache-${save.appId}-${save.accountId}'),
                  leading: const ui.GlyphIcon(ui.AppGlyphs.memory),
                  title: Text(widget.gameName(save.appId)),
                  subtitle: Text('${save.accountId}\n${save.path}'),
                  trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                  onPressed: () => ui.showModalSideSheet(
                    context: context,
                    builder: (_) => _GameSaveSheet(
                      service: service,
                      storageId: service.activeStorageId,
                      appId: save.appId,
                      account: save.accountId,
                      name: widget.gameName(save.appId),
                      tasks: widget.tasks,
                      steam: widget.steam,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
