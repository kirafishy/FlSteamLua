import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../../ui/context.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import '../content_sources/content_import_dialog.dart';
import '../content_sources/content_resolver.dart';
import '../content_sources/content_source_registry.dart';
import '../content_sources/lua_import_summary.dart';
import '../library/library_service.dart';
import '../library/manifest_validation_feedback.dart';
import '../store/store_service.dart';
import 'lua_dlc_service.dart';

class LuaDlcPage extends StatefulWidget {
  const LuaDlcPage({
    super.key,
    required this.game,
    required this.library,
    required this.store,
    required this.sources,
    required this.resolver,
    required this.tasks,
    this.service,
  });

  final GameEntry game;
  final LibraryService library;
  final StoreService store;
  final ContentSourceRegistry sources;
  final ContentResolver resolver;
  final TaskCenter tasks;
  final LuaDlcService? service;

  @override
  State<LuaDlcPage> createState() => _LuaDlcPageState();
}

class _LuaDlcPageState extends State<LuaDlcPage> {
  static const _listFadeExtent = 24.0;
  static const _scrollbarGutter = 24.0;

  late final LuaDlcService _service =
      widget.service ??
      LuaDlcService(
        library: widget.library,
        store: widget.store,
        sources: widget.sources,
        resolver: widget.resolver,
      );
  final _currentScroll = ScrollController();
  final _sourceScroll = ScrollController();
  final _cancelled = Completer<void>();
  final Map<int, StoreGame> _metadata = {};
  final Set<int> _requestedMetadata = {};
  LuaDlcSnapshot? _snapshot;
  List<LuaDlcCandidate> _candidates = const [];
  String? _sourceId;
  Object? _loadError;
  Object? _sourceError;
  bool _loading = true;
  bool _loadingSource = false;
  bool _supplementingKeys = false;
  bool _saving = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.sources.addListener(_sourcesChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelled.complete();
    widget.sources.removeListener(_sourcesChanged);
    _currentScroll.dispose();
    _sourceScroll.dispose();
    super.dispose();
  }

  List<ContentSourceDefinition> get _sources => widget.sources.sources
      .where(
        (source) =>
            source.enabled &&
            source.configurationComplete &&
            source.capabilities.contains(ContentCapability.lua),
      )
      .toList(growable: false);

  void _sourcesChanged() {
    if (!mounted) return;
    final removed =
        _sourceId != null && !_sources.any((source) => source.id == _sourceId);
    setState(() {
      if (removed) _sourceId = null;
    });
    if (removed && _snapshot != null) unawaited(_loadCandidates());
  }

  String get _sourceName =>
      _sources.where((source) => source.id == _sourceId).firstOrNull?.name ??
      context.l10n.steamStore;

