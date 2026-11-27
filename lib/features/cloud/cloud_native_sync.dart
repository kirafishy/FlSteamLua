import '../../core/task_center.dart';

typedef CloudNativeRunner =
    Future<Map<String, dynamic>> Function({
      required String library,
      required String provider,
      required String accountId,
      required int appId,
      required String cloudRoot,
      TaskContext? context,
    });
