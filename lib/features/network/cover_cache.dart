import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/settings_store.dart';
import 'network_preferences.dart';

typedef CachedCover = ({String url, Uint8List bytes});

class CoverCache {
  CoverCache(this.settings, {http.Client? client})
    : _client = client ?? NetworkHttpClient(settings: settings),
      _ownsClient = client == null;

  static final Map<String, File> _memory = {};
  static final Map<String, Future<File>> _pending = {};

  final SettingsStore settings;
  final http.Client _client;
  final bool _ownsClient;

  Future<CachedCover?> first(Iterable<String> urls) async {
    Object? failure;
    for (final url in urls) {
      try {
        final file = await fileFor(url);
        return (url: url, bytes: await file.readAsBytes());
      } on Object catch (error) {
        failure = error;
      }
    }
    if (failure != null) throw failure;
    return null;
  }

  Future<File> fileFor(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Invalid cover URL');
    }
    final digest = sha256.convert(utf8.encode(uri.toString())).toString();
    final path = settings.paths.file('cache/covers/network-$digest.img');
    final remembered = _memory[path];
    if (remembered != null && await remembered.exists()) {
      if (await remembered.length() > 0) return remembered;
      _memory.remove(path);
    }
    final file = File(path);
    if (await file.exists() && await file.length() > 0) {
      _memory[path] = file;
      return file;
    }
    final active = _pending[path];
    if (active != null) return active;
    late final Future<File> request;
    request = _download(uri, file).whenComplete(() {
      if (identical(_pending[path], request)) _pending.remove(path);
    });
    _pending[path] = request;
    final result = await request;
    _memory[path] = result;
    return result;
  }

  Future<File> _download(Uri uri, File target) async {
    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 20));
    final bytes = response.bodyBytes;
    if (response.statusCode != 200 ||
        bytes.isEmpty ||
        bytes.length > 20 * 1024 * 1024 ||
        !NetworkPreferences.isImage(bytes)) {
      throw HttpException('Cover HTTP ${response.statusCode}', uri: uri);
    }
    await target.parent.create(recursive: true);
    final temp = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temp.writeAsBytes(bytes, flush: true);
    try {
      if (await target.exists()) {
        await temp.delete();
        return target;
      }
      await temp.rename(target.path);
    } on FileSystemException {
      if (await target.exists()) {
        if (await temp.exists()) await temp.delete();
        return target;
      }
      rethrow;
    }
    return target;
  }

  @visibleForTesting
  static void clearMemoryForTest() {
    _memory.clear();
    _pending.clear();
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
