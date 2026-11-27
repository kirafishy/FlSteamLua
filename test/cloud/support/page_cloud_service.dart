import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';

/// Tracks passive page entry, which can read local state without loading a
/// remote inventory or showing the inventory loading indicator.
class PageCloudService extends CloudService {
  PageCloudService({
    required super.paths,
    required super.settings,
    super.configDirectory,
    super.credentialCodec,
    super.processReader,
    super.remoteStore,
  });

  bool pageLoading = false;

  @override
  Future<void> refreshIfNeeded({int? appId, TaskContext? context}) async {
    pageLoading = true;
    try {
      await super.refreshIfNeeded(appId: appId, context: context);
    } finally {
      pageLoading = false;
    }
  }
}
