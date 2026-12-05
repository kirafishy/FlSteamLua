import 'package:fl_steam_lua/features/patching/online_fix_config.dart';
import 'package:fl_steam_lua/features/patching/patch_ini.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sample =
      '[Main]\r\n'
      'RealAppId=648800\r\n'
      'FakeAppId=480\r\n'
      '#Language=english\r\n'
      'BuildId=0\r\n'
      'InstallDir=Raft\r\n'
      'UnlockAllDLC=false\r\n';

  test('configuration path matches root and nested names ignoring case', () {
    expect(isOnlineFixConfigurationPath('OnlineFix.ini'), isTrue);
    expect(
      isOnlineFixConfigurationPath(r'Binaries\Win64\oNlInEfIx.InI'),
      isTrue,
    );
    expect(isOnlineFixConfigurationPath('bin/ONLINEFIX.INI'), isTrue);
    expect(isOnlineFixConfigurationPath('OnlineFix.ini.bak'), isFalse);
    expect(isOnlineFixConfigurationPath('Other.ini'), isFalse);
  });

  test('commented language retains its value and is enabled in place', () {
    final entries = readOnlineFixEntries(sample);
    final entry = entries.singleWhere((entry) => entry.key == 'Language');
    expect(entry.section, 'Main');
    expect(entry.value, 'english');
    final language = readOnlineFixLanguage(sample)!;
    expect(language.enabled, isFalse);
    expect(language.value, 'english');
    expect((language.section, language.key), ('Main', 'Language'));
    expect(
      entries.singleWhere((entry) => entry.key == 'FakeAppId').value,
      '480',
    );
    expect(
      updateOnlineFixLanguage(sample, enabled: false, value: 'english'),
      sample,
    );
    final updated = updateOnlineFixLanguage(
      sample,
      enabled: true,
      value: 'schinese',
    );
    expect(
      updated,
      sample.replaceFirst('#Language=english', 'Language=schinese'),
    );
    expect(
      readOnlineFixEntries(
        updated,
      ).singleWhere((entry) => entry.key == 'Language').value,
      'schinese',
    );
    expect(readOnlineFixLanguage(updated)!.enabled, isTrue);
  });

  test('disabling keeps the selected language, BOM and CRLF', () {
    final source = '\uFEFF${sample.replaceFirst('#Language=', 'Language=')}';
    final updated = updateOnlineFixLanguage(
      source,
      enabled: false,
      value: 'schinese',
    );
    expect(updated, '\uFEFF${sample.replaceFirst('english', 'schinese')}');
    final language = readOnlineFixLanguage(updated)!;
    expect(language.enabled, isFalse);
    expect(language.value, 'schinese');
    expect(
      updateOnlineFixLanguage(updated, enabled: false, value: 'schinese'),
      updated,
    );
    expect(
      updateOnlineFixLanguage(updated, enabled: true, value: language.value),
      source.replaceFirst('Language=english', 'Language=schinese'),
    );
  });

  test(
    'commented language keeps section, key case, spacing and other comments',
    () {
      const source =
          '; retain\r\n[mAiN]\r\n  ; lAnGuAgE = english  \r\n'
          'Extra=42\r\n[Other]\r\nLanguage=keep\r\n';
      final entry = readOnlineFixEntries(source).singleWhere(
        (entry) => entry.section == 'mAiN' && entry.key == 'lAnGuAgE',
      );
      expect(entry.value, 'english');
      expect(
        updateOnlineFixLanguage(source, enabled: false, value: 'tchinese'),
        source.replaceFirst('english', 'tchinese'),
      );
      expect(
        updateOnlineFixLanguage(source, enabled: true, value: 'koreana'),
        source.replaceFirst('  ; lAnGuAgE = english', '   lAnGuAgE = koreana'),
      );
    },
  );

  test('Main without a language gets an English draft until first enabled', () {
    const source = '[Main]\nFakeAppId=480\n';
    final entry = readOnlineFixEntries(source).last;
    expect(
      (entry.section, entry.key, entry.value),
      ('Main', 'Language', 'english'),
    );
    final language = readOnlineFixLanguage(source)!;
    expect(language.enabled, isFalse);
    expect(language.value, 'english');
    expect(
      updateOnlineFixLanguage(source, enabled: false, value: 'schinese'),
      source,
    );
    expect(
      updateOnlineFixLanguage(source, enabled: true, value: 'japanese'),
      '$source'
      'Language=japanese\n',
    );
  });

  test('a file without Main has no language draft or switch state', () {
    const source = '[Other]\nLanguage=french\nValue=1';
    expect(readOnlineFixLanguage(source), isNull);
    expect(readOnlineFixEntries(source).map((entry) => entry.key), [
      'Language',
      'Value',
    ]);
  });

  test('active language takes precedence over a commented example', () {
    const source = '[Main]\n#Language=english\nLanguage=custom-language\n';
    final language = readOnlineFixLanguage(source)!;
    expect(language.enabled, isTrue);
    expect(language.value, 'custom-language');
    expect(readOnlineFixEntries(source).single.value, 'custom-language');
  });

  test('other fields and sections keep shared INI update semantics', () {
    const source = '$sample[Other]\r\nLanguage=french\r\n';
    expect(
      updateOnlineFixEntries(source, [
        const PatchIniEntry(section: 'Main', key: 'FakeAppId', value: '123'),
        const PatchIniEntry(section: 'Other', key: 'Language', value: ''),
      ]),
      source
          .replaceFirst('FakeAppId=480', 'FakeAppId=123')
          .replaceFirst('Language=french', 'Language='),
    );
  });

  test('language values cannot inject additional INI fields', () {
    for (final enabled in [true, false]) {
      expect(
        () => updateOnlineFixLanguage(
          sample,
          enabled: enabled,
          value: 'english\nBad=1',
        ),
        throwsFormatException,
      );
    }
  });
}
