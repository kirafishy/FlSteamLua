import 'dart:convert';

import 'package:fl_steam_lua/features/patching/steam_api_interface_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('original binary strings produce sorted distinct interface names', () {
    final binary = [
      0xff,
      0x00,
      0x42,
      ...ascii.encode('SteamUser017\x00SteamClient015\x00SteamUser017\x00'),
      ...ascii.encode('STEAMUSERSTATS_INTERFACE_VERSION011\x00'),
      ...ascii.encode('SteamNetworkingSockets012\x00SteamFriends014\x00'),
    ];
    expect(SteamApiInterfaceCodec.extract(binary), [
      'STEAMUSERSTATS_INTERFACE_VERSION011',
      'SteamClient015',
      'SteamFriends014',
      'SteamNetworkingSockets012',
      'SteamUser017',
    ]);
  });

  test(
    'unversioned controller identity is retained only without its version',
    () {
      expect(
        SteamApiInterfaceCodec.extract(
          ascii.encode('STEAMCONTROLLER_INTERFACE_VERSION\x00'),
        ),
        ['STEAMCONTROLLER_INTERFACE_VERSION'],
      );
      expect(
        SteamApiInterfaceCodec.extract(
          ascii.encode(
            'STEAMCONTROLLER_INTERFACE_VERSION\x00'
            'STEAMCONTROLLER_INTERFACE_VERSION005\x00',
          ),
        ),
        ['STEAMCONTROLLER_INTERFACE_VERSION005'],
      );
    },
  );

  test('incomplete and overlong version numbers are not invented', () {
    expect(
      SteamApiInterfaceCodec.extract(
        ascii.encode(
          'SteamClient01\x00SteamUser0172\x00UnknownInterface123\x00',
        ),
      ),
      isEmpty,
    );
  });
}
