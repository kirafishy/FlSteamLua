import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/features/tools/online/online_fix_666_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _response(String body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(body), status);

const _onlineCard = '''
<article class="gh-card">
  <a class="gh-card-link" href="/game/ready-or-not/">
    <div class="gh-card-cover"><img src="/wp-content/uploads/cover.jpg"></div>
    <h2 class="gh-card-title">严阵以待 &amp; Ready or Not</h2>
    <div class="gh-card-meta"><time datetime="2026-12-05T21:56:18+08:00">2026-12-05</time></div>
    <div class="gh-card-tags"><span class="gh-tag-cat--online">联机游戏</span></div>
  </a>
</article>
''';

const _detail = '''
<article class="gh-detail">
  <div class="gh-detail-head">
    <div class="gh-gallery"><img src="/wp-content/uploads/hero.jpg"></div>
    <h1 class="gh-detail-title">浣熊模拟器 / Dumpster Gang</h1>
    <div class="gh-detail-meta">
      <span class="gh-badge">更新时间：2026-12-05</span>
      <span class="gh-tag-cat--online">联机游戏</span>
    </div>
  </div>
  <section class="gh-download">
    <div class="gh-pan-item">
      <span class="gh-pan-label">夸克网盘</span>
      <a class="gh-pan-btn" href="/dl/quark/11418/">前往下载</a>
    </div>
    <div class="gh-pan-item">
      <span class="gh-pan-label">百度网盘</span>
      <span class="gh-pan-code">提取码：<b>6i32</b>
        <button class="gh-copy" data-gh-copy="6i32">复制</button>
      </span>
      <a class="gh-pan-btn" href="/dl/baidu/11418/">前往下载</a>
    </div>
    <div class="gh-pan-item">
      <span class="gh-pan-label">移动云盘</span>
      <a class="gh-pan-btn" href="/dl/yidong/11418/">前往下载</a>
    </div>
  </section>
  <div class="gh-version-value">v1.2|官方简体中文</div>
  <section><div class="gh-content"><p>启动 Steam。</p><p>创建房间。<br>邀请好友。</p></div></section>
  <section class="gh-related"><a href="/game/another/">推荐游戏</a></section>
</article>
''';

void main() {
  test('lists only online cards and keeps category pagination', () async {
    final service = OnlineFix666Service(
      client: MockClient((request) async {
        expect(
          request.url.toString(),
          'https://www.onlinefix666.com/games/online/',
        );
        return _response('''
<div class="gh-grid">
  $_onlineCard
  ${_onlineCard.replaceAll('gh-tag-cat--online', 'gh-tag-cat--single')}
  ${_onlineCard.replaceAll('/game/ready-or-not/', 'https://elsewhere.test/game/ready-or-not/')}
</div>
<nav class="gh-pagination">
  <span class="page-numbers current">1</span>
  <a class="page-numbers" href="/games/online/page/2/">2</a>
  <a class="page-numbers" href="/games/online/page/11/">11</a>
  <a class="next page-numbers" href="/games/online/page/2/">下一页</a>
</nav>
''');
      }),
    );
    final page = await service.list();
    expect(page.page, 1);
    expect(page.pages, 11);
    expect(page.entries.single.title, '严阵以待 & Ready or Not');
    expect(
      page.entries.single.url,
      'https://www.onlinefix666.com/game/ready-or-not/',
    );
    expect(page.entries.single.updated, '2026-12-05');
    expect(
      page.entries.single.coverUrl,
      'https://www.onlinefix666.com/wp-content/uploads/cover.jpg',
    );
  });

  test('search and subsequent pages stay within the online category', () async {
    final service = OnlineFix666Service(
      client: MockClient((request) async {
        expect(request.url.path, '/games/online/page/2/');
        expect(request.url.queryParameters, {'s': '严阵以待 Ready & Not'});
        return _response('''
<div class="gh-grid">$_onlineCard</div>
<nav class="gh-pagination">
  <a class="page-numbers" href="/games/online/?s=Ready">1</a>
  <span class="page-numbers current">2</span>
  <a class="page-numbers" href="/games/online/page/8/?s=Ready">8</a>
</nav>
''');
      }),
    );
    final page = await service.list(query: '  严阵以待 Ready & Not  ', page: 2);
    expect(page.page, 2);
    expect(page.pages, 8);
    expect(page.entries, hasLength(1));
  });

  test(
    'distinguishes empty search results from an unexpected response',
    () async {
      final service = OnlineFix666Service(
        client: MockClient((request) async {
          return _response(
            request.url.queryParameters['s'] == 'missing'
                ? '<div class="gh-empty">No games found</div>'
                : '<h1>Checking your browser</h1>',
          );
        }),
      );
      final empty = await service.list(query: 'missing');
      expect(empty.entries, isEmpty);
      expect(empty.pages, 1);
      await expectLater(service.list(), throwsFormatException);
    },
  );

  test(
    'details expose official cloud redirects and per-link access codes',
    () async {
      final requests = <Uri>[];
      final service = OnlineFix666Service(
        client: MockClient((request) async {
          requests.add(request.url);
          return _response(_detail);
        }),
      );
      final detail = await service.details(
        'https://www.onlinefix666.com/game/dumpster-gang/',
      );
      expect(requests, hasLength(1));
      expect(detail.entry.title, '浣熊模拟器 / Dumpster Gang');
      expect(detail.entry.version, 'v1.2|官方简体中文');
      expect(detail.entry.updated, '2026-12-05');
      expect(detail.instructions, '启动 Steam。\n创建房间。\n邀请好友。');
      expect(detail.links.map((link) => link.label), ['夸克网盘', '百度网盘', '移动云盘']);
      expect(detail.links.map((link) => link.url), [
        'https://www.onlinefix666.com/dl/quark/11418/',
        'https://www.onlinefix666.com/dl/baidu/11418/',
        'https://www.onlinefix666.com/dl/yidong/11418/',
      ]);
      expect(detail.links.map((link) => link.accessCode), ['', '6i32', '']);
    },
  );

  test(
    'rejects unsafe download schemes and non-online detail content',
    () async {
      final service = OnlineFix666Service(
        client: MockClient(
          (request) async => _response(
            request.url.path == '/game/single/'
                ? _detail.replaceAll('gh-tag-cat--online', 'gh-tag-cat--single')
                : _detail.replaceAll('/dl/baidu/11418/', 'javascript:alert(1)'),
          ),
        ),
      );
      final detail = await service.details('/game/dumpster-gang/');
      expect(detail.links.map((link) => link.label), ['夸克网盘', '移动云盘']);
      await expectLater(
        service.details('/game/single/'),
        throwsFormatException,
      );
    },
  );

  test('rejects foreign article URLs before making a request', () async {
    final service = OnlineFix666Service(
      client: MockClient((request) async {
        fail('Unexpected request to ${request.url}');
      }),
    );
    await expectLater(
      service.details('https://elsewhere.test/game/dumpster-gang/'),
      throwsFormatException,
    );
  });

  test(
    'reports HTTP errors instead of treating them as empty results',
    () async {
      final service = OnlineFix666Service(
        client: MockClient((_) async => _response('Service Unavailable', 503)),
      );
      await expectLater(service.list(), throwsA(isA<HttpException>()));
    },
  );
}
