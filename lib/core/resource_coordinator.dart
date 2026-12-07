import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

enum OperationPhase { idle, waiting, running, succeeded, failed }

/// A hierarchy of business resources. Application scope contains every resource.
@immutable
class ResourceScope {
  ResourceScope._(Iterable<String> parts) : _parts = List.unmodifiable(parts);

  factory ResourceScope.application() => ResourceScope._(const []);

  factory ResourceScope.file(String path) {
    final normalized = p.normalize(p.absolute(path));
    return ResourceScope._([
      'file',
      ...p.split(Platform.isWindows ? normalized.toLowerCase() : normalized),
    ]);
  }

  factory ResourceScope.named(String domain, Iterable<String> segments) =>
      ResourceScope._([domain, ...segments]);

  final List<String> _parts;

  bool contains(ResourceScope other) {
    if (_parts.length > other._parts.length) return false;
    for (var index = 0; index < _parts.length; index++) {
      if (_parts[index] != other._parts[index]) return false;
    }
    return true;
  }

  bool overlaps(ResourceScope other) => contains(other) || other.contains(this);

  @override
  bool operator ==(Object other) =>
      other is ResourceScope && listEquals(_parts, other._parts);

  @override
  int get hashCode => Object.hashAll(_parts);
}

@immutable
class ResourceAccess {
  const ResourceAccess.read(this.scope) : writes = false;
  const ResourceAccess.write(this.scope) : writes = true;

  final ResourceScope scope;
  final bool writes;

  bool conflicts(ResourceAccess other) =>
      (writes || other.writes) && scope.overlaps(other.scope);

  bool covers(ResourceAccess other) =>
      (writes || !other.writes) && scope.contains(other.scope);
}

class _ResourceWork {
  _ResourceWork(this.resources, this.start);

  final List<ResourceAccess> resources;
  final VoidCallback start;
  bool active = false;
}

/// Queues conflicting commits while allowing independent resources to run.
class ResourceCoordinator extends ChangeNotifier {
  static final shared = ResourceCoordinator();

  final _zoneKey = Object();
  final _waiting = <_ResourceWork>[];
  final _running = <_ResourceWork>[];
  Completer<void>? _idle;

  bool isBusy(ResourceScope scope) => [
    ..._running,
    ..._waiting,
  ].any((work) => work.resources.any((access) => access.scope.overlaps(scope)));

  bool hasPending(ResourceScope scope) => isBusy(scope);

  Future<void> get idle => _idle?.future ?? Future.value();

  /// Notifications start new business work, outside the current operation.
  void publish(VoidCallback notification) =>
      runZoned(notification, zoneValues: {_zoneKey: const <_ResourceWork>[]});

  @override
  void notifyListeners() => publish(super.notifyListeners);

  Future<T> run<T>(
    Iterable<ResourceAccess> resources,
    Future<T> Function() action,
  ) {
    final requested = resources.toList(growable: false);
    final held = Zone.current[_zoneKey] as List<_ResourceWork>? ?? const [];
    if (requested.every(
      (access) => held.any(
        (work) =>
            work.active && work.resources.any((claim) => claim.covers(access)),
      ),
    )) {
      return Future.sync(action);
    }
    if (held.any((work) => work.active)) {
      return Future.error(
        StateError('Declare all resources before entering an operation'),
      );
    }
    final result = Completer<T>();
    late final _ResourceWork work;
    work = _ResourceWork(
      requested,
      Zone.current.bindCallback(() {
        runZoned(
          () async {
            try {
              result.complete(await action());
            } catch (error, stack) {
              result.completeError(error, stack);
            } finally {
              work.active = false;
              _running.remove(work);
              _dispatch();
            }
          },
          zoneValues: {
            _zoneKey: [...held, work],
          },
        );
      }),
    );
    if (_idle == null || _idle!.isCompleted) _idle = Completer<void>();
    _waiting.add(work);
    _dispatch();
    return result.future;
  }

  bool _conflicts(_ResourceWork left, _ResourceWork right) =>
      left.resources.any((claim) => right.resources.any(claim.conflicts));

  void _dispatch() {
    final blocked = <_ResourceWork>[];
    final ready = <_ResourceWork>[];
    for (final work in _waiting) {
      if (_running.any((active) => _conflicts(work, active)) ||
          blocked.any((earlier) => _conflicts(work, earlier))) {
        blocked.add(work);
      } else {
        work.active = true;
        _running.add(work);
        ready.add(work);
      }
    }
    _waiting.removeWhere(ready.contains);
    notifyListeners();
    for (final work in ready) {
      work.start();
    }
    if (_waiting.isEmpty && _running.isEmpty) {
      if (!(_idle?.isCompleted ?? true)) _idle!.complete();
    }
  }
}