  bool get _isKeySource => _sources.any(
    (source) =>
        source.id == _sourceId && source.kind == ContentSourceKind.subscription,
  );

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final snapshot = await _service.load(
        widget.game,
        cancelled: _cancelled.future,
      );
      if (!mounted) return;
      setState(() => _snapshot = snapshot);
      _requestedMetadata.removeWhere((id) => !_metadata.containsKey(id));
      unawaited(
        _loadMetadata({
          ...snapshot.officialDlcIds,
          ...snapshot.document.entries.map((entry) => entry.appId),
        }),
      );
      await _loadCandidates();
    } on StoreRequestCancelled {
      return;
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadCandidates() async {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    final request = ++_request;
    final sourceId = _sourceId;
    setState(() {
      _loadingSource = true;
      _sourceError = null;
      _candidates = const [];
    });
    try {
      final candidates = sourceId == null
          ? snapshot.officialDlc
          : await widget.tasks.run(
              context.l10n.dlcAnalysis2('${widget.game.appId}'),
              (task) =>
                  _service.candidates(snapshot, sourceId: sourceId, task: task),
              appId: widget.game.appId,
            );
      if (!mounted || request != _request) return;
      setState(() => _candidates = candidates);
      unawaited(_loadMetadata(candidates.map((item) => item.appId)));
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _sourceError = error);
      }
    } finally {
      if (mounted && request == _request) {
        setState(() => _loadingSource = false);
      }
    }
  }

  Future<void> _loadMetadata(Iterable<int> ids) async {
    final pending = ids.where(_requestedMetadata.add).toList(growable: false);
    for (var offset = 0; offset < pending.length; offset += 4) {
      if (!mounted) return;
      await Future.wait([
        for (final id in pending.skip(offset).take(4))
          () async {
            try {
              final detail = await widget.store.details(
                id,
                cancelled: _cancelled.future,
              );
              if (mounted) setState(() => _metadata[id] = detail);
            } on StoreRequestCancelled {
              return;
            } on StoreException {
              // The AppID stays usable when its individual Store page is
              // unavailable. A missing title must not hide the DLC record.
            }
          }(),
      ]);
    }
  }

  Future<void> _supplementKeys() async {
    final snapshot = _snapshot!;
    final sourceId = _sourceId!;
    final request = _request;
    bool isCurrentRequest() =>
        mounted && request == _request && sourceId == _sourceId;
    setState(() => _supplementingKeys = true);
    try {
      await widget.tasks.run(context.l10n.luaDlcSupplementKeys, (task) async {
        await _service.supplementKeys(snapshot, task: task);
        while (isCurrentRequest()) {
          final current = _snapshot!;
          final candidates = await _service.candidates(
            current,
            sourceId: sourceId,
            task: task,
          );
          if (!isCurrentRequest()) return;
          // Saving remains available during lookup. If it completed while
          // cached candidates were read, apply associations to its snapshot.
          if (!identical(current, _snapshot)) continue;
          setState(() {
            _candidates = candidates;
            _sourceError = null;
          });
          return;
        }
      }, appId: widget.game.appId);
      if (mounted && isCurrentRequest()) {
        ui.showAppSuccess(context, context.l10n.luaDlcKeyLookupComplete);
      }
    } catch (error) {
      if (mounted && isCurrentRequest()) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _supplementingKeys = false);
    }
  }

  Future<void> _add(
    Iterable<LuaDlcEntry> entries, {
    bool manual = false,
  }) async {
    final snapshot = _snapshot!;
    setState(() => _saving = true);
    try {
      final result = await _service.add(snapshot, entries, manual: manual);
      if (!mounted) return;
      setState(() => _snapshot = result.snapshot);
      if (result.changed == 0) {
        ui.showAppFeedback(context, context.l10n.luaDlcNoChanges);
      } else {
        ui.showAppSuccess(
          context,
          context.l10n.addedDlcCount('${result.changed}'),
        );
        showLuaValidationFeedback(
          context,
          result.validation,
          gameName: widget.game.name,
        );
      }
    } catch (error) {
      if (mounted) _showSaveError(error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove(int appId) async {
    setState(() => _saving = true);
    try {
      final result = await _service.remove(_snapshot!, appId);
      if (!mounted) return;
      setState(() => _snapshot = result.snapshot);
      ui.showAppSuccess(context, context.l10n.removedDlcEntry('$appId'));
      showLuaValidationFeedback(
        context,
        result.validation,
        gameName: widget.game.name,
      );
    } catch (error) {
      if (mounted) _showSaveError(error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showSaveError(Object error) => ui.showAppError(context, switch (error) {
    LuaDlcSaveException.missingLua => context.l10n.luaDlcNoFile,
    LuaDlcSaveException.sourceChanged => context.l10n.luaDlcSourceChanged,
    _ => error,
  });

  Future<void> _inspectLua() {
    final snapshot = _snapshot!;
    return showLuaStructureSheet(
      context,
      summary: LuaImportSummary.parse(
        source: snapshot.source,
        targetAppId: snapshot.appId,
        storeDlcIds: snapshot.officialDlcIds,
      ),
      storeDlcIds: snapshot.officialDlcIds,
      dlcOptions: [
        for (final game in _metadata.values)
          ContentImportDlcOption(
            appId: game.appId,
            name: game.name,
            imageUrl: game.headerImage,
          ),
      ],
    );
  }

  Widget _sourcePicker() => ui.CommonPopupBox(
    key: const ValueKey('lua-dlc-source'),
    targetBuilder: (open) => Tooltip(
      message: context.l10n.luaDlcSourceLabel(_sourceName),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 190),
        child: ui.TonalButton(
          glyph: ui.AppGlyphs.picker,
          label: _sourceName,
          onPressed: _saving ? null : open,
        ),
      ),
    ),
    popupBuilder: (_) => ui.CommonPopupMenu(
      items: [
        ui.CommonPopupMenuItem(
          label: context.l10n.steamStore,
          glyph: ui.AppGlyphs.appsList,
          checked: _sourceId == null,
          onPressed: () {
            setState(() => _sourceId = null);
            unawaited(_loadCandidates());
          },
        ),
        for (final source in _sources)
          ui.CommonPopupMenuItem(
            label: source.name,
            glyph: source.kind == ContentSourceKind.subscription
                ? ui.AppGlyphs.key
                : ui.AppGlyphs.code,
            checked: _sourceId == source.id,
            onPressed: () {
              setState(() => _sourceId = source.id);
              unawaited(_loadCandidates());
            },
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return ui.CommonScaffold(
      title: context.l10n.dlcAnalysis,
      isLoading: _loading || _loadingSource || _supplementingKeys || _saving,
      actions: [
        _sourcePicker(),
        if (_isKeySource)
          ui.DashboardIconButton(
            key: const ValueKey('lua-dlc-supplement-keys'),
            glyph: ui.AppGlyphs.key,
            tooltip: context.l10n.luaDlcSupplementKeys,
            onPressed:
                snapshot != null &&
                    !_loading &&
                    !_loadingSource &&
                    !_supplementingKeys &&
                    !_saving
                ? _supplementKeys
                : null,
          ),
        ui.DashboardIconButton(
          key: const ValueKey('lua-dlc-inspect'),
          glyph: ui.AppGlyphs.dataUsage,
          tooltip: context.l10n.contentImportLuaStructure,
          onPressed: snapshot?.canEdit == true && !_saving ? _inspectLua : null,
        ),
        ui.DashboardIconButton(
          key: const ValueKey('lua-dlc-refresh'),
          glyph: ui.AppGlyphs.refresh,
          tooltip: context.l10n.refresh,
          onPressed: _loading || _loadingSource || _supplementingKeys || _saving
              ? null
              : _load,
        ),
      ],
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, ui.pageContentTopInset, 16, 16),
        child: _loadError != null
            ? _errorStatus(_loadError!, _load)
            : snapshot == null
            ? const ui.CommonCircleLoading.page()
            : LayoutBuilder(
                builder: (context, constraints) {
                  final left = _pane(current: true);
                  final right = _pane(current: false);
                  return constraints.maxWidth >= 720
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: left),
                            const SizedBox(width: 16),
                            Expanded(child: right),
                          ],
                        )
                      : Column(
                          children: [
                            Expanded(child: left),
                            const SizedBox(height: 16),
                            Expanded(child: right),
                          ],
                        );
                },
              ),
      ),
    );
  }

  Widget _errorStatus(Object error, VoidCallback retry) => ui.NullStatus(
    label: ui.appErrorText(context, error),
    illustration: ui.NullStatusIllustration.error,
    action: ui.TonalButton(label: context.l10n.retry, onPressed: retry),
  );

  Widget _pane({required bool current}) {
    final snapshot = _snapshot!;
    final configuredIds = snapshot.document.entries
        .map((entry) => entry.appId)
        .toSet();
    final entries = current
        ? snapshot.document.entries
        : [
            for (final candidate in _candidates)
              if (!configuredIds.contains(candidate.appId)) candidate.luaEntry,
            for (final candidate in _candidates)
              if (configuredIds.contains(candidate.appId)) candidate.luaEntry,
          ];
    final scroll = current ? _currentScroll : _sourceScroll;
    final error = current ? null : _sourceError;
    final loading = !current && _loadingSource;
    final paneId = current ? 'current' : 'source';
    return Column(
      key: ValueKey(current ? 'lua-dlc-current-pane' : 'lua-dlc-source-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, _scrollbarGutter + 4, 0),
          child: ConstrainedBox(
            key: ValueKey('lua-dlc-$paneId-header'),
            constraints: BoxConstraints(
              minHeight: ui.TonalButtonSize.bar.button,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    current ? context.l10n.luaDlcCurrentTitle : _sourceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.AppTextStyle.headline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ui.MetaChip(
                  key: ValueKey(
                    current ? 'lua-dlc-current-count' : 'lua-dlc-source-count',
                  ),
                  label: '${entries.length}',
                ),
                if (!current) ...[
                  const SizedBox(width: 8),
                  ui.TonalButton(
                    key: const ValueKey('lua-dlc-add-all'),
                    glyph: ui.AppGlyphs.add,
                    label: context.l10n.luaDlcAddAll,
                    onPressed:
                        snapshot.canEdit &&
                            !_saving &&
                            !loading &&
                            entries.isNotEmpty
                        ? () => _add(entries)
                        : null,
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: error != null
              ? _errorStatus(error, _loadCandidates)
              : current && !snapshot.canEdit
              ? ui.NullStatus(
                  label: context.l10n.luaDlcNoFile,
                  illustration: ui.NullStatusIllustration.lua,
                )
              : ui.NullStatusSwitcher(
                  isLoading: loading,
                  isEmpty: entries.isEmpty,
                  nullStatus: ui.NullStatus(
                    label: current
                        ? context.l10n.luaDlcCurrentEmpty
                        : context.l10n.luaDlcSourceEmpty,
                    illustration: ui.NullStatusIllustration.lua,
                  ),
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: ui.FloatingBarScope(
                      inset: 0,
                      child: ui.CommonScrollBar(
                        key: ValueKey('lua-dlc-$paneId-scrollbar'),
                        controller: scroll,
                        child: ui.FadeEdge(
                          key: ValueKey('lua-dlc-$paneId-fade'),
                          side: ui.FadeEdgeSide.both,
                          extent: _listFadeExtent,
                          child: ui.KeyedAnimatedList<LuaDlcEntry>(
                            key: ValueKey('lua-dlc-$paneId-list'),
                            items: entries,
                            keyOf: (entry) => entry.appId,
                            controller: scroll,
                            separator: const SizedBox(height: 8),
                            padding: const EdgeInsets.fromLTRB(
                              0,
                              _listFadeExtent,
                              _scrollbarGutter,
                              _listFadeExtent,
                            ),
                            itemBuilder: (context, entry) => _tile(
                              entry,
                              current: current,
                              alreadyConfigured:
                                  !current &&
                                  configuredIds.contains(entry.appId),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _tile(
    LuaDlcEntry entry, {
    required bool current,
    required bool alreadyConfigured,
  }) {
    final metadata = _metadata[entry.appId];
    final canEdit = _snapshot!.canEdit && !_saving && !_loadingSource;
    final action = canEdit
        ? () => current ? _remove(entry.appId) : _add([entry], manual: true)
        : null;
    return GestureDetector(
      key: ValueKey(
        'lua-dlc-${current ? 'current' : 'candidate'}-${entry.appId}',
      ),
      onDoubleTap: current ? null : action,
      child: ui.CommonCard(
        inert: true,
        radius: 20,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ui.AppImage(
                url: metadata?.headerImage ?? '',
                width: 88,
                height: 52,
                fit: BoxFit.cover,
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      metadata?.name ??
                          context.l10n.contentImportAppIdLabel(entry.appId),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ui.AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          context.l10n.contentImportAppIdLabel(entry.appId),
                          style: ui.AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        ),
                        ui.MetaChip(
                          label: entry.hasKey
                              ? context.l10n.luaDlcHasKey
                              : context.l10n.luaDlcAppIdOnly,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ui.DashboardIconButton(
                key: ValueKey(
                  'lua-dlc-${current ? 'remove' : 'add'}-${entry.appId}',
                ),
                glyph: current
                    ? ui.AppGlyphs.remove
                    : alreadyConfigured
                    ? ui.AppGlyphs.check
                    : ui.AppGlyphs.add,
                tooltip: current
                    ? context.l10n.removeDlc
                    : alreadyConfigured
                    ? context.l10n.luaDlcApplySourceAgain
                    : context.l10n.addToLua,
                selected: alreadyConfigured,
                selectedBackgroundColor: context.colorScheme.primaryContainer,
                selectedForegroundColor: context.colorScheme.onPrimaryContainer,
                onPressed: action,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
