import '../../core/task_center.dart';
import 'goldberg_game_info_service.dart';

class GoldbergGenerationReport {
  const GoldbergGenerationReport(this.result, this.stagedCount);

  final GoldbergGameInfoResult result;
  final int stagedCount;
}

/// Keeps a generation's progress and result with its task history entry.
class GoldbergGenerationSession {
  GoldbergGenerationSession._(this.tasks);

  factory GoldbergGenerationSession.start({
    required TaskCenter tasks,
    required String title,
    required int appId,
    required Future<GoldbergGenerationReport> Function(TaskContext) generate,
  }) {
    final session = GoldbergGenerationSession._(tasks);
    session.result = tasks.run(
      title,
      (context) {
        session.task = context.task;
        return generate(context);
      },
      appId: appId,
      details: session,
    );
    return session;
  }

  final TaskCenter tasks;
  late final TaskProgress task;
  late final Future<GoldbergGenerationReport> result;
}
