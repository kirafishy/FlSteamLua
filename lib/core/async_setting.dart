import 'package:flutter/foundation.dart';

import 'resource_coordinator.dart';

typedef PreparedSettingWrite<T> = ({
  Iterable<ResourceAccess> resources,
  Future<T> Function() commit,
});

class _SettingWrite<T> {
  _SettingWrite(this.target, this.resources, this.commit);
  final T target;
  final List<ResourceAccess> resources;
  final Future<T> Function() commit;
  OperationPhase phase = OperationPhase.waiting;
}

/// Keeps user intent separate from confirmed storage while commits are queued.
class AsyncSetting<T> extends ChangeNotifier {
  AsyncSetting(
    T confirmed, {
    required Future<T> Function(T value) save,
    Iterable<ResourceAccess> resources = const [],
    ResourceCoordinator? coordinator,
  }) : _confirmed = confirmed,
       _prepare = ((value) => (
         resources: List.unmodifiable(resources),
         commit: () => save(value),
       )),
       _coordinator = coordinator ?? ResourceCoordinator.shared;

  AsyncSetting.prepared(
    T confirmed, {
    required PreparedSettingWrite<T> Function(T value) prepare,
    ResourceCoordinator? coordinator,
  }) : _confirmed = confirmed,
       // Keep the preparation callback private behind its public argument.
       // ignore: prefer_initializing_formals
       _prepare = prepare,
       _coordinator = coordinator ?? ResourceCoordinator.shared;

  final PreparedSettingWrite<T> Function(T value) _prepare;
  final ResourceCoordinator _coordinator;
  final _writes = <_SettingWrite<T>>[];
  T _confirmed;
  OperationPhase _phase = OperationPhase.idle;
  Object? _error;
  StackTrace? _errorStack;
  bool _disposed = false;

  T get confirmed => _confirmed;
  T get target => _writes.lastOrNull?.target ?? _confirmed;
  T get value => target;
  bool get isPending => _writes.isNotEmpty;
  OperationPhase get phase => _writes.lastOrNull?.phase ?? _phase;
  Object? get error => _error;
  StackTrace? get errorStack => _errorStack;

  Future<T> set(T value) {
    final prepared = _prepare(value);
    final write = _SettingWrite(
      value,
      List<ResourceAccess>.unmodifiable(prepared.resources),
      prepared.commit,
    );
    _writes.add(write);
    _error = null;
    _errorStack = null;
    final completion = _commit(write);
    _emit();
    return completion;
  }

  Future<T> _commit(_SettingWrite<T> write) async {
    try {
      final saved = await _coordinator.run(write.resources, () async {
        write.phase = OperationPhase.running;
        _emit();
        return write.commit();
      });
      _confirmed = saved;
      _phase = OperationPhase.succeeded;
      _error = null;
      _errorStack = null;
      return saved;
    } catch (error, stack) {
      _phase = OperationPhase.failed;
      _error = error;
      _errorStack = stack;
      rethrow;
    } finally {
      _writes.remove(write);
      _emit();
    }
  }

  void acceptConfirmed(T value) {
    if (_confirmed == value) return;
    _confirmed = value;
    _emit();
  }

  void _emit() {
    if (!_disposed) _coordinator.publish(notifyListeners);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
