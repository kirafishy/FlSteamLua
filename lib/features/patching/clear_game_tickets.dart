import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/routes.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../core/game_entry.dart';
import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../library/library_service.dart';
import 'ticket_authorization.dart';
import 'ticket_clear_sheet.dart';
import 'ticket_page.dart';

Future<void> clearGameTickets(
  BuildContext context, {
  required GameEntry game,
  required LibraryService library,
  required TicketAuthorizationStore store,
  required TaskCenter tasks,
}) async {
  final texts = context.l10n;
  final luaPaths = <String>{if (game.luaPath != null) game.luaPath!};
  for (final root in await library.fileRecoveryRoots('${game.appId}.lua')) {
    luaPaths.add(p.join(root, '${game.appId}.lua'));
    luaPaths.add(p.join(root, 'Disable', '${game.appId}.lua'));
  }
  final TicketClearPlan plan;
  try {
    plan = await store.prepareClear(game.appId, luaPaths: luaPaths.toList());
  } on TicketLuaCleanupException {
    throw FormatException(texts.ticketLuaManualCleanup);
  }
  if (!context.mounted) return;
  if (!plan.hasChanges) {
    appui.showAppFeedback(context, texts.ticketNothingToClear);
    return;
  }
  final stopSteam =
      plan.lua.isNotEmpty && await library.processActions.isRunning();
  if (!context.mounted) return;
  final confirmed = await showTicketClearSheet(
    context,
    plan: plan,
    gameName: game.name,
    stopSteam: stopSteam,
  );
  if (confirmed != true || !context.mounted) return;
  await tasks.run(texts.clearTicketAuthorization, (task) async {
    task.checkCancelled();
    if (plan.lua.isNotEmpty &&
        !stopSteam &&
        await library.processActions.isRunning()) {
      throw StateError(texts.closeSteamToContinue);
    }
    if (stopSteam) await library.processActions.stop();
    await store.clear(plan);
  }, appId: game.appId);
  if (!context.mounted) return;
  appui.showAppFeedback(
    context,
    texts.ticketCleared,
    level: flapp.MessageLevel.success,
    actionState: flapp.MessageActionState(
      actionText: texts.ticketRecovery,
      action: () => Navigator.of(context).push(
        appui.buildAppPageRoute<void>(
          context: context,
          builder: (_) => TicketPage(
            library: library,
            paths: library.paths,
            settings: library.settings,
            tasks: tasks,
            store: store,
            steamProcess: library.processActions,
            game: game,
            games: library.games,
          ),
        ),
      ),
    ),
  );
}
