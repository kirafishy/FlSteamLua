import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'online_services.dart';

class OnlineFix666Link {
  const OnlineFix666Link({
    required this.label,
    required this.url,
    this.accessCode = '',
  });

  final String label;
  final String url;
  final String accessCode;
}

class OnlineFix666Detail {
  const OnlineFix666Detail({
    required this.entry,
    required this.instructions,
    required this.links,
  });

  final OnlineFixEntry entry;
  final String instructions;
  final List<OnlineFix666Link> links;
}

class OnlineFix666Service {
  OnlineFix666Service({http.Client? client})
    : _http = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _http;
  final bool _ownsClient;
  static final _root = Uri.https('www.onlinefix666.com', '/');

  Future<OnlineFixFeedPage> list({String query = '', int page = 1}) async {
    final search = query.trim();
    final uri = _root.replace(
      path: page == 1 ? '/games/online/' : '/games/online/page/$page/',
      queryParameters: search.isEmpty ? null : {'s': search},
    );
    final doc = await _document(uri);
    final cards = doc.querySelectorAll('.gh-grid > .gh-card');
    if (cards.isEmpty && doc.querySelector('.gh-empty') == null) {
      throw const FormatException('OnlineFix666 game list missing');
    }
    final entries = <OnlineFixEntry>[];
    for (final card in cards) {
      // Search is scoped to the online category; also reject other category
      // cards at the HTML boundary in case the site changes its response.
      if (card.querySelector('.gh-tag-cat--online') == null) continue;
      final title = card.querySelector('.gh-card-title')?.text.trim() ?? '';
      final href = card.querySelector('.gh-card-link')?.attributes['href'];
      final article = href == null ? null : _articleUri(uri, href);
      if (title.isEmpty || article == null) continue;
      entries.add(
        OnlineFixEntry(
          title: title,
          url: article.toString(),
          updated: card.querySelector('time')?.text.trim() ?? '',
          coverUrl: _imageUrl(card.querySelector('.gh-card-cover img'), uri),
        ),
      );
    }
    var pages = page;
    for (final link in doc.querySelectorAll('.gh-pagination .page-numbers')) {
      final number = int.tryParse(link.text.trim());
      if (number != null && number > pages) pages = number;
    }
    return OnlineFixFeedPage(entries: entries, page: page, pages: pages);
  }

  Future<OnlineFix666Detail> details(String url) async {
    final uri = _articleUri(_root, url);
    if (uri == null) {
      throw const FormatException('Invalid OnlineFix666 article URL');
    }
    final doc = await _document(uri);
    final article = doc.querySelector('.gh-detail');
    final title = article?.querySelector('.gh-detail-title')?.text.trim() ?? '';
    if (article == null || title.isEmpty) {
      throw const FormatException('OnlineFix666 article missing');
    }
    if (article.querySelector('.gh-detail-meta .gh-tag-cat--online') == null) {
      throw const FormatException('OnlineFix666 article is not an online game');
    }

    final links = <OnlineFix666Link>[];
    for (final item in article.querySelectorAll('.gh-download .gh-pan-item')) {
      final label = item.querySelector('.gh-pan-label')?.text.trim() ?? '';
      final href = item.querySelector('.gh-pan-btn')?.attributes['href'];
      final target = href == null ? null : _webUri(uri, href);
      if (label.isEmpty || target == null) continue;
      links.add(
        OnlineFix666Link(
          label: label,
          url: target.toString(),
          accessCode: item.querySelector('.gh-pan-code b')?.text.trim() ?? '',
        ),
      );
    }

    final updated = article.querySelector('.gh-detail-meta .gh-badge')?.text;
    final content = article.querySelector('.gh-content');
    return OnlineFix666Detail(
      entry: OnlineFixEntry(
        title: title,
        url: uri.toString(),
        version: article.querySelector('.gh-version-value')?.text.trim() ?? '',
        updated: updated == null
            ? ''
            : RegExp(r'\d{4}-\d{2}-\d{2}').firstMatch(updated)?.group(0) ?? '',
        coverUrl: _imageUrl(article.querySelector('.gh-gallery img'), uri),
      ),
      instructions: content == null ? '' : _contentText(content).trim(),
      links: links,
    );
  }

  Future<Document> _document(Uri uri) async {
    final response = await _http
        .get(
          uri,
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) FlSteamLua/0.1',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    return html.parse(utf8.decode(response.bodyBytes));
  }

  static Uri? _webUri(Uri base, String value) {
    final parsed = Uri.tryParse(value.trim());
    if (parsed == null || value.trim().isEmpty) return null;
    final uri = base.resolveUri(parsed);
    return (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  static Uri? _articleUri(Uri base, String value) {
    final uri = _webUri(base, value);
    return uri != null &&
            (uri.host == 'www.onlinefix666.com' ||
                uri.host == 'onlinefix666.com') &&
            RegExp(r'^/game/[^/]+/$').hasMatch(uri.path)
        ? uri
        : null;
  }

  static String _imageUrl(Element? image, Uri base) {
    final src = image?.attributes['src'];
    return src == null ? '' : _webUri(base, src)?.toString() ?? '';
  }

  static String _contentText(Node node) {
    if (node is Text) return node.text;
    if (node is! Element) return '';
    if (node.localName == 'br') return '\n';
    if (node.localName == 'script' || node.localName == 'style') return '';
    final text = node.nodes.map(_contentText).join();
    return switch (node.localName) {
      'p' || 'div' || 'li' || 'h2' || 'h3' => '${text.trim()}\n',
      _ => text,
    };
  }

  void close() {
    if (_ownsClient) _http.close();
  }
}
