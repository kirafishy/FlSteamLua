import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/resource_coordinator.dart';
import '../kernel/kernel_config.dart';
import '../kernel/kernel_models.dart';

class _FamilyChange {
  _FamilyChange(this.key, this.apply);

  final Object key;
  final KernelFamilyShareSettings Function(KernelFamilyShareSettings) apply;
  final result = Completer<void>();
  OperationPhase phase = OperationPhase.waiting;
}

/// Owns the requested and persisted family configuration for one kernel root.
class FamilySharingController extends ChangeNotifier {
  FamilySharingController({
    required String root,
    required Future<KernelFamilyShareSettings> Function() read,
    required Future<void> Function(KernelFamilyShareSettings) save,
    ResourceCoordinator? coordinator,
  }) : _read = read, // ignore: prefer_initializing_formals
       // ignore: prefer_initializing_formals
       _save = save,
       _resource = ResourceScope.file(KernelConfig(root).file.path),
       _coordinator = coordinator ?? ResourceCoordinator.shared;

  static const enabledKey = 'enabled';
  static const _replaceKey = 'configuration';
  final Future<KernelFamilyShareSettings> Function() _read;
  final Future<void> Function(KernelFamilyShareSettings) _save;
  final ResourceScope _resource;
  final ResourceCoordinator _coordinator;
  final _pending = <_FamilyChange>[];
  final _phases = <Object, OperationPhase>{};
  final _errors = <Object, Object>{};
  KernelFamilyShareSettings? _confirmed;
  Future<void>? _loading;
  bool _draining = false;
  bool _disposed = false;
  Object? loadError;

  KernelFamilyShareSettings? get confirmed => _confirmed;
  KernelFamilyShareSettings? get value {
    final confirmed = _confirmed;
    if (confirmed == null) return null;
    var value = confirmed;
    for (final change in _pending) {
      value = change.apply(value);
    }
    return value;
  }

  bool get isLoading => _loading != null;
  bool get isSaving => _pending.isNotEmpty;
  bool isPending(Object key) => _pending.any((change) => change.key == key);
  OperationPhase phaseFor(Object key) =>
      _pending.where((change) => change.key == key).lastOrNull?.phase ??
      _phases[key] ??
      OperationPhase.idle;
  Object? errorFor(Object key) => _errors[key];

  Future<void> load({bool refresh = false}) {
    if (_loading case final work?) return work;
    if (_confirmed != null && !refresh) return Future.value();
    loadError = null;
    final work = _coordinator.run([
      ResourceAccess.read(_resource),
    ], () async => _confirmed = await _read());
    final completed = work
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            loadError = error;
            Error.throwWithStackTrace(error, stack);
          },
        )
        .whenComplete(() {
          _loading = null;
          _emit();
        });
    _loading = completed;
    _emit();
    return completed;
  }

  Future<void> setEnabled(bool enabled) =>
      _submit(enabledKey, (value) => value.copyWith(enabled: enabled));

  Future<void> setIncluded(int appId, bool included) => _submit(
    appId,
    (value) => value.copyWith(
      appIds: included
          ? {...value.appIds, appId}.toList()
          : value.appIds.where((id) => id != appId).toList(),
    ),
  );

  Future<void> replace(KernelFamilyShareSettings value) => _submit(
    _replaceKey,
    (_) => value.copyWith(appIds: value.appIds.toSet().toList()),
  );

  Future<void> _submit(
    Object key,
    KernelFamilyShareSettings Function(KernelFamilyShareSettings) apply,
  ) {
    final change = _FamilyChange(key, apply);
    _pending.add(change);
    _errors.remove(key);
    _emit();
    if (!_draining) unawaited(_drain());
    return change.result.future;
  }

  Future<void> _drain() async {
    _draining = true;
    while (_pending.isNotEmpty) {
      final change = _pending.first;
      try {
        await _coordinator.run([ResourceAccess.write(_resource)], () async {
          change.phase = OperationPhase.running;
          _emit();
          final current = await _read();
          _confirmed = current;
          final requested = change.apply(current);
          await _save(requested);
          _confirmed = requested;
        });
        _phases[change.key] = OperationPhase.succeeded;
        _errors.remove(change.key);
        _pending.remove(change);
        _emit();
        change.result.complete();
      } catch (error, stack) {
        _phases[change.key] = OperationPhase.failed;
        _errors[change.key] = error;
        _pending.remove(change);
        _emit();
        change.result.completeError(error, stack);
      }
    }
    _draining = false;
  }

  Future<void> flush() async {
    while (_pending.isNotEmpty) {
      try {
        await _pending.last.result.future;
      } catch (_) {
        // Individual callers retain the original failure.
      }
    }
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
