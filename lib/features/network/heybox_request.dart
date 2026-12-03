import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

const _detailsPath = '/game/get_game_detail/';
const _alphabet = 'AB45STUVWZEFGJ6CH01D237IXYPQRKLMN89';
final _random = Random.secure();

/// Public website request format, verified against the PC game details page.
/// Reference: xiaoheihe.cn, website bundle index-DMLTer4F.js (2026-12-03).
Uri heyboxGameDetailsUri(int appId, {int? timestamp, String? nonce}) {
  final seconds = timestamp ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final requestNonce =
      nonce ??
      List.generate(16, (_) => _random.nextInt(256))
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase();
  return Uri.https('api.xiaoheihe.cn', _detailsPath, {
    'app': 'heybox',
    'os_type': 'web',
    'x_app': 'heybox_website',
    'x_client_type': 'web',
    'x_os_type': 'Windows',
    'x_client_version': '',
    'client_type': 'web',
    'web_version': '3.0',
    'steam_appid': '$appId',
    'version': '999.0.4',
    '_time': '$seconds',
    'nonce': requestNonce,
    'hkey': _requestKey(seconds, requestNonce),
  });
}

String _encode(String value, String alphabet) => String.fromCharCodes([
  for (final unit in value.codeUnits)
    alphabet.codeUnitAt(unit % alphabet.length),
]);

String _requestKey(int seconds, String nonce) {
  final parts = [
    _encode('${seconds + 1}', _alphabet.substring(0, _alphabet.length - 2)),
    _encode(_detailsPath, _alphabet),
    _encode(nonce, _alphabet),
  ];
  final interleaved = StringBuffer();
  for (var index = 0; interleaved.length < 20; index++) {
    for (final part in parts) {
      if (index < part.length) interleaved.write(part[index]);
    }
  }
  final digest = md5
      .convert(utf8.encode(interleaved.toString().substring(0, 20)))
      .toString();
  final tail = digest.substring(digest.length - 6).codeUnits;
  final a = tail[0], b = tail[1], c = tail[2], d = tail[3];
  final mixed = [
    _mixC(a) ^ _mixB(b) ^ _mixA(c) ^ _timesThree(d),
    _timesThree(a) ^ _mixC(b) ^ _mixB(c) ^ _mixA(d),
    _mixA(a) ^ _timesThree(b) ^ _mixC(c) ^ _mixB(d),
    _mixB(a) ^ _mixA(b) ^ _timesThree(c) ^ _mixC(d),
    tail[4],
    tail[5],
  ];
  final suffix = (mixed.reduce((sum, value) => sum + value) % 100)
      .toString()
      .padLeft(2, '0');
  final prefix = _encode(
    digest.substring(0, 5),
    _alphabet.substring(0, _alphabet.length - 4),
  );
  return '$prefix$suffix';
}

int _timesTwo(int value) =>
    value & 128 != 0 ? ((value << 1) ^ 27) & 255 : value << 1;
int _timesThree(int value) => _timesTwo(value) ^ value;
int _mixA(int value) => _timesThree(_timesTwo(value));
int _mixB(int value) => _mixA(_timesThree(_timesTwo(value)));
int _mixC(int value) => _mixB(value) ^ _mixA(value) ^ _timesThree(value);
