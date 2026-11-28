part of 'manifest_source_service.dart';

class _ScriptSourceAuthorization extends ContentSourceAuthorization {
  _ScriptSourceAuthorization(this.service, this.sourceId);

  final ManifestSourceService service;
  final String sourceId;
  bool _authorized = false;
  DateTime? _expiresAt;
  Timer? _expiry;
  bool _disposed = false;

  @override
  bool get authorized =>
      _authorized &&
      (_expiresAt == null || _expiresAt!.isAfter(DateTime.now()));

  @override
  DateTime? get expiresAt => _expiresAt;

  Future<Map<String, dynamic>> _call(
    String function,
    Map<String, Object?> input,
  ) async {
    final source = service._source(sourceId);
    final values = service.configFor(sourceId).values;
    final output = await service._invoke(
      source,
      function,
      service._parameters(source, values),
      values,
      [],
      null,
      input: input,
    );
    if (output is! Map<String, dynamic>) {
      throw const ManifestSourceException(
        'invalid_response',
        'Invalid source authorization response',
      );
    }
    if (output['error'] != null) {
      final message = service._redactSession(
        '${output['error']}',
        service._sessions[sourceId],
      );
      throw ManifestSourceException(
        output['errorKind'] as String? ?? 'invalid_response',
        message,
        statusCode: (output['statusCode'] as num?)?.toInt(),
      );
    }
    return output;
  }

  void _update(Map<String, dynamic> output) {
    final expiry = output['expiresAt'];
    if (output['authorized'] is! bool ||
        (expiry != null &&
            (expiry is! String || DateTime.tryParse(expiry) == null))) {
      throw const ManifestSourceException(
        'invalid_response',
        'Invalid source authorization status',
      );
    }
    _authorized = output['authorized'] as bool;
    _expiresAt = expiry == null ? null : DateTime.parse(expiry as String);
    _expiry?.cancel();
    final remaining = _expiresAt?.difference(DateTime.now());
    if (_authorized && remaining != null && remaining > Duration.zero) {
      _expiry = Timer(remaining, () {
        _authorized = false;
        notifyListeners();
        service.notifyListeners();
      });
    }
    if (!_disposed) {
      notifyListeners();
      service.notifyListeners();
    }
  }

  Future<void> refresh() async {
    final output = await _call('authorization', {'refresh': false});
    if (!_disposed) _update(output);
  }

  @override
  Future<ContentSourceVerification> fetchVerification() async {
    final output = await _call('authorization', {'refresh': true});
    final value = output['link'];
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        !uri.hasAuthority ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty) {
      throw const ManifestSourceException(
        'invalid_response',
        'Invalid source verification link',
      );
    }
    if (!_disposed) _update(output);
    return ContentSourceVerification(
      link: uri,
      publishedAt: output['publishedAt'] is String
          ? DateTime.tryParse(output['publishedAt'] as String)
          : null,
      description: output['description'] as String? ?? '',
    );
  }

  @override
  Future<void> authorize(String code) async {
    final output = await _call('authorize', {'code': code});
    if (!_disposed) _update(output);
    if (!authorized) {
      throw const ManifestSourceException(
        'invalid_key',
        'Source authorization was not accepted',
      );
    }
  }

  @override
  Future<void> signOut() async {
    await service._saveSession(sourceId, null);
    _update({'authorized': false});
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    super.dispose();
  }
}
