import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../steam_protocol/steam_avatar.dart';
import 'library_service.dart' show SteamLocalAccount;

class SteamAccountOption {
  const SteamAccountOption({
    required this.id,
    required this.name,
    this.accountName = '',
    this.steamId = '',
    this.avatarPath,
  });

  factory SteamAccountOption.fromAccount(
    SteamLocalAccount account, {
    String? avatarPath,
  }) => SteamAccountOption(
    id: account.accountId,
    name: account.personaName.isEmpty
        ? account.accountName
        : account.personaName,
    accountName: account.accountName,
    steamId: account.steamId,
    avatarPath: avatarPath ?? account.avatarPath,
  );

  final String id;
  final String name;
  final String accountName;
  final String steamId;
  final String? avatarPath;
}

/// Combines known local accounts with account directories discovered by a page.
/// Resolving avatars happens here, rather than on each filter or search rebuild.
List<SteamAccountOption> steamAccountOptions({
  required Iterable<SteamLocalAccount> accounts,
  String? Function(SteamLocalAccount)? avatarPath,
  Iterable<String> additionalAccountIds = const [],
}) {
  final options = <String, SteamAccountOption>{
    for (final account in accounts)
      account.accountId: SteamAccountOption.fromAccount(
        account,
        avatarPath: avatarPath?.call(account),
      ),
  };
  for (final id in additionalAccountIds) {
    options.putIfAbsent(id, () => SteamAccountOption(id: id, name: id));
  }
  return options.values.toList();
}

class SteamAccountSelectorButton extends StatelessWidget {
  const SteamAccountSelectorButton({
    super.key,
    required this.accounts,
    required this.selectedId,
    required this.onSelected,
    this.allowAll = false,
    this.enabled = true,
    this.title,
  });

  final List<SteamAccountOption> accounts;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final bool allowAll;
  final bool enabled;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final id = selectedId;
    final selected = accounts.where((account) => account.id == id).firstOrNull;
    final hasSelection = id != null && id.isNotEmpty;
    final label = title ?? context.l10n.steamAccount;
    return flapp.DashboardIconButton(
      glyph: flapp.AppGlyphs.account,
      selected: hasSelection,
      iconSize: hasSelection ? 28 : 18,
      icon: hasSelection
          ? SteamAvatar(
              key: ValueKey('steam-account-avatar-$id'),
              path: selected?.avatarPath,
              size: 28,
            )
          : null,
      tooltip: hasSelection
          ? '$label · ${selected?.name ?? id} ($id)'
          : allowAll
          ? context.l10n.cloudAllAccounts
          : label,
      onPressed: !enabled
          ? null
          : () async {
              final result = await showSteamAccountPicker(
                context,
                accounts: accounts,
                selectedId: selectedId,
                allowAll: allowAll,
                title: label,
              );
              if (result != null && context.mounted) onSelected(result);
            },
    );
  }
}

Future<String?> showSteamAccountPicker(
  BuildContext context, {
  required List<SteamAccountOption> accounts,
  String? selectedId,
  bool allowAll = false,
  String? title,
}) => ui.showModalSideSheet<String>(
  context: context,
  builder: (context) => _SteamAccountPicker(
    accounts: accounts,
    selectedId: selectedId,
    allowAll: allowAll,
    title: title ?? context.l10n.steamAccount,
  ),
);

// Adapts FlClash SelectionSheet's grouped searchable rows to local Steam
// identities, retaining the app's shared side-sheet and avatar presentation.
class _SteamAccountPicker extends StatefulWidget {
  const _SteamAccountPicker({
    required this.accounts,
    required this.selectedId,
    required this.allowAll,
    required this.title,
  });

  final List<SteamAccountOption> accounts;
  final String? selectedId;
  final bool allowAll;
  final String title;

  @override
  State<_SteamAccountPicker> createState() => _SteamAccountPickerState();
}

class _SteamAccountPickerState extends State<_SteamAccountPicker> {
  final _scroll = ScrollController();
  late final _search = flapp.AppBarSearchState(
    onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
  );
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.accounts.where((account) {
      return '${account.name} ${account.accountName} ${account.id} ${account.steamId}'
          .toLowerCase()
          .contains(_query);
    }).toList();
    final showAll = widget.allowAll && _query.isEmpty;
    return flapp.SideSheetScaffold(
      title: widget.title,
      searchState: widget.accounts.length >= 8 || _query.isNotEmpty
          ? _search
          : null,
      body: accounts.isEmpty && !showAll
          ? ui.NullStatus(
              label: _query.isEmpty
                  ? context.l10n.noSteamAccounts
                  : context.l10n.noSearchResults,
              illustration: flapp.AppIllustration.data,
            )
          : ui.Scrollbar(
              controller: _scroll,
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(
                  16,
                  flapp.SideSheetScaffold.headerHeight + 16,
                  16,
                  24,
                ),
                children: [
                  ui.generateSection(
                    items: [
                      if (showAll)
                        _row(
                          context,
                          id: '',
                          name: context.l10n.cloudAllAccounts,
                          leading: const ui.GlyphIcon(flapp.AppGlyphs.account),
                        ),
                      for (final account in accounts)
                        _row(
                          context,
                          id: account.id,
                          name: account.name,
                          leading: SteamAvatar(
                            path: account.avatarPath,
                            size: 28,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  Widget _row(
    BuildContext context, {
    required String id,
    required String name,
    required Widget leading,
  }) {
    final selected = widget.selectedId == id;
    return ui.DecorationListItem(
      key: ValueKey('steam-account-option-$id'),
      leading: leading,
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: id.isNotEmpty && name != id ? Text(id) : null,
      isSelected: selected,
      trailing: selected ? const ui.SelectionCheck() : null,
      onPressed: () => Navigator.of(context).pop(id),
    );
  }
}
