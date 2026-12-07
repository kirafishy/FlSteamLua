import 'package:flutter/foundation.dart';

import '../../core/async_setting.dart';
import '../../core/resource_coordinator.dart';
import 'steam_update_config.dart';

typedef SteamUpdateControlWriter = Future<SteamUpdateControlSettings> Function({
  bool? disableUpdateCheck,
  bool? disableForcedUpdate,
});

/// Owns independent switch intents while Steam.cfg commits share one resource.
class SteamUpdateControlController extends ChangeNotifier {
  SteamUpdateControlController({
    required ResourceScope resource,
    required Future<SteamUpdateControlSettings> Function() read,
    required SteamUpdateControlWriter save,
    ResourceCoordinator? coordinator,
  }) : _resource = resource, // ignore: prefer_initializing_formals
       // ignore: prefer_initializing_formals
       _read = read,
       // ignore: prefer_initializing_formals
       _save = save,
       _coordinator = coordinator ?? ResourceCoordinator.shared {
    disableUpdateCheck = AsyncSetting<bool?>(
      null,
      coordinator: _coordinator,
      resources: [ResourceAccess.write(_resource)],
      save: (value) async {
        final actual = await _save(disableUpdateCheck: value!);
        _acceptConfirmed(actual);
        return actual.disableUpdateCheck;
      },
    )..addListener(_emit);
    disableForcedUpdate = AsyncSetting<bool?>(
      null,
      coordinator: _coordinator,
      resources: [ResourceAccess.write(_resource)],
      save: (value) async {
        final actual = await _save(disableForcedUpdate: value!);
        _acceptConfirmed(actual);
        return actual.disableForcedUpdate;
      },
    )..addListener(_emit);
  }

  final ResourceScope _resource;
  final Future<SteamUpdateControlSettings> Function() _read;
  final SteamUpdateControlWriter _save;
  final ResourceCoordinator _coordinator;
  late final AsyncSetting<bool?> disableUpdateCheck;
  late final AsyncSetting<bool?> disableForcedUpdate;
  Future<SteamUpdateControlSettings>? _loading;
  bool _disposed = false;

  SteamUpdateControlSettings? get confirmed {
    final check = disableUpdateCheck.confirmed;
    final forced = disableForcedUpdate.confirmed;
    if (check == null || forced == null) return null;
    return SteamUpdateControlSettings(
      disableUpdateCheck: check,
      disableForcedUpdate: forced,
    );
  }

  Future<SteamUpdateControlSettings> load({bool refresh = false}) {
    if (_loading case final work?) return work;
    final current = confirmed;
    if (current != null && !refresh) return Future.value(current);
    return _loading = _coordinator
        .run([ResourceAccess.read(_resource)], () async {
          final actual = await _read();
          _acceptConfirmed(actual);
          return actual;
        })
        .whenComplete(() {
          _loading = null;
        });
  }

  Future<SteamUpdateControlSettings> replace(
    SteamUpdateControlSettings value,
  ) async {
    await Future.wait([
      if (disableUpdateCheck.value != value.disableUpdateCheck)
        disableUpdateCheck.set(value.disableUpdateCheck),
      if (disableForcedUpdate.value != value.disableForcedUpdate)
        disableForcedUpdate.set(value.disableForcedUpdate),
    ]);
    return confirmed ?? await load();
  }

  void _acceptConfirmed(SteamUpdateControlSettings value) {
    disableUpdateCheck.acceptConfirmed(value.disableUpdateCheck);
    disableForcedUpdate.acceptConfirmed(value.disableForcedUpdate);
  }

  void _emit() {
    if (!_disposed) _coordinator.publish(notifyListeners);
  }

  @override
  void dispose() {
    _disposed = true;
    disableUpdateCheck.dispose();
    disableForcedUpdate.dispose();
    super.dispose();
  }
}
