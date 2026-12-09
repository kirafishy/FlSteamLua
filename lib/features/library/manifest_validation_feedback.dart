import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;
import 'package:flutter/widgets.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'library_service.dart';

bool showLuaValidationFeedback(
  BuildContext context,
  LuaValidationResult outcome, {
  required String gameName,
}) {
  final texts = context.l10n;
  switch (outcome.status) {
    case LuaValidationStatus.notNeeded:
      return false;
    case LuaValidationStatus.requested:
      appui.showAppSuccess(context, texts.luaValidationRequested(gameName));
    case LuaValidationStatus.skippedRunning:
      appui.showAppFeedback(
        context,
        texts.luaValidationSkippedRunning(gameName),
        level: flapp.MessageLevel.warning,
      );
    case LuaValidationStatus.skippedKernelUnavailable:
      appui.showAppFeedback(
        context,
        texts.luaValidationSkippedKernelUnavailable(gameName),
        level: flapp.MessageLevel.warning,
      );
    case LuaValidationStatus.failed:
      final error = outcome.error;
      final navigator = Navigator.of(context, rootNavigator: true);
      appui.showAppFeedback(
        context,
        texts.luaValidationFailed(gameName),
        level: flapp.MessageLevel.warning,
        actionState: error == null
            ? null
            : flapp.MessageActionState(
                actionText: texts.details,
                action: () => appui.AppDialogs.alert(
                  navigator.context,
                  title: texts.validateGameFiles,
                  message: '$error',
                ),
              ),
      );
  }
  return true;
}
