import 'package:fl_steam_lua/features/patching/offline_patch_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('basic configuration round trips all native deployment values', () {
    final config = OfflinePatchConfig(
      build: OfflinePatchBuild.steamClient,
      language: 'schinese',
      steamId: '76561198000000001',
      accountName: 'Player = 测试',
      useSteamSavePath: true,
      steamSavePath: r'D:\Steam\userdata\123456',
    );
    final restored = OfflinePatchConfig.fromJson(config.toJson());
    expect(restored.toJson(), config.toJson());
    restored.validate(appId: '728880');
    final copied = restored.copy()..build = OfflinePatchBuild.experimental;
    expect(restored.build, OfflinePatchBuild.steamClient);
    expect(copied.language, 'schinese');
    expect(copied.steamSavePath, config.steamSavePath);
  });

  test('invalid persisted types and unknown builds are rejected', () {
    for (final value in [
      null,
      <String, Object?>{'language': 7},
      <String, Object?>{'build': 'future'},
      <String, Object?>{'useSteamSavePath': 'yes'},
    ]) {
      expect(
        () => OfflinePatchConfig.fromJson(value),
        throwsA(isA<OfflinePatchConfigException>()),
      );
    }
  });

  test(
    'rejects invalid AppIDs, SteamID64 values, language, and INI injection',
    () {
      for (final value in ['', '0', '-1', '4294967296', '728880\n']) {
        expect(
          () => OfflinePatchConfig().validate(appId: value),
          throwsA(isA<OfflinePatchConfigException>()),
        );
      }
      for (final config in [
        OfflinePatchConfig(steamId: '0'),
        OfflinePatchConfig(steamId: '18446744073709551616'),
        OfflinePatchConfig(language: 'not-a-steam-language'),
        OfflinePatchConfig(accountName: 'name\n[other]'),
        OfflinePatchConfig(accountName: '  '),
        OfflinePatchConfig(useSteamSavePath: true),
      ]) {
        expect(config.validate, throwsA(isA<OfflinePatchConfigException>()));
      }
    },
  );
}
