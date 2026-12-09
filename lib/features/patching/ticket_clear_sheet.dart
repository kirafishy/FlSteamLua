import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:path/path.dart' as p;

import '../../platform/windows/registry_editor.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'ticket_authorization.dart';

/// Uses the same preview and confirmation frame as ticket application/restores.
Future<bool?> showTicketClearSheet(
  BuildContext context, {
  required TicketClearPlan plan,
  required String gameName,
  required bool stopSteam,
}) => ui.showModalSideSheet<bool>(
  context: context,
  builder: (context) {
    final texts = context.l10n;
    return flapp.SideSheetScaffold(
      title: texts.clearTicketAuthorization,
      actions: [
        flapp.SideSheetHeaderButton(
          key: const ValueKey('confirm-ticket-clear'),
          tooltip: texts.clearTicketAuthorization,
          icon: const ui.GlyphIcon(flapp.AppGlyphs.delete),
          onPressed: plan.hasChanges
              ? () => Navigator.pop(context, true)
              : null,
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
                subtitle: Text('AppID ${plan.appId}'),
              ),
              if (plan.registryValues.isNotEmpty)
                ui.DecorationListItem(
                  title: Text(plan.registryValues.join(' · ')),
                  subtitle: SelectableText(
                    'HKEY_CURRENT_USER\\${steamAppRegistryPath(plan.appId)}',
                  ),
                ),
            ],
            footer: plan.hasChanges
                ? texts.ticketClearDescription
                : texts.ticketNothingToClear,
          ),
          if (plan.lua.isNotEmpty)
            ui.generateSection(
              title: texts.ticketLuaCleanup,
              items: [
                for (final edit in plan.lua)
                  ui.DecorationListItem(
                    title: Text(p.basename(edit.path)),
                    subtitle: SelectableText(
                      '${edit.path}\n${edit.statements.map((line) => '${line.line}: ${line.function}(${plan.appId}, …)').join('\n')}',
                    ),
                  ),
              ],
              footer: texts.ticketLuaCleanupDescription,
            ),
          if (stopSteam) ui.ListFooter(text: texts.ticketStopSteamForLua),
        ],
      ),
    );
  },
);
