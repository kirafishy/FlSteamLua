import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
// Shared library game card; cloud statistics supplies its own read-only footer.
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/game_entry.dart';
import '../../core/settings_store.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../network/network_cover_image.dart';

class GameCard extends StatelessWidget {
  const GameCard({
    super.key,
    required this.game,
    required this.settings,
    required this.detailBuilder,
    this.onFavorite,
    this.onTap,
    this.footer,
    this.showStatus = true,
  });
  final GameEntry game;
  final SettingsStore settings;
  final Widget Function(GameEntry) detailBuilder;
  final VoidCallback? onFavorite;
  final VoidCallback? onTap;
  final Widget? footer;
  final bool showStatus;
  @override
  Widget build(BuildContext context) => ui.OpenContainer(
    openBuilder: (_, _) => detailBuilder(game),
    closedBuilder: (context, open) => ui.Card(
      radius: 26,
      enterActionsOnRight: true,
      onPressed: onTap ?? open,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  width: (constraints.maxWidth * .42).clamp(0, 176),
                  height: 96,
                  child: GameCoverImage(game: game, settings: settings),
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            game.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ui.AppTextStyle.headline.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                        if (onFavorite != null)
                          IconButton(
                            onPressed: onFavorite,
                            tooltip: game.isFavorite
                                ? context.l10n.unfavorite
                                : context.l10n.favorite,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: ui.GlyphIcon(
                              flapp.AppGlyphs.star,
                              size: 18,
                              fill: game.isFavorite ? 1 : 0,
                              color: game.isFavorite
                                  ? context.colorScheme.primary
                                  : context.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    if (showStatus) ...[
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 6,
                          children: [
                            if (game.isRunning)
                              flapp.DashboardChip(
                                label: context.l10n.running,
                                tone: flapp.DashboardChipTone.ok,
                                dot: true,
                              ),
                            if (game.isInstalled && !game.isRunning)
                              flapp.DashboardChip(
                                label: context.l10n.installed,
                              ),
                            if (game.hasLua)
                              flapp.DashboardChip(
                                label: game.luaEnabled
                                    ? 'Lua'
                                    : context.l10n.luaDisabled,
                                tone: game.luaEnabled
                                    ? flapp.DashboardChipTone.ok
                                    : flapp.DashboardChipTone.idle,
                              ),
                            if (game.versionPinned)
                              flapp.DashboardChip(
                                label: context.l10n.versionPinned,
                                tone: flapp.DashboardChipTone.ok,
                              ),
                            if (game.ownership == GameOwnership.owned)
                              flapp.DashboardChip(
                                label: context.l10n.owned,
                                tone: flapp.DashboardChipTone.ok,
                              ),
                          ],
                        ),
                      ),
                    ],
                    if (footer != null) ...[const SizedBox(height: 4), footer!],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class GameCoverImage extends StatelessWidget {
  const GameCoverImage({super.key, required this.game, required this.settings});
  final GameEntry game;
  final SettingsStore settings;
  @override
  Widget build(BuildContext context) => NetworkCoverImage(
    settings: settings,
    appId: game.appId,
    url: game.imageUrl,
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Theme.of(context).colorScheme.primaryContainer,
            Theme.of(context).colorScheme.secondaryContainer,
          ],
        ),
      ),
      child: Center(
        child: ui.GlyphIcon(
          flapp.AppGlyphs.photos,
          size: 36,
          color: Theme.of(context).colorScheme.onPrimaryContainer
              .withValues(alpha: .55),
        ),
      ),
    ),
    loadingBuilder: (_, child, progress) => progress == null
        ? child
        : ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Center(
              child: ui.GlyphIcon(
                flapp.AppGlyphs.photos,
                size: 30,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
  );
}
