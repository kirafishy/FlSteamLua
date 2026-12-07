// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/game_entry.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;

class GamePatchNavigationPage extends StatelessWidget {
  const GamePatchNavigationPage({
    super.key,
    this.game,
    required this.onOpenDownloads,
    required this.onOpenLocalPatches,
    required this.onOpenOfflinePatch,
  });

  final GameEntry? game;
  final ValueChanged<GameEntry?> onOpenDownloads;
  final ValueChanged<GameEntry?> onOpenLocalPatches;
  final ValueChanged<GameEntry?> onOpenOfflinePatch;

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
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
                key: const ValueKey('patch-navigation-offline'),
                leading: const ui.GlyphIcon(ui.AppGlyphs.memory),
                title: Text(texts.offlinePatchTitle),
                subtitle: Text(texts.offlinePatchDescription),
                trailing: const ui.GlyphIcon(ui.AppGlyphs.chevronForward),
                onPressed: () => onOpenOfflinePatch(game),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
