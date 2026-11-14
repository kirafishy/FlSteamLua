enum RepositoryHost { gitee, github }

/// A repository entered by the user or loaded from persisted settings.
/// Bare owner/repository names refer to GitHub; Gitee keeps its full URL.
class ReleaseRepository {
  const ReleaseRepository({required this.host, required this.slug});

  factory ReleaseRepository.parse(String value) {
    final text = value.trim();
    final uri = Uri.tryParse(text);
    var host = RepositoryHost.github;
    late List<String> parts;
    if (uri != null && uri.hasScheme) {
      if (uri.scheme != 'https' ||
          !{'github.com', 'gitee.com'}.contains(uri.host) ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.port != 443) {
        throw const FormatException(
          'Expected a GitHub or Gitee repository URL',
        );
      }
      host = uri.host == 'gitee.com'
          ? RepositoryHost.gitee
          : RepositoryHost.github;
      parts = uri.pathSegments.toList();
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
    } else {
      parts = text.split('/');
    }
    if (parts.length != 2) {
      throw const FormatException('Repository must be owner/repository');
    }
    parts[1] = parts[1].replaceFirst(
      RegExp(r'\.git$', caseSensitive: false),
      '',
    );
    final valid = RegExp(r'^[A-Za-z0-9_.-]+$');
    if (parts.any(
      (part) => !valid.hasMatch(part) || part == '.' || part == '..',
    )) {
      throw const FormatException('Invalid repository name');
    }
    return ReleaseRepository(host: host, slug: parts.join('/'));
  }

  static ReleaseRepository? tryParse(String value) {
    try {
      return ReleaseRepository.parse(value);
    } on FormatException {
      return null;
    }
  }

  final RepositoryHost host;
  final String slug;

  String get domain =>
      host == RepositoryHost.gitee ? 'gitee.com' : 'github.com';
  Uri get webUrl => Uri.https(domain, '/$slug');
  String get value => host == RepositoryHost.gitee ? webUrl.toString() : slug;
  Map<String, String> get headers => {
    'User-Agent': 'FlSteamLua',
    'Accept': host == RepositoryHost.github
        ? 'application/vnd.github+json'
        : 'application/json',
  };

  Uri api([String suffix = '', Map<String, String>? query]) => Uri.https(
    host == RepositoryHost.gitee ? 'gitee.com' : 'api.github.com',
    '${host == RepositoryHost.gitee ? '/api/v5' : ''}/repos/$slug$suffix',
    query,
  );

  Uri releases({int page = 1}) => api('/releases', {
    'per_page': '30',
    if (page > 1) 'page': '$page',
    if (host == RepositoryHost.gitee) 'direction': 'desc',
  });

  Uri releasePage(String tag) => Uri(
    scheme: 'https',
    host: domain,
    pathSegments: [...slug.split('/'), 'releases', 'tag', tag],
  );

  String get rawBase => host == RepositoryHost.gitee
      ? '$webUrl/raw'
      : 'https://raw.githubusercontent.com/$slug';
  Uri get releasesPage => Uri.https(domain, '/$slug/releases');

  bool ownsReleaseAsset(Uri uri) {
    if (!_ownsUrl(uri)) return false;
    final parts = uri.pathSegments;
    return parts.length >= 6 &&
        parts[2] == 'releases' &&
        parts[3] == 'download';
  }

  bool isSourceArchive(Uri uri) =>
      _ownsUrl(uri) &&
      uri.pathSegments.length >= 4 &&
      uri.pathSegments[2] == 'archive';

  bool _ownsUrl(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == domain &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.pathSegments.length >= 2 &&
      uri.pathSegments.take(2).join('/').toLowerCase() == slug.toLowerCase() &&
      !uri.pathSegments.any((part) => part == '..' || part.contains('/'));
}
