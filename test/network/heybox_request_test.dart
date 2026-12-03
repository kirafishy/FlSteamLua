import 'package:fl_steam_lua/features/network/heybox_request.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PC requests use the current website endpoint and query contract', () {
    final uri = heyboxGameDetailsUri(
      701160,
      timestamp: 1796305684,
      nonce: '0123456789ABCDEF0123456789ABCDEF',
    );
    expect(uri.scheme, 'https');
    expect(uri.host, 'api.xiaoheihe.cn');
    expect(uri.path, '/game/get_game_detail/');
    expect(uri.queryParameters['steam_appid'], '701160');
    expect(uri.queryParameters, isNot(contains('appid')));
    expect(uri.queryParameters['version'], '999.0.4');
    expect(uri.queryParameters['hkey'], '70Y7V83');
  });

  // These values were produced by the current official website's hP.g function.
  for (final (timestamp, nonce, expected) in [
    (1796305684, '0123456789ABCDEF0123456789ABCDEF', '70Y7V83'),
    (1700000000, 'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF', 'IWD0713'),
    (1800000000, '00000000000000000000000000000000', 'XW3VZ19'),
  ]) {
    test('matches website signature vector at $timestamp', () {
      expect(
        heyboxGameDetailsUri(
          701160,
          timestamp: timestamp,
          nonce: nonce,
        ).queryParameters['hkey'],
        expected,
      );
    });
  }

  test('new requests generate fresh nonces and current timestamps', () {
    final before = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final first = heyboxGameDetailsUri(701160).queryParameters;
    final second = heyboxGameDetailsUri(1211600).queryParameters;
    final after = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    expect(first['nonce'], matches(RegExp(r'^[0-9A-F]{32}$')));
    expect(second['nonce'], isNot(first['nonce']));
    expect(int.parse(first['_time']!), inInclusiveRange(before, after));
    expect(int.parse(second['_time']!), inInclusiveRange(before, after));
  });
}
