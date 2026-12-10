import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/features/patching/steamless_config_sheet.dart';
import 'package:fl_steam_lua/features/patching/steamless_options.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

const _executable = r'D:\Games\Fixture game\Game.exe';

Finder _key(String name) => find.byKey(ValueKey(name));

Finder _option(String name) => find.descendant(
  of: _key('steamless-config-$name'),
  matching: find.byType(ui.Switch),
);

void main() {
  Future<void> open(
    WidgetTester tester, {
    required SteamlessOptions options,
    required ValueChanged<SteamlessOptions?> onClosed,
    Size size = const Size(1280, 1000),
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        theme: appui.buildAppTheme(),
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: TestPage(
          child: Center(
            child: TextButton(
              key: const ValueKey('open-steamless-config'),
              onPressed: () async => onClosed(
                await showSteamlessConfiguration(
                  tester.element(_key('open-steamless-config')),
                  executable: _executable,
                  options: options,
                ),
              ),
              child: const Text('Open Steamless configuration'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(_key('open-steamless-config'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'cancelling unpack options returns null and keeps the supplied values intact',
    (tester) async {
      const original = SteamlessOptions(keepStub: true, realign: true);
      var closed = false;
      SteamlessOptions? result = original;
      await open(
        tester,
        options: original,
        onClosed: (value) {
          closed = true;
          result = value;
        },
      );
      expect(tester.widget<ui.Switch>(_option('keep-stub')).value, isTrue);
      expect(tester.widget<ui.Switch>(_option('realign')).value, isTrue);
      await tester.tap(_option('realign'));
      await tester.pumpAndSettle();
      await tester.tap(_key('form-side-sheet-cancel'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);
      expect(original.keepStub, isTrue);
      expect(original.realign, isTrue);
      expect(find.byType(SteamlessConfigSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'unpack option help stays hidden until its shared info target is tapped',
    (tester) async {
      var closed = false;
      await open(
        tester,
        options: const SteamlessOptions(),
        onClosed: (_) => closed = true,
      );
      final row = _key('steamless-config-keep-bind');
      final texts = tester.element(row).l10n;
      final info = find.descendant(of: row, matching: find.byType(ui.Tooltip));
      expect(info, findsOneWidget);
      expect(
        tester.widget<ui.Tooltip>(info).message,
        texts.steamlessKeepBindHelp,
      );
      expect(find.text(texts.steamlessKeepBindHelp), findsNothing);
      await tester.tap(info);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(texts.steamlessKeepBindHelp), findsOneWidget);
      expect(tester.widget<ui.Switch>(_option('keep-bind')).value, isTrue);
      expect(closed, isFalse);
      RawTooltip.dismissAllToolTips();
      await tester.pumpAndSettle();
      await tester.tap(_key('form-side-sheet-cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
