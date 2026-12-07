import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/download_manager.dart';
import '../../core/settings_store.dart';
import 'network_preferences.dart';

typedef CachedCover = ({String url, File file});

class CoverCache {
  CoverCache(this.settings, {http.Client? client})
    : _client = client ?? NetworkHttpClient(settings: settings),
      _ownsClient = client == null;

  static final Map<String, Future<File>> _pending = {};

  final SettingsStore settings;
  final http.Client _client;
  late final DownloadManager _downloads = DownloadManager(_client);
  final bool _ownsClient;

  Future<CachedCover?> first(Iterable<String> urls) async {
    Object? failure;
    for (final url in urls) {
      try {
        final file = await fileFor(url);
        return (url: url, file: file);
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
    final file = File(path);
    if (await file.exists() && await file.length() > 0) {
      return file;
    }
    final active = _pending[path];
    if (active != null) return active;
    late final Future<File> request;
    request = _download(uri, file).whenComplete(() {
      if (identical(_pending[path], request)) _pending.remove(path);
    });
    _pending[path] = request;
    return request;
  }

  Future<File> _download(Uri uri, File target) async {
    return _downloads.file(
      uri,
      target,
      requestTimeout: const Duration(seconds: 20),
      maxBytes: 20 * 1024 * 1024,
      label: 'Downloading cover',
      verify: (file) async =>
          NetworkPreferences.isImage(await file.readAsBytes()),
    );
  }

  @visibleForTesting
  static void clearMemoryForTest() {
    _pending.clear();
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
