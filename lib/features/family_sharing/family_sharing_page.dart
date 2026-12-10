import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/game_entry.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../kernel/kernel_service.dart';
import 'family_sharing_controller.dart';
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
  late final _search = flapp.AppBarSearchState(
    onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
  );
  late FamilySharingController _controller;
  String _query = '';
  _GameSort _sort = _GameSort.name;

  bool get _canEdit =>
      widget.kernel.supportsFamilySharing &&
      !_controller.isLoading &&
      _controller.value != null;

  @override
  void initState() {
    super.initState();
    widget.kernel.addListener(_kernelChanged);
    _bindController();
  }

  @override
  void didUpdateWidget(covariant FamilySharingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kernel != widget.kernel) {
      oldWidget.kernel.removeListener(_kernelChanged);
      widget.kernel.addListener(_kernelChanged);
      _bindController(previous: _controller);
    }
  }

  @override
  void dispose() {
    widget.kernel.removeListener(_kernelChanged);
    _controller.removeListener(_changed);
    _currentScroll.dispose();
    _gamesScroll.dispose();
    super.dispose();
  }

  void _bindController({FamilySharingController? previous}) {
    previous?.removeListener(_changed);
    _controller = widget.kernel.familySharing;
    _controller.addListener(_changed);
    final controller = _controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_controller, controller)) {
        _run(controller.load);
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _kernelChanged() {
    if (_controller != widget.kernel.familySharing) {
      _bindController(previous: _controller);
    }
    _changed();
  }

  Future<void> _run(Future<void> Function() action) async {
    final controller = _controller;
    try {
      await action();
    } catch (error) {
      if (mounted && _controller == controller) {
        appui.showAppError(context, error);
      }
    }
  }

  Future<void> _load() => _run(() => _controller.load(refresh: true));

  Future<void> _setIncluded(int appId, bool included) =>
      _run(() => _controller.setIncluded(appId, included));
  Future<void> _addByAppId() async {
    final controller = _controller;
    final existingIds = _controller.value!.appIds;
    final value = await appui.AppDialogs.input(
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
    if (value == null || !mounted || _controller != controller || !_canEdit) {
      return;
    }
    await _setIncluded(int.parse(value.trim()), true);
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

  Widget _sortButton() => ui.PopupAnchor(
    targetBuilder: (open) => flapp.DashboardIconButton(
      key: const ValueKey('family-share-sort'),
      glyph: flapp.AppGlyphs.sort,
      tooltip: context.l10n.sort,
      onPressed: open,
    ),
    popupBuilder: (_) => ui.PopupMenu(
      items: [
        for (final (value, label) in [
          (_GameSort.name, context.l10n.nameAscending),
          (_GameSort.nameDescending, context.l10n.nameDescending),
          (_GameSort.appId, context.l10n.appidAscending),
          (_GameSort.appIdDescending, context.l10n.appidDescending),
        ])
          ui.PopupMenuItem(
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
      for (final id in _controller.value?.appIds ?? const <int>[])
        games[id] ?? GameEntry(appId: id, name: texts.appIdFallback('$id')),
    ]);
    final candidates = _filtered(games.values);
    return flapp.AppScaffold(
      title: texts.familySharing,
      searchState: _search,
      searchHint: texts.searchGamesOrAppid,
      isLoading: _controller.isLoading,
      actionGroups: [
        [
          flapp.DashboardIconButton(
            key: const ValueKey('family-share-refresh'),
            glyph: flapp.AppGlyphs.refresh,
            tooltip: texts.refresh,
            onPressed: _controller.isLoading || _controller.isSaving
                ? null
                : _load,
          ),
          _sortButton(),
        ],
        [
          flapp.DashboardIconButton(
            key: const ValueKey('family-share-info'),
            glyph: flapp.AppGlyphs.info,
            tooltip: texts.familySharing,
            onPressed: () => appui.AppDialogs.alert(
              context,
              title: texts.familySharing,
              message: texts.familyShareDescription,
            ),
          ),
          flapp.DashboardIconButton(
            key: const ValueKey('family-share-add'),
            glyph: flapp.AppGlyphs.add,
            tooltip: texts.familyShareAddByAppId,
            onPressed: _canEdit ? _addByAppId : null,
          ),
        ],
      ],
      trailingAction: Tooltip(
        message: texts.familyShareEnabled,
        child: ui.Switch(
          key: const ValueKey('family-share-enabled'),
          value: _controller.value?.enabled ?? false,
          semanticLabel: texts.familyShareEnabled,
          onChanged: _canEdit
              ? (enabled) => _run(() => _controller.setEnabled(enabled))
              : null,
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(
          16,
          flapp.pageContentTopInset,
          16,
          16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.kernel.supportsFamilySharing) ...[
              ui.generateSection(
                items: [
                  ui.DecorationListItem(
                    key: const ValueKey('family-share-kernel-required'),
                    leading: const ui.GlyphIcon(flapp.AppGlyphs.wrench),
                    title: Text(texts.kernelManagement),
                    subtitle: Text(
                      texts.familyShareKernelRequired(
                        familyShareMinimumKernelVersion,
                      ),
                    ),
                    trailing: const ui.GlyphIcon(
                      flapp.AppGlyphs.chevronForward,
                    ),
                    onPressed: widget.onOpenKernel,
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: _controller.isLoading
                  ? const Center(child: ui.ActivityIndicator.page())
                  : _controller.value == null
                  ? ui.NullStatus(
                      label: texts.failed,
                      illustration: flapp.AppIllustration.error,
                      action: ui.TonalButton(
                        glyph: flapp.AppGlyphs.refresh,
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
            ui.Scrollbar.gutterOf(context) + 4,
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
              illustration: flapp.AppIllustration.steam,
            ),
            searchStatus: ui.NullStatus(
              label: texts.noSearchResults,
              illustration: flapp.AppIllustration.search,
            ),
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: ui.FloatingBarScope(
                inset: 0,
                child: ui.Scrollbar(
                  controller: scroll,
                  child: flapp.FadeEdge(
                    side: flapp.FadeEdgeSide.both,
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
    final included = _controller.value!.appIds.contains(game.appId);
    final validId =
        game.appId > 0 && game.appId <= 0xffffff && game.appId != 480;
    final canChange =
        _canEdit &&
        !_controller.isPending(game.appId) &&
        (current || validId && !included);
    return ui.Card(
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
            flapp.DashboardIconButton(
              key: ValueKey(
                'family-share-${current ? 'remove' : 'add'}-${game.appId}',
              ),
              glyph: current
                  ? flapp.AppGlyphs.remove
                  : included
                  ? flapp.AppGlyphs.check
                  : flapp.AppGlyphs.add,
              selected: !current && included,
              tooltip: current
                  ? context.l10n.familyShareRemove(game.name)
                  : !validId
                  ? context.l10n.familyShareInvalidAppId
                  : included
                  ? context.l10n.familyShareAlreadyAdded
                  : context.l10n.familyShareAdd,
              onPressed: canChange
                  ? () => _setIncluded(game.appId, !current)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
