import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/ui/localization.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reads argument heads and nested branch messages, excluding ICU selectors.
Set<String> _messagePlaceholders(String message) =>
    _PlaceholderReader(message).read();

class _PlaceholderReader {
  _PlaceholderReader(this.message);

  final String message;
  final _names = <String>{};
  var _offset = 0;
  static final _argument = RegExp(
    r'\{\s*([a-zA-Z][a-zA-Z0-9_]*)\s*(?:,\s*([a-zA-Z]+)\s*,?)?',
  );

  Set<String> read() {
    _readMessage();
    return _names;
  }

  void _readMessage({bool branch = false}) {
    while (_offset < message.length) {
      switch (message[_offset]) {
        case '{':
          _readArgument();
        case '}':
          if (!branch) {
            throw const FormatException('Unexpected ICU closing brace');
          }
          _offset++;
          return;
        default:
          _offset++;
      }
    }
    if (branch) throw const FormatException('Unclosed ICU branch');
  }

  void _readArgument() {
    final header = _argument.matchAsPrefix(message, _offset);
    if (header == null) throw const FormatException('Invalid ICU argument');
    _names.add(header[1]!);
    _offset = header.end;
    if (const {'select', 'plural', 'selectordinal'}.contains(header[2])) {
      while (_offset < message.length) {
        switch (message[_offset]) {
          case '{':
            _offset++;
            _readMessage(branch: true);
          case '}':
            _offset++;
            return;
          default:
            // Selectors and plural offsets are not message arguments.
            _offset++;
        }
      }
    } else {
      final close = message.indexOf('}', _offset);
      if (close >= 0) {
        _offset = close + 1;
        return;
      }
    }
    throw const FormatException('Unclosed ICU argument');
  }
}

void main() {
  test(
    'ICU branch labels are text while nested arguments remain parameters',
    () {
      expect(
        _messagePlaceholders(
          '{field, select, type{Type} name{Name} other{{field}}}',
        ),
        {'field'},
      );
      expect(
        _messagePlaceholders(
          '{count, plural, offset:1 =0{None} '
          'one{{owner, select, you{Your {item}} other{{owner}: {item}}}} '
          'other{{count} items for {name}}}',
        ),
        {'count', 'owner', 'item', 'name'},
      );
    },
  );

  test(
    'all generated languages have complete ARB messages and placeholders',
    () {
      final directory = Directory('lib/l10n');
      final template =
          jsonDecode(File('${directory.path}/app_en.arb').readAsStringSync())
              as Map<String, dynamic>;
      final messageKeys = template.keys
          .where((key) => !key.startsWith('@'))
          .toSet();
      for (final locale in AppLocalizations.supportedLocales) {
        final tag = locale.toString();
        final resource =
            jsonDecode(
                  File('${directory.path}/app_$tag.arb').readAsStringSync(),
                )
                as Map<String, dynamic>;
        expect(
          resource.keys.where((key) => !key.startsWith('@')).toSet(),
          messageKeys,
          reason: '$tag must translate every application message',
        );
        expect(lookupAppLocalizations(locale).languageName, isNotEmpty);
        for (final key in messageKeys) {
          final placeholders = _messagePlaceholders(template[key] as String);
          expect(
            _messagePlaceholders(resource[key] as String),
            placeholders,
            reason: '$tag.$key must retain its typed parameters',
          );
        }
      }
    },
  );

  test('generated messages preserve parameter order across translations', () {
    final en = localizationsFor('en');
    final zh = localizationsFor('zh');
    expect(en.completedSkippedFailed('3', '2', '1'), contains('3'));
    expect(zh.completedSkippedFailed('3', '2', '1'), contains('3'));
    expect(
      en.manifestPinsSaveToApply('7', 'enabled'),
      '7 manifest pins enabled. Save to apply.',
    );
    expect(zh.manifestPinsSaveToApply('7', '启用'), '已启用 7 行版本固定，保存后生效。');
    expect(en.couldNotLoadAchievements, 'Could not load achievements');
    expect(zh.couldNotLoadAchievements, '未能读取成就');
  });

  test(
    'locale resolution uses generated languages and normalizes region tags',
    () {
      expect(resolveAppLocale('en_US'), const Locale('en'));
      expect(resolveAppLocale('zh-CN'), const Locale('zh'));
      expect(
        AppLocalizations.supportedLocales,
        contains(resolveAppLocale('unsupported')),
      );
      for (final locale in AppLocalizations.supportedLocales) {
        expect(resolveAppLocale(locale.toLanguageTag()), locale);
      }
    },
  );

  test(
    'Steam API language names are independent from translated UI resources',
    () {
      expect(steamLanguageFor('en-US'), 'english');
      expect(steamLanguageFor('zh-CN'), 'schinese');
      expect(steamLanguageFor('zh-Hant-TW'), 'tchinese');
      expect(steamLanguageFor('fr'), 'french');
      expect(steamLanguageFor('de'), 'german');
      expect(steamLanguageFor('pt_BR'), 'brazilian');
      expect(steamLanguageFor('es-419'), 'latam');
      expect(steamLanguageFor('unknown'), 'english');
    },
  );

  testWidgets(
    'changing MaterialApp locale rebuilds typed application messages',
    (tester) async {
      final selected = ValueNotifier(const Locale('zh'));
      addTearDown(selected.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: selected,
          builder: (context, locale, child) => MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) =>
                  Scaffold(body: Text(context.l10n.couldNotLoadAchievements)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未能读取成就'), findsOneWidget);
      selected.value = const Locale('en');
      await tester.pumpAndSettle();
      expect(find.text('Could not load achievements'), findsOneWidget);
      expect(find.text('未能读取成就'), findsNothing);
    },
  );
}
