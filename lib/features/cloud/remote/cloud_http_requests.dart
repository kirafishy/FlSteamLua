import 'dart:async';

import 'package:http/http.dart' as http;

import '../../../core/task_center.dart';

/// Owns in-flight cloud HTTP requests through headers and response bodies.
class CloudHttpRequests {
  final Set<Completer<void>> _pending = {};
  bool _closed = false;

  Future<http.Response> send(
    http.Client client,
    http.Request request, {
    required Duration timeout,
    TaskContext? context,
  }) async {
    if (_closed) throw const TaskCancelled();
    context?.checkCancelled();
    final abort = Completer<void>();
    _pending.add(abort);
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.then((_) {
        if (!abort.isCompleted) abort.complete();
      });
    }
    final timer = context == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 100), (_) {
            if (context.isCancelled && !abort.isCompleted) abort.complete();
          });
    final outgoing =
        http.AbortableRequest(
            request.method,
            request.url,
            abortTrigger: abort.future,
          )
          ..headers.addAll(request.headers)
          ..bodyBytes = request.bodyBytes
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = request.persistentConnection;
    try {
      return await Future.any<http.Response>([
        client.send(outgoing).then(http.Response.fromStream),
        abort.future.then<http.Response>((_) => throw const TaskCancelled()),
      ]).timeout(timeout);
    } on http.RequestAbortedException {
      if (abort.isCompleted) {
        throw const TaskCancelled();
      }
      rethrow;
    } finally {
      timer?.cancel();
      _pending.remove(abort);
      if (!abort.isCompleted) abort.complete();
    }
  }

  void close() {
    _closed = true;
    for (final abort in _pending) {
      if (!abort.isCompleted) abort.complete();
    }
  }
}
