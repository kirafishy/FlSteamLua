import 'dart:async';

import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flapp_ui/code_forge_presentation.dart';
import 'package:flapp_ui/palette.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as ui;

import '../helpers/prism_test_app.dart';

Future<Completer<Color?>> _openPicker(
  WidgetTester tester, {
  String language = 'en',
}) async {
  tester.view.physicalSize = const Size(1000, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final result = Completer<Color?>();
  await tester.pumpWidget(
    TestApp(
      theme: appui.buildAppTheme(),
      locale: Locale(language),
      localizationsDelegates: appLocalizationsDelegates,
      home: TestPage(
        child: Center(
          child: Builder(
            builder: (context) => ui.TextButton(
              key: const ValueKey('open-color-picker'),
              onPressed: () async {
                result.complete(
                  await const FlappCodeForgePresentation().pickColor(
                    context,
                    initialColor: const Color(0x40112233),
                  ),
                );
              },
              child: const Text('Pick color'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-color-picker')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return result;
}

Finder _hexField() => find.descendant(
  of: find.byType(HexColorField),
  matching: find.byType(ui.TextField),
);

void main() {
  testWidgets('color picker confirms palette, hex and alpha edits', (
    tester,
  ) async {
    final result = await _openPicker(tester);
    final labels = localizationsFor('en');
    expect(find.byType(ui.AlertDialog), findsOneWidget);
    expect(find.text(labels.color), findsOneWidget);
    expect(find.byType(Palette), findsOneWidget);
    expect(tester.widget<ui.TextField>(_hexField()).controller!.text, '112233');
    expect(
      tester.widget<ui.Slider>(find.byType(ui.Slider)).value,
      closeTo(64 / 255, 0.0001),
    );

    final palette = tester.getRect(find.byType(Palette));
    await tester.tapAt(
      Offset(
        palette.left + palette.width * 0.2,
        palette.bottom - palette.height * 0.1,
      ),
    );
    await tester.pump();
    expect(
      tester.widget<ui.TextField>(_hexField()).controller!.text,
      isNot('112233'),
    );

    await tester.enterText(_hexField(), 'AABBCC');
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(ui.Slider)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.widget<ui.Slider>(find.byType(ui.Slider)).value,
      closeTo(0.5, 0.0001),
    );
    expect(find.text('${labels.opacity} 50%'), findsOneWidget);
    expect(result.isCompleted, isFalse);

    await tester.tap(find.text(labels.confirm));
    await tester.pumpAndSettle();
    expect(result.isCompleted, isTrue);
    expect((await result.future)!.toARGB32(), 0x80AABBCC);
    expect(find.byType(ui.AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('localized color picker cancels edited values', (tester) async {
    final result = await _openPicker(tester, language: 'zh');
    final labels = localizationsFor('zh');
    expect(find.text(labels.color), findsOneWidget);
    await tester.enterText(_hexField(), 'ABCDEF');
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(ui.Slider)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(labels.cancel));
    await tester.pumpAndSettle();
    expect(result.isCompleted, isTrue);
    expect(await result.future, isNull);
    expect(find.byType(ui.AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
