import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/features/patching/goldberg_game_settings.dart';
import 'package:fl_steam_lua/features/patching/goldberg_settings_schema.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late Directory templates;
  late Directory game;
  late GoldbergGameSettingsService service;
  final texts = localizationsFor('en');

  Future<void> writeTemplate(String relative, String contents) async {
    final file = File(p.joinAll([templates.path, ...p.posix.split(relative)]));
    await file.parent.create(recursive: true);
    await file.writeAsString(contents, encoding: utf8);
  }

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('goldberg-schema-');
    templates = Directory(p.join(temporary.path, 'steam_settings.EXAMPLE'));
    game = Directory(p.join(temporary.path, 'game'));
    await templates.create();
    await game.create();
    service = GoldbergGameSettingsService(
      packageTemplateDirectory: templates.path,
    );
  });

  tearDown(() async {
    await temporary.delete(recursive: true);
  });

  test('uses package defaults and suppresses example game data', () async {
    await writeTemplate(
      'configs.app.EXAMPLE.ini',
      '[app::general]\nbranch_name=public\nfuture_option=enabled\n'
          '[app::dlcs]\nunlock_all=0\n1234=Sample DLC\n'
          '[app::paths]\n556760=../SamplePath\n'
          '[app::cloud_save::win]\ndir1={::WinMyDocuments::}/sample\n',
    );
    await writeTemplate(
      'configs.user.EXAMPLE.ini',
      '[user::general]\naccount_name=gse orca\n'
          'account_steamid=76561197960287930\nip_country=US\n'
          '[user::saves]\nlocal_save_path=./path/relative/to/dll\n',
    );

    final profile = await service.load(game.path);
    final app = profile['configs.app.ini'];
    final fields = GoldbergSettingsSchema.fieldsForDocument(app, texts);
    final values = GoldbergSettingsSchema.valuesForDocument(app, texts);
    final identities = fields.map((field) => (field.section, field.key));

    expect(identities, contains(('app::general', 'branch_name')));
    expect(identities, contains(('app::general', 'future_option')));
    expect(values[('app::general', 'branch_name')], 'public');
    expect(values[('app::general', 'future_option')], 'enabled');
    expect(identities, isNot(contains(('app::dlcs', '1234'))));
    expect(identities, isNot(contains(('app::paths', '556760'))));
    expect(identities, isNot(contains(('app::cloud_save::win', 'dir1'))));

    final user = GoldbergSettingsSchema.valuesForDocument(
      profile['configs.user.ini'],
      texts,
    );
    expect(user[('user::general', 'account_name')], '');
    expect(user[('user::general', 'account_steamid')], '');
    expect(user[('user::saves', 'local_save_path')], '');
    expect(user[('user::general', 'ip_country')], 'US');
  });

  test('retains actual dynamic DLC, path and cloud directory keys', () async {
    const raw =
        '[app::dlcs]\nunlock_all=0\n777001=My DLC\n'
        '[app::paths]\n888002=../DLC\n'
        '[app::cloud_save::win]\ndir4={::WinSavedGames::}/MyGame\n';
    final profile = await service.load(game.path);
    final document = profile['configs.app.ini'].withRawText(raw);
    final fields = GoldbergSettingsSchema.fieldsForDocument(document, texts);
    final values = GoldbergSettingsSchema.valuesForDocument(document, texts);

    expect(values[('app::dlcs', '777001')], 'My DLC');
    expect(values[('app::paths', '888002')], '../DLC');
    expect(
      values[('app::cloud_save::win', 'dir4')],
      '{::WinSavedGames::}/MyGame',
    );
    expect(fields.firstWhere((field) => field.key == '777001').dynamic, isTrue);

    final edited = GoldbergSettingsSchema.setValue(
      raw,
      'configs.app.ini',
      'app::dlcs',
      '777001',
      'Updated DLC',
      texts,
    );
    expect(edited, contains('777001=Updated DLC'));
    expect(
      GoldbergSettingsSchema.setValue(
        raw,
        'configs.app.ini',
        'app::cloud_save::win',
        'dir4',
        '{::WinSavedGames::}/Updated',
        texts,
      ),
      contains('dir4={::WinSavedGames::}/Updated'),
    );
  });

  test('preserves INI comments and validates known and unknown options', () {
    const original =
        '# retain note\n[main::connectivity]\nlisten_port=47584\n'
        '[main::general]\nnew_app_ticket=1\nfuture_option=keep\n';
    final edited = GoldbergSettingsSchema.setValue(
      original,
      'configs.main.ini',
      'main::connectivity',
      'listen_port',
      '12345',
      texts,
    );
    expect(edited, contains('# retain note'));
    expect(edited, contains('listen_port=12345'));
    expect(edited, contains('future_option=keep'));

    expect(
      () => GoldbergSettingsSchema.validateRaw(
        'configs.main.ini',
        '[main::connectivity]\nlisten_port=70000\n',
        texts,
      ),
      throwsFormatException,
    );
    expect(
      () => GoldbergSettingsSchema.validateRaw(
        'configs.main.ini',
        '[main::general]\nnew_app_ticket=yes\n',
        texts,
      ),
      throwsFormatException,
    );
    expect(
      () => GoldbergSettingsSchema.validateRaw(
        'configs.main.ini',
        '[main::general]\nfuture_option=anything\n',
        texts,
      ),
      returnsNormally,
    );
    expect(
      () => GoldbergSettingsSchema.validateRaw(
        'configs.main.ini',
        '[main::general\nnew_app_ticket=1\n',
        texts,
      ),
      throwsFormatException,
    );
  });

  test('edits JSON maps and arrays without coercing value types', () {
    const mapText = '{"known":1,"future":{"keep":true}}';
    final mapEntries = GoldbergSettingsSchema.jsonMapEntries(mapText);
    expect(mapEntries.map((entry) => entry.key), ['known', 'future']);
    final changedMap =
        jsonDecode(
              GoldbergSettingsSchema.setJsonMapValue(mapText, 'known', false),
            )
            as Map<String, dynamic>;
    expect(changedMap['known'], isFalse);
    expect(changedMap['future'], {'keep': true});
    expect(
      jsonDecode(GoldbergSettingsSchema.deleteJsonMapKey(mapText, 'known')),
      {
        'future': {'keep': true},
      },
    );

    const arrayText = '[1,"two"]';
    expect(
      GoldbergSettingsSchema.jsonArrayEntries(
        arrayText,
      ).map((entry) => entry.key),
      ['0', '1'],
    );
    expect(
      jsonDecode(
        GoldbergSettingsSchema.setJsonArrayValue(arrayText, 0, {'n': 3}),
      ),
      [
        {'n': 3},
        'two',
      ],
    );
    expect(
      jsonDecode(GoldbergSettingsSchema.addJsonArrayValue(arrayText, true)),
      [1, 'two', true],
    );
    expect(
      jsonDecode(GoldbergSettingsSchema.deleteJsonArrayValue(arrayText, 1)),
      [1],
    );
    expect(
      () => GoldbergSettingsSchema.decodeJsonForPath('achievements.json', '{}'),
      throwsFormatException,
    );
  });

  test('round-trips leaderboard, key/value and clan text formats', () {
    final leaderboard = GoldbergSettingsSchema.leaderboardEntries(
      '# comment\nWins=1=2\n',
    );
    expect(leaderboard, hasLength(1));
    expect(leaderboard.single.name, 'Wins');
    expect(
      GoldbergSettingsSchema.encodeLeaderboardEntries(leaderboard),
      'Wins=1=2\n',
    );
    expect(
      () => GoldbergSettingsSchema.leaderboardEntries('Broken=9=0\n'),
      throwsFormatException,
    );

    final pairs = GoldbergSettingsSchema.keyValueEntries(
      '# comment\nkey=value=with=equals\n',
    );
    expect(pairs.single.value, 'value=with=equals');
    expect(
      GoldbergSettingsSchema.encodeKeyValueEntries(pairs),
      'key=value=with=equals\n',
    );

    const clanText = '# clan list\n123\t\tExample Clan\t\tEX\n';
    final clans = GoldbergSettingsSchema.clanEntries(clanText);
    expect(clans.single.name, 'Example Clan');
    expect(clans.single.tag, 'EX');
    expect(
      GoldbergSettingsSchema.encodeClanEntries(clans),
      '123\t\tExample Clan\t\tEX\n',
    );
  });
}
