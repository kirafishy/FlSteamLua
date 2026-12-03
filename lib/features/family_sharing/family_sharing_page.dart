import 'package:flutter/material.dart';

import '../../core/game_entry.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import '../kernel/kernel_service.dart';
import '../library/game_card.dart';

enum _GameSort { name, nameDescending, appId, appIdDescending }

class FamilySharingPage extends StatefulWidget {
  const FamilySharingPage({
    super.key,
    required this.kernel,
    required this.games,
    required this.onOpenKernel,
  });

  final KernelService kernel;
  final List<GameEntry> games;
  final VoidCallback onOpenKernel;

  @override
  State<FamilySharingPage> createState() => _FamilySharingPageState();
}

class _FamilySharingPageState extends State<FamilySharingPage> {
  final _currentScroll = ScrollController();
  final _gamesScroll = ScrollController();
  late final _search = ui.AppBarSearchState(
    onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
  );
  KernelFamilyShareSettings? _value;
  String _query = '';
  _GameSort _sort = _GameSort.name;
  late String _root;
  bool _loading = true;
  bool _saving = false;

  bool get _canEdit =>
      widget.kernel.supportsFamilySharing &&
      !_loading &&
      !_saving &&
      _value != null;

  @override
  void initState() {
    super.initState();
    widget.kernel.addListener(_kernelChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant FamilySharingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kernel != widget.kernel) {
      oldWidget.kernel.removeListener(_kernelChanged);
      widget.kernel.addListener(_kernelChanged);
      _load();
    }
  }

  @override
  void dispose() {
    widget.kernel.removeListener(_kernelChanged);
    _currentScroll.dispose();
    _gamesScroll.dispose();
    super.dispose();
  }

  void _kernelChanged() {
    if (_root != widget.kernel.installRoot) {
      _load();
    } else {
      setState(() {});
    }
  }

  Future<void> _load() async {
    final root = widget.kernel.installRoot;
    setState(() {
      _root = root;
      _loading = true;
      _value = null;
    });
    try {
      final value = await widget.kernel.readFamilyShareSettings();
      if (mounted && _root == root) setState(() => _value = value);
    } catch (error) {
      if (mounted && _root == root) ui.showAppError(context, error);
    } finally {
      if (mounted && _root == root) setState(() => _loading = false);
    }
  }

