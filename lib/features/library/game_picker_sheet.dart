// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/game_entry.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;

Future<GameEntry?> showGamePickerSheet(
  BuildContext context,
  List<GameEntry> games, {
  String? title,
  String? emptyLabel,
  int? selectedAppId,
}) => ui.showModalSideSheet<GameEntry>(
  context: context,
  builder: (_) => _GamePicker(
    games: games,
    title: title,
    emptyLabel: emptyLabel,
    selectedAppId: selectedAppId,
  ),
);

class _GamePicker extends StatefulWidget {
  const _GamePicker({
    required this.games,
    this.title,
    this.emptyLabel,
    this.selectedAppId,
  });
  final List<GameEntry> games;
  final String? title;
  final String? emptyLabel;
  final int? selectedAppId;
  @override
  State<_GamePicker> createState() => _GamePickerState();
}

class _GamePickerState extends State<_GamePicker> {
  final _scroll = ScrollController();
  String _query = '';
  late final _search = ui.AppBarSearchState(
    onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final games = widget.games
        .where(
          (game) => '${game.name} ${game.appId}'.toLowerCase().contains(_query),
        )
        .toList();
    return ui.SideSheetScaffold(
      title: widget.title ?? context.l10n.chooseAGame,
      searchState: _search,
      body: Padding(
        padding: games.isEmpty
            ? const EdgeInsets.only(
                top: ui.SideSheetScaffold.headerHeight + 16,
                bottom: 24,
              )
            : EdgeInsets.zero,
        child: ui.NullStatusSwitcher(
          isEmpty: games.isEmpty,
          isSearching: _query.isNotEmpty,
          nullStatus: ui.NullStatus(
            label: widget.emptyLabel ?? context.l10n.yourLibraryHasNoGamesYet,
            illustration: ui.NullStatusIllustration.steam,
          ),
          searchStatus: ui.NullStatus(
            label: context.l10n.noSearchResults,
            illustration: ui.NullStatusIllustration.search,
          ),
          child: ui.CommonScrollBar(
            controller: _scroll,
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(
                16,
                ui.SideSheetScaffold.headerHeight + 16,
                16,
                24,
              ),
              itemCount: games.length,
              itemBuilder: (_, index) {
                final game = games[index];
                return ui.ItemPositionProvider(
                  position: ui.ItemPosition.get(index, games.length),
                  child: ui.DecorationListItem(
                    key: ValueKey('game-picker-${game.appId}'),
                    title: Text(game.name),
                    subtitle: Text(
                      [
                        'AppID ${game.appId}',
                        if (game.hasLua) context.l10n.luaLibrary,
                        if (game.isInstalled) context.l10n.installed,
                      ].join(' · '),
                    ),
                    trailing: game.appId == widget.selectedAppId
                        ? const ui.SelectionCheck()
                        : const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                    onPressed: () => Navigator.pop(context, game),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
