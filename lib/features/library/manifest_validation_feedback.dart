// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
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
      ui.showAppSuccess(context, texts.luaValidationRequested(gameName));
    case LuaValidationStatus.skippedRunning:
      ui.showAppFeedback(
        context,
        texts.luaValidationSkippedRunning(gameName),
        level: ui.MessageLevel.warning,
      );
    case LuaValidationStatus.skippedKernelUnavailable:
      ui.showAppFeedback(
        context,
        texts.luaValidationSkippedKernelUnavailable(gameName),
        level: ui.MessageLevel.warning,
      );
    case LuaValidationStatus.failed:
      final error = outcome.error;
      final navigator = Navigator.of(context, rootNavigator: true);
      ui.showAppFeedback(
        context,
        texts.luaValidationFailed(gameName),
        level: ui.MessageLevel.warning,
        actionState: error == null
            ? null
            : ui.MessageActionState(
                actionText: texts.details,
                action: () => ui.AppDialogs.alert(
                  navigator.context,
                  title: texts.validateGameFiles,
                  message: '$error',
                ),
              ),
      );
  }
  return true;
}
