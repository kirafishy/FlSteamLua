enum LogSource { application, kernel, cloud }

enum LogLevel { trace, debug, info, warning, error, unknown }

class LogEntry {
  const LogEntry({
    required this.id,
    required this.source,
    required this.time,
    required this.level,
    required this.module,
    required this.message,
    required this.filePath,
    this.line = 0,
  });

  final String id;
  final LogSource source;
  // Cloud plugin lines contain only a clock time; never invent a calendar date.
  final String time;
  final LogLevel level;
  final String module;
  final String message;
  final String filePath;
  final int line;

  String get text =>
      '$time [${source.name}] [${level.name}] [$module] $message';
}
