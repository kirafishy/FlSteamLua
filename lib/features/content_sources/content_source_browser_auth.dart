import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/task_center.dart';

enum ContentSourceBrowserAuthFailure { portUnavailable, openFailed, timedOut }

class ContentSourceBrowserAuthException implements Exception {
  const ContentSourceBrowserAuthException(this.failure, {this.port});
  final ContentSourceBrowserAuthFailure failure;
  final int? port;

  @override
  String toString() =>
      'Browser authorization ${failure.name}${port == null ? '' : ' ($port)'}';
}

class ContentSourceBrowserVerification {
  const ContentSourceBrowserVerification({
    required this.port,
    required this.origin,
    required this.callbackPath,
    required this.probes,
  });

  final int port;
  final String origin;
  final String callbackPath;
  final Map<String, Object?> probes;

  factory ContentSourceBrowserVerification.fromJson(Object? value) {
    if (value is! Map ||
        value['port'] is! int ||
        value['origin'] is! String ||
        value['callbackPath'] is! String ||
        value['probes'] is! Map) {
      throw const FormatException(
        'Invalid browser authorization configuration',
      );
    }
    final port = value['port'] as int;
    final origin = value['origin'] as String;
    final uri = Uri.tryParse(origin);
    final path = value['callbackPath'] as String;
    final probes = value['probes'] as Map;
    if (port < 1 ||
        port > 65535 ||
        uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        origin != uri.origin ||
        !_isPath(path) ||
        probes.keys.any(
          (key) => key is! String || !_isPath(key) || key == path,
        )) {
      throw const FormatException(
        'Invalid browser authorization configuration',
      );
    }
    if (utf8.encode(jsonEncode(probes)).length > 64 * 1024) {
      throw const FormatException('Browser authorization probes are too large');
    }
    return ContentSourceBrowserVerification(
      port: port,
      origin: origin,
      callbackPath: path,
      probes: Map<String, Object?>.unmodifiable(probes),
    );
  }

  static bool _isPath(String value) =>
      value.startsWith('/') &&
      !value.startsWith('//') &&
      !value.contains('?') &&
      !value.contains('#') &&
      !value.contains('\\') &&
      !RegExp(r'\s').hasMatch(value);
}

/// Receives one browser callback. Source-specific credential checks stay in JS.
class ContentSourceBrowserAuth {
  const ContentSourceBrowserAuth({this.timeout = const Duration(minutes: 3)});

  static const maxCallbackBytes = 64 * 1024;
  final Duration timeout;

  Future<Map<String, dynamic>> authorize({
    required Uri link,
    required ContentSourceBrowserVerification configuration,
    required Future<bool> Function(Uri) openBrowser,
    required Future<void> cancelled,
  }) async {
    if (link.scheme != 'https' ||
        link.origin != configuration.origin ||
        link.userInfo.isNotEmpty) {
      throw const FormatException(
        'Authorization link does not match its browser origin',
      );
    }
    var stopped = false;
    final cancelSignal = cancelled.then((_) => stopped = true);
    final deadline = Completer<void>();
    final timer = Timer(timeout, deadline.complete);
    Future<T> wait<T>(Future<T> future) async {
      final result = await Future.any<T>([
        future,
        cancelSignal.then<T>((_) => throw const TaskCancelled()),
        deadline.future.then<T>(
          (_) => throw const ContentSourceBrowserAuthException(
            ContentSourceBrowserAuthFailure.timedOut,
          ),
        ),
      ]);
      if (stopped) throw const TaskCancelled();
      return result;
    }

    HttpServer? server;
    StreamSubscription<HttpRequest>? subscription;
    final received = Completer<Map<String, dynamic>>();
    // A callback can arrive while launching the external browser.
    final result = received.future;
    try {
      await Future<void>.value();
      if (stopped) throw const TaskCancelled();
      try {
        server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          configuration.port,
        );
      } on SocketException {
        throw ContentSourceBrowserAuthException(
          ContentSourceBrowserAuthFailure.portUnavailable,
          port: configuration.port,
        );
      }
      if (stopped) throw const TaskCancelled();
      subscription = server.listen((request) {
        unawaited(_handle(request, configuration, received));
      });
      final opened = Future<bool>.sync(() => openBrowser(link)).onError((_, _) {
        throw const ContentSourceBrowserAuthException(
          ContentSourceBrowserAuthFailure.openFailed,
        );
      });
      if (!await wait(opened)) {
        throw const ContentSourceBrowserAuthException(
          ContentSourceBrowserAuthFailure.openFailed,
        );
      }
      return await wait(result);
    } finally {
      timer.cancel();
      await server?.close(force: true);
      await subscription?.cancel();
    }
  }

  Future<void> _handle(
    HttpRequest request,
    ContentSourceBrowserVerification configuration,
    Completer<Map<String, dynamic>> received,
  ) async {
    try {
      if (request.headers.value('Origin') != configuration.origin) {
        await _reply(request, HttpStatus.forbidden, {'ok': false});
        return;
      }
      request.response.headers
        ..set('Access-Control-Allow-Origin', configuration.origin)
        ..set('Vary', 'Origin')
        ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        ..set('Access-Control-Allow-Headers', 'content-type')
        ..set('Access-Control-Allow-Private-Network', 'true');
      final path = request.uri.path;
      final callback = path == configuration.callbackPath;
      if ((!callback && !configuration.probes.containsKey(path)) ||
          request.uri.hasQuery) {
        await _reply(request, HttpStatus.notFound, {'ok': false});
        return;
      }
      if (request.method == 'OPTIONS') {
        await _reply(request, HttpStatus.noContent, null);
        return;
      }
      if (request.method == 'GET' && !callback) {
        await _reply(request, HttpStatus.ok, configuration.probes[path]);
        return;
      }
      if (request.method != 'POST' || !callback) {
        await _reply(request, HttpStatus.methodNotAllowed, {'ok': false});
        return;
      }
      if (received.isCompleted) {
        await _reply(request, HttpStatus.conflict, {'ok': false});
        return;
      }
      if (request.headers.contentType?.mimeType != 'application/json') {
        await _reply(request, HttpStatus.unsupportedMediaType, {'ok': false});
        return;
      }
      if (request.contentLength > maxCallbackBytes) {
        await _reply(request, HttpStatus.requestEntityTooLarge, {'ok': false});
        return;
      }
      final bytes = <int>[];
      await for (final chunk in request) {
        if (bytes.length + chunk.length > maxCallbackBytes) {
          await _reply(request, HttpStatus.requestEntityTooLarge, {
            'ok': false,
          });
          return;
        }
        bytes.addAll(chunk);
      }
      final body = jsonDecode(utf8.decode(bytes));
      if (body is! Map<String, dynamic>) {
        await _reply(request, HttpStatus.badRequest, {'ok': false});
        return;
      }
      await _reply(request, HttpStatus.ok, {'ok': true});
      if (!received.isCompleted) received.complete(body);
    } on FormatException {
      await _reply(request, HttpStatus.badRequest, {'ok': false});
    } on HttpException {
      // A cancelled authorization closes active browser requests.
    } on SocketException {
      // The browser can leave while a callback response is being sent.
    }
  }

  Future<void> _reply(HttpRequest request, int status, Object? body) async {
    request.response.statusCode = status;
    if (body != null) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
    }
    await request.response.close();
  }
}
