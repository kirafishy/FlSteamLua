import '../../l10n/app_localizations.dart';
import 'key_cache_models.dart';

String formatKeyCacheUpdateSummary(
  KeyCacheUpdateResult result,
  AppLocalizations l10n,
) {
  final depots = result.depotKeys;
  final tokens = result.appTokens;
  return [
    result.sourceName,
    l10n.keyCacheUpdateDepotSummary(
      depots.total,
      depots.added,
      depots.removed,
      depots.changed,
    ),
    l10n.keyCacheUpdateTokenSummary(
      tokens.total,
      tokens.added,
      tokens.removed,
      tokens.changed,
    ),
    if (depots.skipped != 0 || tokens.skipped != 0)
      l10n.keyCacheUpdateSkippedSummary(depots.skipped, tokens.skipped),
  ].join('\n');
}
