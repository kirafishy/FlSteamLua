import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:path/path.dart' as p;

import 'package:fl_steam_lua/l10n/localization.dart';

import 'ticket_authorization.dart';

Future<TicketIdentityUpdate?> showTicketApplySheet(
  BuildContext context, {
  required TicketApplyPlan plan,
  required String? currentAccount,
  required bool stopSteam,
}) => ui.showModalSideSheet<TicketIdentityUpdate>(
  context: context,
  builder: (_) => _TicketApplySheet(
    plan: plan,
    currentAccount: currentAccount,
    stopSteam: stopSteam,
  ),
);

class _TicketApplySheet extends StatefulWidget {
  const _TicketApplySheet({
    required this.plan,
    required this.currentAccount,
    required this.stopSteam,
  });
  final TicketApplyPlan plan;
  final String? currentAccount;
  final bool stopSteam;
  @override
  State<_TicketApplySheet> createState() => _TicketApplySheetState();
}

class _TicketApplySheetState extends State<_TicketApplySheet> {
  var _identityUpdate = TicketIdentityUpdate.preserve;

  Widget _identityOption({
    required TicketIdentityUpdate value,
    required String title,
    required String description,
  }) => ui.DecorationListItem(
    key: ValueKey('ticket-identity-${value.name}'),
    leading: const ui.GlyphIcon(flapp.AppGlyphs.key, size: 20),
    title: Text(title),
    subtitle: Text(description),
    onPressed: () => setState(() => _identityUpdate = value),
    trailing: ui.Checkbox(
      value: _identityUpdate == value,
      isCircle: true,
      onChanged: (_) => setState(() => _identityUpdate = value),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final plan = widget.plan;
    return flapp.SideSheetScaffold(
      title: texts.confirmApplyTickets,
      actions: [
        flapp.SideSheetHeaderButton(
          key: const ValueKey('confirm-ticket-apply'),
          tooltip: texts.applyTicket,
          icon: const ui.GlyphIcon(flapp.AppGlyphs.checkCircle),
          onPressed: () => Navigator.pop(context, _identityUpdate),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          flapp.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                title: Text(texts.currentSteamLoginAccount),
                subtitle: Text(
                  widget.currentAccount ?? texts.ticketAccountUnavailable,
                ),
              ),
              ui.DecorationListItem(
                title: Text(texts.ticketOwnerAccount),
                subtitle: Text(plan.ticket.steamId.toString()),
              ),
              ui.DecorationListItem(
                title: Text(texts.cachedAuthorizationIdentity),
                subtitle: Text(
                  plan.before.steamId ?? texts.ticketIdentityNotSet,
                ),
              ),
            ],
            footer: texts.ticketApplyBackupDescription,
          ),
          ui.generateSection(
            title: texts.ticketIdentityAction,
            items: [
              _identityOption(
                value: TicketIdentityUpdate.preserve,
                title: texts.ticketIdentityPreserve,
                description: texts.ticketIdentityPreserveDescription,
              ),
              _identityOption(
                value: TicketIdentityUpdate.ticket,
                title: texts.syncAuthorizationIdentity(
                  plan.ticket.steamId.toString(),
                ),
                description: texts.ticketIdentitySaveWarning,
              ),
              if (plan.before.steamId != null)
                _identityOption(
                  value: TicketIdentityUpdate.clear,
                  title: texts.ticketIdentityClear,
                  description: texts.ticketIdentityClearDescription,
                ),
            ],
          ),
          if (plan.before.identityMismatch(plan.ticket.steamId) &&
              _identityUpdate == TicketIdentityUpdate.preserve)
            flapp.LogRecordCard(
              time: '',
              level: texts.ticketIdentityWarningLabel,
              message: texts.ticketCachedIdentityWarning,
              tone: flapp.RecordTone.warning,
            ),
          if (plan.lua.isNotEmpty)
            ui.generateSection(
              title: texts.ticketLuaCleanup,
              items: [
                for (final edit in plan.lua)
                  ui.DecorationListItem(
                    title: Text(p.basename(edit.path)),
                    subtitle: SelectableText(
                      '${edit.path}\n${edit.statements.map((line) => '${line.line}: ${line.function}(${plan.ticket.appId}, …)').join('\n')}',
                    ),
                  ),
              ],
              footer: texts.ticketLuaCleanupDescription,
            ),
          if (widget.stopSteam)
            ui.ListFooter(text: texts.ticketStopSteamForLua),
        ],
      ),
    );
  }
}

Future<bool?> showTicketRestoreSheet(
  BuildContext context, {
  required TicketRestorePlan plan,
  required String gameName,
  required bool stopSteam,
}) => ui.showModalSideSheet<bool>(
  context: context,
  builder: (context) {
    final texts = context.l10n;
    return flapp.SideSheetScaffold(
      title: texts.restorePreApplyCredentials,
      actions: [
        flapp.SideSheetHeaderButton(
          tooltip: texts.restore,
          key: const ValueKey('confirm-ticket-restore'),
          icon: const ui.GlyphIcon(flapp.AppGlyphs.checkCircle),
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          flapp.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                title: Text(gameName),
                subtitle: Text(plan.backup.createdAt.toLocal().toString()),
              ),
              ui.DecorationListItem(
                title: Text(texts.cachedAuthorizationIdentity),
                subtitle: Text(
                  plan.target.steamId ?? texts.ticketIdentityNotSet,
                ),
              ),
              ui.DecorationListItem(
                title: Text(texts.ticketRestoreCompleteSet),
              ),
              for (final edit in plan.lua)
                ui.DecorationListItem(
                  title: Text(p.basename(edit.path)),
                  subtitle: Text(edit.path),
                ),
            ],
            footer: stopSteam ? texts.ticketStopSteamForLua : null,
          ),
        ],
      ),
    );
  },
);
