import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_worker.dart';
import 'package:fl_steam_lua/features/cloud/remote/native_provider_store.dart';

/// Read-only native provider fixture for the storage browser UI.
class NativeInventoryWorker extends CloudWorker {
  NativeInventoryWorker(this.readInventory);

  final Future<Cloud760Inventory> Function() readInventory;

  @override
  Future<CloudProviderCapabilities> providerInfo(
    String library,
    String provider,
  ) async => CloudProviderCapabilities(
    provider: provider,
    layout: 'files',
    requiresSteamSession: true,
  );

  @override
  Future<Map<String, dynamic>> providerFiles({
    required String library,
    required String provider,
    required String initPath,
    required Map<String, dynamic> request,
    required bool requiresSteamSession,
    TaskContext? context,
  }) async {
    context?.checkCancelled();
    final inventory = await readInventory();
    final path = request['path'] as String;
    if (path.isNotEmpty && path.split('/').first != inventory.accountId) {
      throw StateError('Steam account changed');
    }
    if (request['operation'] != 'list') {
      throw UnsupportedError('This fixture exposes read-only inventory');
    }
    return {
      'success': true,
      'provider': provider,
      'layout': 'files',
      'requires_steam_session': true,
      'complete': true,
      'identity': inventory.accountId,
      'entries':
          [
                for (final file in inventory.files)
                  if (file.gameAppId != null)
                    {
                      'path':
                          '${inventory.accountId}/${file.name.substring(3)}',
                      'size': file.size,
                      'modified_time': file.timestamp,
                    },
              ]
              .where(
                (entry) =>
                    path.isEmpty ||
                    (entry['path'] as String).startsWith('$path/'),
              )
              .toList(),
    };
  }
}