  Future<void> _save(KernelFamilyShareSettings value) async {
    final root = _root;
    setState(() => _saving = true);
    try {
      await widget.kernel.saveFamilyShareSettings(value);
      if (mounted && _root == root) setState(() => _value = value);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addByAppId() async {
    final root = _root;
    final existingIds = _value!.appIds;
    final value = await ui.AppDialogs.input(
      context,
      title: context.l10n.familyShareAddByAppId,
      labelText: context.l10n.appIdForExtraction,
      keyboardType: TextInputType.number,
      validator: (value) {
        final id = int.tryParse(value?.trim() ?? '');
        if (id == null || id <= 0 || id > 0xffffff || id == 480) {
          return context.l10n.familyShareInvalidAppId;
        }
        if (existingIds.contains(id)) {
          return context.l10n.familyShareAlreadyAdded;
        }
        return null;
      },
    );
    if (value == null || !mounted || _root != root || !_canEdit) return;
    await _save(
      _value!.copyWith(appIds: [..._value!.appIds, int.parse(value.trim())]),
    );
  }

  List<GameEntry> _filtered(Iterable<GameEntry> games) {
    final result = games
        .where(
          (game) => '${game.name} ${game.appId}'.toLowerCase().contains(_query),
        )
        .toList();
    result.sort((a, b) {
      final byId =
          _sort == _GameSort.appId || _sort == _GameSort.appIdDescending;
      var order = byId
          ? a.appId.compareTo(b.appId)
          : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (order == 0) order = a.appId.compareTo(b.appId);
      return _sort == _GameSort.nameDescending ||
              _sort == _GameSort.appIdDescending
          ? -order
          : order;
    });
    return result;
  }

  Widget _sortButton() => ui.CommonPopupBox(
    targetBuilder: (open) => ui.DashboardIconButton(
      key: const ValueKey('family-share-sort'),
      glyph: ui.AppGlyphs.sort,
      tooltip: context.l10n.sort,
      onPressed: open,
    ),
    popupBuilder: (_) => ui.CommonPopupMenu(
      items: [
        for (final (value, label) in [
          (_GameSort.name, context.l10n.nameAscending),
          (_GameSort.nameDescending, context.l10n.nameDescending),
          (_GameSort.appId, context.l10n.appidAscending),
          (_GameSort.appIdDescending, context.l10n.appidDescending),
        ])
          ui.CommonPopupMenuItem(
            label: label,
            checked: _sort == value,
            onPressed: () => setState(() => _sort = value),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final games = {for (final game in widget.games) game.appId: game};
    final current = _filtered([
      for (final id in _value?.appIds ?? const <int>[])
        games[id] ?? GameEntry(appId: id, name: texts.appIdFallback('$id')),
    ]);
    final candidates = _filtered(games.values);
    return ui.CommonScaffold(
      title: texts.familySharing,
      searchState: _search,
      searchHint: texts.searchGamesOrAppid,
      isLoading: _loading || _saving,
      actions: [
        ui.DashboardIconButton(
          key: const ValueKey('family-share-info'),
          glyph: ui.AppGlyphs.info,
          tooltip: texts.familySharing,
          onPressed: () => ui.AppDialogs.alert(
            context,
            title: texts.familySharing,
            message: texts.familyShareDescription,
          ),
        ),
        ui.DashboardIconButton(
          key: const ValueKey('family-share-refresh'),
          glyph: ui.AppGlyphs.refresh,
          tooltip: texts.refresh,
          onPressed: _loading || _saving ? null : _load,
        ),
        ui.DashboardIconButton(
          key: const ValueKey('family-share-add'),
          glyph: ui.AppGlyphs.add,
          tooltip: texts.familyShareAddByAppId,
          onPressed: _canEdit ? _addByAppId : null,
        ),
        _sortButton(),
      ],
      trailingAction: Tooltip(
        message: texts.familyShareEnabled,
        child: ui.CommonSwitch(
          key: const ValueKey('family-share-enabled'),
          value: _value?.enabled ?? false,
          semanticLabel: texts.familyShareEnabled,
          onChanged: _canEdit
              ? (enabled) => _save(_value!.copyWith(enabled: enabled))
              : null,
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, ui.pageContentTopInset, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.kernel.supportsFamilySharing) ...[
              ui.generateSection(
                items: [
                  ui.DecorationListItem(
                    key: const ValueKey('family-share-kernel-required'),
                    leading: const ui.GlyphIcon(ui.AppGlyphs.wrench),
                    title: Text(texts.kernelManagement),
                    subtitle: Text(
                      texts.familyShareKernelRequired(
                        familyShareMinimumKernelVersion,
                      ),
                    ),
                    trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                    onPressed: widget.onOpenKernel,
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: _loading
                  ? const ui.CommonCircleLoading.page()
                  : _value == null
                  ? ui.NullStatus(
                      label: texts.failed,
                      illustration: ui.NullStatusIllustration.error,
                      action: ui.TonalButton(
                        glyph: ui.AppGlyphs.refresh,
                        label: texts.refresh,
                        onPressed: _load,
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final left = _pane(current, current: true);
                        final right = _pane(candidates, current: false);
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
          ],
        ),
      ),
    );
  }

  Widget _pane(List<GameEntry> games, {required bool current}) {
    final texts = context.l10n;
    final scroll = current ? _currentScroll : _gamesScroll;
    return Column(
      key: ValueKey(
        current ? 'family-share-current' : 'family-share-candidates',
      ),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            4,
            4,
            ui.CommonScrollBar.gutterOf(context) + 4,
            0,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: ui.TonalButtonSize.bar.button,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    current ? texts.familyShareAllowlist : texts.allGames,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.AppTextStyle.headline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ui.MetaChip(label: '${games.length}'),
              ],
            ),
          ),
        ),
        Expanded(
          child: ui.NullStatusSwitcher(
            isEmpty: games.isEmpty,
            isSearching: _query.isNotEmpty,
            nullStatus: ui.NullStatus(
              label: current
                  ? texts.familyShareEmpty
                  : texts.yourLibraryHasNoGamesYet,
              description: current ? texts.familyShareEmptyDescription : null,
              illustration: ui.NullStatusIllustration.steam,
            ),
            searchStatus: ui.NullStatus(
              label: texts.noSearchResults,
              illustration: ui.NullStatusIllustration.search,
            ),
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: ui.FloatingBarScope(
                inset: 0,
                child: ui.CommonScrollBar(
                  controller: scroll,
                  child: ui.FadeEdge(
                    side: ui.FadeEdgeSide.both,
                    extent: 24,
                    child: ui.KeyedAnimatedList<GameEntry>(
                      items: games,
                      keyOf: (game) => game.appId,
                      controller: scroll,
                      separator: const SizedBox(height: 8),
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      itemBuilder: (context, game) =>
                          _tile(game, current: current),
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

  Widget _tile(GameEntry game, {required bool current}) {
    final included = _value!.appIds.contains(game.appId);
    final validId =
        game.appId > 0 && game.appId <= 0xffffff && game.appId != 480;
    final canChange = _canEdit && (current || validId && !included);
    return ui.CommonCard(
      key: ValueKey(
        'family-share-${current ? 'game' : 'candidate'}-${game.appId}',
      ),
      inert: true,
      radius: 20,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 88,
                height: 52,
                child: GameCoverImage(
                  game: game,
                  settings: widget.kernel.settings,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    game.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ui.AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    context.l10n.appIdFallback('${game.appId}'),
                    style: ui.AppTextStyle.caption1.of(context),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ui.DashboardIconButton(
              key: ValueKey(
                'family-share-${current ? 'remove' : 'add'}-${game.appId}',
              ),
              glyph: current
                  ? ui.AppGlyphs.remove
                  : included
                  ? ui.AppGlyphs.check
                  : ui.AppGlyphs.add,
              selected: !current && included,
              tooltip: current
                  ? context.l10n.familyShareRemove(game.name)
                  : !validId
                  ? context.l10n.familyShareInvalidAppId
                  : included
                  ? context.l10n.familyShareAlreadyAdded
                  : context.l10n.familyShareAdd,
              onPressed: canChange
                  ? () => _save(
                      _value!.copyWith(
                        appIds: current
                            ? _value!.appIds
                                  .where((id) => id != game.appId)
                                  .toList()
                            : [..._value!.appIds, game.appId],
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
