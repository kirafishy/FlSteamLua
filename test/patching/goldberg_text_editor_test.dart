import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/features/patching/goldberg_game_settings.dart';
import 'package:fl_steam_lua/features/patching/goldberg_text_editor.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

void main() {
  late Directory temporary;
  late GoldbergGameSettings settings;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('goldberg-text-');
    final service = GoldbergGameSettingsService(
      packageTemplateDirectory: p.join(temporary.path, 'templates'),
    );
    settings = await service.load(temporary.path);
  });

  tearDown(() async {
    await temporary.delete(recursive: true);
  });

  testWidgets('edits key/value and list rows and deletes only explicitly', (
    tester,
  ) async {
    final texts = localizationsFor('en');
    String? changed;

    Future<void> mount(GoldbergSettingsDocument initial) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      var document = initial;
      await tester.pumpWidget(
        TestApp(
          theme: appui.buildAppTheme(),
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TestPage(
            child: StatefulBuilder(
              builder: (context, setState) => GoldbergTextEditor(
                document: document,
                onChanged: (text) {
                  changed = text;
                  setState(() => document = document.withRawText(text));
                },
              ),
            ),
          ),
        ),
      );
    }

    Finder field(String key) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(TextFormField),
    );

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(
      settings['purchased_keys.txt'].withRawText(
        '# keep comment\n\n480=ABC=DEF\n',
      ),
    );
    await tester.tap(find.byKey(const ValueKey('goldberg-text-row:2')));
    await tester.pumpAndSettle();
    expect(changed, isNull);
    expect(
      find.byKey(const ValueKey('goldberg-text-entry-form')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextFormField>(field('goldberg-text-secondary'))
          .controller!
          .text,
      'ABC=DEF',
    );
    await tester.enterText(field('goldberg-text-secondary'), 'NEW=VALUE');
    await tester.tap(find.widgetWithText(TextButton, texts.save));
    await tester.pumpAndSettle();
    expect(changed, '# keep comment\n\n480=NEW=VALUE\n');

    await tester.tap(find.byKey(const ValueKey('goldberg-text-delete:2')));
    await tester.pumpAndSettle();
    expect(changed, '# keep comment\n\n');

    changed = null;
    await mount(
      settings['custom_broadcasts.txt'].withRawText(
        '# list comment\n\n192.168.1.255\n',
      ),
    );
    expect(find.byKey(const ValueKey('goldberg-text-row:0')), findsOneWidget);
    expect(find.byKey(const ValueKey('goldberg-text-row:1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('goldberg-text-row:2')));
    await tester.pumpAndSettle();
    expect(changed, isNull);
    await tester.enterText(field('goldberg-text-primary'), 'lan.example');
    await tester.tap(find.widgetWithText(TextButton, texts.save));
    await tester.pumpAndSettle();
    expect(changed, '# list comment\n\nlan.example\n');
    expect(tester.takeException(), isNull);
  });
}
