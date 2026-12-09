import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/features/patching/steamless_config_sheet.dart';
import 'package:fl_steam_lua/features/patching/steamless_options.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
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
    'official unpack options return the edited draft only after header confirmation',
    (tester) async {
      const original = SteamlessOptions();
      var closed = false;
      SteamlessOptions? result;
      await open(
        tester,
        options: original,
        onClosed: (value) {
          closed = true;
          result = value;
        },
      );

      expect(find.byType(flapp.FormSideSheet), findsOneWidget);
      expect(find.byType(ui.Switch), findsNWidgets(5));
      expect(find.text(_executable), findsOneWidget);
      final sheet = tester.getRect(find.byType(flapp.SideSheetScaffold));
      final confirm = _key('form-side-sheet-save');
      final cancel = _key('form-side-sheet-cancel');
      for (final action in [confirm, cancel]) {
        final bounds = tester.getRect(action);
        expect(bounds.top, greaterThanOrEqualTo(sheet.top));
        expect(
          bounds.bottom,
          lessThanOrEqualTo(sheet.top + flapp.SideSheetScaffold.headerHeight),
        );
      }
      final texts = tester.element(confirm).l10n;
      expect(
        tester.widget<flapp.SideSheetHeaderButton>(confirm).tooltip,
        texts.steamlessStartUnpack,
      );
      for (final (name, value) in [
        ('keep-bind', true),
        ('keep-stub', false),
        ('realign', false),
        ('checksum', false),
        ('experimental', false),
      ]) {
        expect(tester.widget<ui.Switch>(_option(name)).value, value);
        await tester.ensureVisible(_key('steamless-config-$name'));
        await tester.tap(_option(name));
        await tester.pumpAndSettle();
        expect(tester.widget<ui.Switch>(_option(name)).value, !value);
      }
      expect(closed, isFalse);
      expect(original.keepBind, isTrue);
      expect(original.keepStub, isFalse);
      expect(original.realign, isFalse);
      expect(original.recalculateChecksum, isFalse);
      expect(original.experimental, isFalse);

      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNotNull);
      expect(result!.keepBind, isFalse);
      expect(result!.keepStub, isTrue);
      expect(result!.realign, isTrue);
      expect(result!.recalculateChecksum, isTrue);
      expect(result!.experimental, isTrue);
      expect(find.byType(SteamlessConfigSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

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
    'narrow large-text options show complete labels beside working switches',
    (tester) async {
      await open(
        tester,
        options: const SteamlessOptions(),
        onClosed: (_) {},
        size: const Size(760, 560),
        textScale: 1.5,
        locale: const Locale('zh'),
      );
      final sheet = tester.getRect(find.byType(flapp.SideSheetScaffold));
      expect(sheet.width, 360);
      expect(
        MediaQuery.textScalerOf(tester.element(_key('steamless-config-sheet')))
            .scale(10),
        15,
      );
      final texts = tester.element(_key('steamless-config-sheet')).l10n;
      for (final (name, label) in [
        ('keep-bind', texts.steamlessKeepBind),
        ('keep-stub', texts.steamlessKeepStub),
        ('realign', texts.steamlessRealign),
        ('checksum', texts.steamlessRecalculateChecksum),
        ('experimental', texts.steamlessExperimental),
      ]) {
        final row = _key('steamless-config-$name');
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final title = find.descendant(of: row, matching: find.text(label));
        expect(title, findsOneWidget);
        final text = tester.widget<Text>(title);
        expect(text.data, label);
        expect(text.maxLines, isNull);
        expect(text.overflow, isNull);
        final paragraph = tester.renderObject<RenderParagraph>(title);
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(paragraph.overflow, isNot(TextOverflow.ellipsis));
        final glyphBounds = [
          for (var index = 0; index < label.length; index++)
            if (label[index].trim().isNotEmpty)
              ...paragraph.getBoxesForSelection(
                TextSelection(baseOffset: index, extentOffset: index + 1),
              ),
        ];
        expect(glyphBounds, isNotEmpty);
        expect(
          glyphBounds.every(
            (bounds) =>
                bounds.left >= -.5 &&
                bounds.top >= -.5 &&
                bounds.right <= paragraph.size.width + .5 &&
                bounds.bottom <= paragraph.size.height + .5,
          ),
          isTrue,
          reason: '$name: paragraph=${paragraph.size}, boxes=$glyphBounds',
        );
        final titleBounds = tester.getRect(title);
        final rowBounds = tester.getRect(row);
        final switchBounds = tester.getRect(_option(name));
        expect(titleBounds.left, greaterThanOrEqualTo(rowBounds.left));
        expect(titleBounds.right, lessThanOrEqualTo(switchBounds.left));
        expect(titleBounds.top, greaterThanOrEqualTo(rowBounds.top));
        expect(titleBounds.bottom, lessThanOrEqualTo(rowBounds.bottom));
        final value = tester.widget<ui.Switch>(_option(name)).value;
        await tester.tap(_option(name));
        await tester.pumpAndSettle();
        expect(tester.widget<ui.Switch>(_option(name)).value, !value);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(_key('form-side-sheet-cancel'));
      await tester.pumpAndSettle();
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
