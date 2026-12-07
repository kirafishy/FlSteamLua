// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'library_service.dart';

Future<void> requestGameFileValidation(
  BuildContext context, {
  required GameEntry game,
  required LibraryService library,
  required TaskCenter tasks,
}) async {
  final texts = context.l10n;
  if (game.isRunning) {
    ui.showAppFeedback(
      context,
      texts.gameValidationExitFirst(game.name),
      level: ui.MessageLevel.warning,
    );
    return;
  }
  final confirmed = await ui.AppDialogs.confirm(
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
    ui.showAppFeedback(context, switch (reason) {
      GameValidationUnavailable.running => texts.gameValidationExitFirst(
        game.name,
      ),
      GameValidationUnavailable.notInstalled =>
        texts.gameValidationNotInstalled(game.name),
    }, level: ui.MessageLevel.warning);
    return;
  } catch (error) {
    if (context.mounted) ui.showAppError(context, error);
    return;
  }
  if (context.mounted) {
    ui.showAppSuccess(context, texts.gameValidationRequested(game.name));
  }
}
