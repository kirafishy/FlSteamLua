import 'package:flutter/foundation.dart';

import 'content_source_browser_auth.dart';

export 'content_source_browser_auth.dart'
    show
        ContentSourceBrowserVerification,
        ContentSourceBrowserAuthException,
        ContentSourceBrowserAuthFailure;

class ContentSourceVerification {
  const ContentSourceVerification({
    required this.link,
    this.publishedAt,
    this.description = '',
    this.browser,
    this.inputType = 'code',
  });

  final Uri link;
  final DateTime? publishedAt;
  final String description;
  final ContentSourceBrowserVerification? browser;
  final String inputType;
}

/// Interactive authorization exposed by a content source to its settings form.
abstract class ContentSourceAuthorization extends ChangeNotifier {
  bool get authorized;
  DateTime? get expiresAt;
  Future<ContentSourceVerification> fetchVerification();
  Future<void> authorize(String code);
  Future<void> authorizeInBrowser(
    ContentSourceVerification verification, {
    required Future<bool> Function(Uri) openBrowser,
    required Future<void> cancelled,
  }) => throw UnsupportedError('Browser authorization is not supported');
  Future<void> signOut();
}
