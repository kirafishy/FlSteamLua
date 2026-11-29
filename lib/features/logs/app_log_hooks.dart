import 'package:flutter/foundation.dart';

import 'app_log_service.dart';
import 'log_entry.dart';

// Installed once by the executable; services and widget tests keep their own handlers.
void installAppLogHooks(AppLogService log) {
  final previousFlutter = FlutterError.onError;
  final previousPlatform = PlatformDispatcher.instance.onError;
  final previousPrint = debugPrint;
  var reportingFlutter = false;
  FlutterError.onError = (details) {
    log.record(
      LogLevel.error,
      'flutter',
      '${details.exception}',
      stack: details.stack,
    );
    reportingFlutter = true;
    try {
      previousFlutter?.call(details);
    } finally {
      reportingFlutter = false;
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.record(LogLevel.error, 'runtime', '$error', stack: stack);
    return previousPlatform?.call(error, stack) ?? false;
  };
  debugPrint = (String? message, {int? wrapWidth}) {
    if (!reportingFlutter && message != null) {
      log.record(LogLevel.debug, 'debug', message);
    }
    previousPrint(message, wrapWidth: wrapWidth);
  };
}
