import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

import '../../core/game_entry.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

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
    return flapp.AppScaffold(
      title: texts.patchSettings,
      body: ListView(
        padding: ui.Scrollbar.pageContentPadding(
          context,
          top: flapp.pageContentTopInset,
          bottom: 28,
        ),
        children: [
          ui.generateSection(
            title: texts.gamePatches,
            items: [
              ui.DecorationListItem(
                key: const ValueKey('patch-navigation-downloads'),
                leading: const ui.GlyphIcon(flapp.AppGlyphs.cloudDownload),
                title: Text(texts.acquirePatches),
                subtitle: Text(texts.gamePatchDownloadDescription),
                trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
                onPressed: () => onOpenDownloads(game),
              ),
              ui.DecorationListItem(
                key: const ValueKey('patch-navigation-local'),
                leading: const ui.GlyphIcon(flapp.AppGlyphs.puzzle),
                title: Text(texts.localPatches),
                subtitle: Text(texts.downloadedPatchesDescription),
                trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
                onPressed: () => onOpenLocalPatches(game),
              ),
              ui.DecorationListItem(
                key: const ValueKey('patch-navigation-offline'),
                leading: const ui.GlyphIcon(flapp.AppGlyphs.memory),
                title: Text(texts.offlinePatchTitle),
                subtitle: Text(texts.offlinePatchDescription),
                trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
                onPressed: () => onOpenOfflinePatch(game),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
