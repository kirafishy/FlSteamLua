import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:flutter/widgets.dart';

import '../../core/game_entry.dart';
import '../../core/task_center.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'library_service.dart';

Future<void> requestGameFileValidation(
  BuildContext context, {
  required GameEntry game,
  required LibraryService library,
  required TaskCenter tasks,
}) async {
  final texts = context.l10n;
  if (game.isRunning) {
    appui.showAppFeedback(
      context,
      texts.gameValidationExitFirst(game.name),
      level: flapp.MessageLevel.warning,
    );
    return;
  }
  final confirmed = await appui.AppDialogs.confirm(
    context,
    title: texts.validateGameFiles,
    message: texts.gameValidationConfirmation(game.name),
    confirmText: texts.validateGameFiles,
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await tasks.run(texts.validateGameFiles, (task) async {
      task.checkCancelled();
      await library.validateGameFiles(game.appId);
    }, appId: game.appId);
  } on GameValidationUnavailable catch (reason) {
    if (!context.mounted) return;
    appui.showAppFeedback(context, switch (reason) {
      GameValidationUnavailable.running => texts.gameValidationExitFirst(
        game.name,
      ),
      GameValidationUnavailable.notInstalled =>
        texts.gameValidationNotInstalled(game.name),
    }, level: flapp.MessageLevel.warning);
    return;
  } catch (error) {
    if (context.mounted) appui.showAppError(context, error);
    return;
  }
  if (context.mounted) {
    appui.showAppSuccess(context, texts.gameValidationRequested(game.name));
  }
}
