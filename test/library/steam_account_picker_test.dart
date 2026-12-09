import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:convert';
import 'dart:io';

import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:fl_steam_lua/features/library/steam_account_picker.dart';
import 'package:fl_steam_lua/features/steam_protocol/steam_avatar.dart';
import 'package:fl_steam_lua/app/presentation/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR42mMUSTnBwMDAxMDAwMDAAAAOdgFEn1yZ+AAAAABJRU5ErkJggg==',
);
final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAABQf/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCcAAKI/9k=',
);

void main() {
  test(
    'account options retain cached avatars unless explicitly overridden',
    () {
      const account = SteamLocalAccount(
        steamId: '76561197960265770',
        accountName: 'alice',
        personaName: 'Alice',
        avatarPath: r'D:\Steam\config\avatarcache\alice.png',
      );
      final direct = SteamAccountOption.fromAccount(account);
      expect(direct.avatarPath, account.avatarPath);
      expect(direct.id, '42');
      final overridden = SteamAccountOption.fromAccount(
        account,
        avatarPath: r'D:\App\alice.jpg',
      );
      expect(overridden.avatarPath, r'D:\App\alice.jpg');

      final defaults = steamAccountOptions(
        accounts: [account],
        additionalAccountIds: ['42', '99'],
      );
      expect(defaults.map((option) => option.id), ['42', '99']);
      expect(defaults.first.avatarPath, account.avatarPath);
      expect(defaults.last.avatarPath, isNull);
      final callback = steamAccountOptions(
        accounts: [account],
        avatarPath: (value) => 'D:\\App\\${value.accountName}.jpg',
      );
      expect(callback.single.avatarPath, r'D:\App\alice.jpg');
      expect(account.avatarPath, r'D:\Steam\config\avatarcache\alice.png');
    },
  );

  testWidgets(
    'selector and account sheet use cached images while selecting and cancelling',
    (tester) async {
      late Directory fixture;
      late File aliceImage;
      late File bobImage;
      await tester.runAsync(() async {
        final parent = Directory(
          p.join(
            Directory.current.path,
            '.temp',
            'account-picker-avatar-tests',
          ),
        );
        await parent.create(recursive: true);
        fixture = await parent.createTemp('case-');
        aliceImage = File(p.join(fixture.path, 'alice.png'));
        bobImage = File(p.join(fixture.path, 'bob.jpg'));
        await aliceImage.writeAsBytes(_png);
        await bobImage.writeAsBytes(_jpeg);
      });
      addTearDown(() async {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        await fixture.delete(recursive: true);
      });
      final accounts = steamAccountOptions(
        accounts: [
          SteamLocalAccount(
            steamId: '76561197960265770',
            accountName: 'alice',
            personaName: 'Alice',
            avatarPath: aliceImage.path,
          ),
          SteamLocalAccount(
            steamId: '76561197960265771',
            accountName: 'bob',
            personaName: 'Bob',
            avatarPath: bobImage.path,
          ),
        ],
      );
      var selected = '42';
      final selections = <String>[];
      await tester.pumpWidget(
        TestApp(
          theme: buildAppTheme(),
          home: const TestPage(child: SizedBox.shrink()),
        ),
      );
      await tester.runAsync(() async {
        final context = tester.element(find.byType(TestPage));
        await precacheImage(
          FileImage(aliceImage),
          context,
        ).timeout(const Duration(seconds: 5));
        await precacheImage(
          FileImage(bobImage),
          context,
        ).timeout(const Duration(seconds: 5));
      });
      await tester.pumpWidget(
        TestApp(
          theme: buildAppTheme(),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: TestPage(
            child: StatefulBuilder(
              builder: (context, setState) => SteamAccountSelectorButton(
                accounts: accounts,
                selectedId: selected,
                onSelected: (value) {
                  selections.add(value);
                  setState(() => selected = value);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      void expectImage(Finder parent, String path) {
        final avatar = find.descendant(
          of: parent,
          matching: find.byType(SteamAvatar),
        );
        expect(avatar, findsOneWidget);
        expect(tester.widget<SteamAvatar>(avatar).path, path);
        final image = tester.widget<Image>(
          find.descendant(of: avatar, matching: find.byType(Image)),
        );
        expect(image.image, isA<FileImage>());
        expect((image.image as FileImage).file.path, path);
        final raw = find.descendant(
          of: avatar,
          matching: find.byType(RawImage),
        );
        expect(raw, findsOneWidget);
        expect(tester.widget<RawImage>(raw).image, isNotNull);
      }

      expectImage(find.byType(SteamAccountSelectorButton), aliceImage.path);
      await tester.tap(find.byType(SteamAccountSelectorButton));
      await tester.pumpAndSettle();
      expectImage(
        find.byKey(const ValueKey('steam-account-option-42')),
        aliceImage.path,
      );
      expectImage(
        find.byKey(const ValueKey('steam-account-option-43')),
        bobImage.path,
      );
      await tester.tap(find.byKey(const ValueKey('steam-account-option-43')));
      await tester.pumpAndSettle();
      expect(selected, '43');
      expectImage(find.byType(SteamAccountSelectorButton), bobImage.path);
      await tester.tap(find.byType(SteamAccountSelectorButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
      await tester.pumpAndSettle();
      expect(selected, '43');
      expect(selections, ['43']);
      expectImage(find.byType(SteamAccountSelectorButton), bobImage.path);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('account picker searches identities and preserves cancellation', (
    tester,
  ) async {
    String? selected = '42';
    final accounts = [
      for (var i = 42; i < 50; i++)
        SteamAccountOption(
          id: '$i',
          name: 'Persona $i',
          accountName: 'login$i',
          steamId: '${76561197960265728 + i}',
        ),
    ];
    await tester.pumpWidget(
      TestApp(
        theme: buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: TestPage(
          child: StatefulBuilder(
            builder: (context, setState) => SteamAccountSelectorButton(
              accounts: accounts,
              selectedId: selected,
              allowAll: true,
              onSelected: (id) => setState(() => selected = id),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(SteamAccountSelectorButton));
    await tester.pumpAndSettle();
    expect(find.text('All accounts'), findsOneWidget);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'login43');
    await tester.pumpAndSettle();
    expect(find.text('Persona 43'), findsOneWidget);
    expect(find.text('Persona 42'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('steam-account-option-43')));
    await tester.pumpAndSettle();
    expect(selected, '43');
    expect(
      find.byKey(const ValueKey('steam-account-avatar-43')),
      findsOneWidget,
    );

    await tester.tap(find.byType(SteamAccountSelectorButton));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(flapp.SideSheetScaffold))).pop();
    await tester.pumpAndSettle();
    expect(selected, '43');

    await tester.tap(find.byType(SteamAccountSelectorButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All accounts'));
    await tester.pumpAndSettle();
    expect(selected, '');
    expect(tester.takeException(), isNull);
  });
}
