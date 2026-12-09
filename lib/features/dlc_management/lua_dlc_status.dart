import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../steam_protocol/steam_dlc_catalog.dart';

/// The same Lua key state is shown in management and structure inspection.
class LuaDlcStatus extends StatelessWidget {
  const LuaDlcStatus({
    super.key,
    required this.appId,
    required this.hasKey,
    this.info,
    this.missingKeys = const {},
    this.showDetails = true,
  });

  final int appId;
  final bool hasKey;
  final SteamDlcInfo? info;
  final Set<int> missingKeys;
  final bool showDetails;

  @override
  Widget build(BuildContext context) {
    final ids = missingKeys.toList()..sort();
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ui.MetaChip(
          label: hasKey
              ? context.l10n.luaDlcHasKey
              : context.l10n.luaDlcAppIdOnly,
        ),
        if (showDetails && info?.depotKind == DlcDepotKind.unknown)
          ui.MetaChip(label: context.l10n.luaDlcDepotUnknown),
        if (showDetails &&
            info?.depotKind == DlcDepotKind.shared &&
            info!.unusedDepotIds.isNotEmpty)
          ui.MetaChip(
            key: ValueKey('lua-dlc-unused-depots-$appId'),
            label: context.l10n.luaDlcSeparateDepotUnused,
          ),
        if (showDetails && ids.isNotEmpty)
          Tooltip(
            message: context.l10n.luaDlcMissingDepotKeys(ids.join(', ')),
            child: ui.TonalChip(
              key: ValueKey('lua-dlc-missing-keys-$appId'),
              label: context.l10n.luaDlcMissingKeyCount(ids.length),
              color: context.colorScheme.errorContainer,
              foregroundColor: context.colorScheme.onErrorContainer,
            ),
          ),
      ],
    );
  }
}
