import 'package:flutter/material.dart';

import '../../core/game_entry.dart';
import '../library/game_picker_sheet.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;

class GamePatchNavigationPage extends StatelessWidget {
  const GamePatchNavigationPage({
    super.key,
    this.game,
    this.games = const [],
    required this.onOpenDownloads,
    required this.onOpenLocalPatches,
    required this.onOpenGoldberg,
  });

  final GameEntry? game;
  final List<GameEntry> games;
  final ValueChanged<GameEntry?> onOpenDownloads;
  final ValueChanged<GameEntry?> onOpenLocalPatches;
  final ValueChanged<GameEntry> onOpenGoldberg;

  Future<void> _openGoldberg(BuildContext context) async {
    final installedGames = games
        .where((item) => item.installPath != null)
        .toList();
    final target = game?.installPath != null
        ? game
        : await showGamePickerSheet(context, installedGames);
    if (target != null) onOpenGoldberg(target);
  }

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final hasInstalledGame =
        game?.installPath != null ||
        games.any((item) => item.installPath != null);
    return ui.CommonScaffold(
      title: texts.patchSettings,
      body: ListView(
        padding: ui.CommonScrollBar.pageContentPadding(
          context,
          horizontal: 16,
          top: ui.pageContentTopInset,
          bottom: 28,
        ),
        children: [
          ui.generateSection(
            title: texts.gamePatches,
            items: [
              ui.DecorationListItem(
                key: const ValueKey('patch-navigation-downloads'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.cloudDownload),
                title: Text(texts.acquirePatches),
                subtitle: Text(texts.gamePatchDownloadDescription),
                trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                onPressed: () => onOpenDownloads(game),
              ),
              ui.DecorationListItem(
                key: const ValueKey('patch-navigation-local'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.puzzle),
                title: Text(texts.localPatches),
                subtitle: Text(texts.downloadedPatchesDescription),
                trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                onPressed: () => onOpenLocalPatches(game),
              ),
              ui.DecorationListItem(
                key: const ValueKey('patch-navigation-goldberg'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.memory),
                title: Text(texts.goldbergEmulator),
                subtitle: Text(texts.goldbergDescription),
                trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                onPressed: !hasInstalledGame
                    ? null
                    : () => _openGoldberg(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
