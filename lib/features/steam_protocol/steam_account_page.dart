import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../library/library_service.dart';
import 'steam_avatar.dart';

class SteamAccountManagerPage extends StatefulWidget {
  const SteamAccountManagerPage({super.key, required this.library});

  final LibraryService library;

  @override
  State<SteamAccountManagerPage> createState() =>
      _SteamAccountManagerPageState();
}

class _SteamAccountManagerPageState extends State<SteamAccountManagerPage> {
  bool _busy = false;

  Future<void> _run(String title, Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) appui.showAppSuccess(context, title);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switch(SteamLocalAccount account) async {
    final texts = context.l10n;
    final confirmed = await appui.AppDialogs.confirm(
      context,
      title: texts.switchSteamAccount,
      message: texts.steamWillRestartToSwitchAccount,
    );
    if (confirmed != true) return;
    await _run(
      texts.switchSteamAccount,
      () => widget.library.switchAccount(account.accountName),
    );
  }

  Future<void> _add() async {
    final texts = context.l10n;
    final confirmed = await appui.AppDialogs.confirm(
      context,
      title: texts.addSteamAccount,
      message: texts.steamWillOpenItsOwnLogin,
    );
    if (confirmed != true) return;
    await _run(texts.addSteamAccount, widget.library.openSteamLogin);
  }

  Future<void> _refresh() async {
    await _run(context.l10n.refresh, widget.library.refreshAccounts);
  }

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    return ListenableBuilder(
      listenable: widget.library,
      builder: (context, _) {
        final accounts = widget.library.accounts;
        return flapp.AppScaffold(
          title: texts.accountManagement,
          isLoading: _busy,
          actions: [
            IconButton(
              tooltip: texts.refresh,
              onPressed: _busy ? null : _refresh,
              icon: const ui.GlyphIcon(flapp.AppGlyphs.refresh),
            ),
            IconButton(
              tooltip: texts.addSteamAccount,
              onPressed: _busy ? null : _add,
              icon: const ui.GlyphIcon(flapp.AppGlyphs.add),
            ),
          ],
          body: ListView(
            padding: ui.Scrollbar.pageContentPadding(
              context,
              top: flapp.pageContentTopInset,
              bottom: 28 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              if (accounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: ui.NullStatus(
                    scrollable: false,
                    label: texts.noSteamAccounts,
                    description: texts.noSteamAccountsDescription,
                    illustration: flapp.AppIllustration.steam,
                    action: ui.TonalButton(
                      glyph: flapp.AppGlyphs.add,
                      label: texts.addSteamAccount,
                      onPressed: _busy ? null : _add,
                    ),
                  ),
                )
              else
                ui.generateSection(
                  title: texts.steamAccounts,
                  items: [
                    for (final account in accounts)
                      ui.DecorationListItem(
                        leading: SteamAvatar(
                          path: widget.library.avatarPath(account),
                          size: 38,
                        ),
                        title: Text(
                          account.personaName.isEmpty
                              ? account.accountName
                              : account.personaName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          account.accountName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: account.mostRecent || _busy
                            ? null
                            : () => _switch(account),
                        trailing: ui.MetaChip(
                          label: account.mostRecent
                              ? texts.currentSteamAccount
                              : texts.switchSteamAccount,
                        ),
                      ),
                  ],
                  footer: texts.accountManagerHint,
                ),
              ui.generateSection(
                items: [
                  ui.DecorationListItem(
                    leading: const ui.GlyphIcon(flapp.AppGlyphs.add, size: 20),
                    title: Text(texts.addSteamAccount),
                    subtitle: Text(texts.addSteamAccountDescription),
                    onPressed: _busy ? null : _add,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
