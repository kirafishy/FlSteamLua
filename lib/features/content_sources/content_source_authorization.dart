import 'package:flutter/foundation.dart';

class ContentSourceVerification {
  const ContentSourceVerification({
    required this.link,
    this.publishedAt,
    this.description = '',
  });

  final Uri link;
  final DateTime? publishedAt;
  final String description;
}

/// Interactive authorization exposed by a content source to its settings form.
abstract class ContentSourceAuthorization extends ChangeNotifier {
  bool get authorized;
  DateTime? get expiresAt;
  Future<ContentSourceVerification> fetchVerification();
  Future<void> authorize(String code);
  Future<void> signOut();
}
