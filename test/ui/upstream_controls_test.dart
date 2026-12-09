// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:fl_steam_lua/ui/localization.dart';

void main() {
  Widget host(Widget child, {TextDirection direction = TextDirection.ltr}) =>
      MaterialApp(
        theme: ui.buildAppTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Directionality(
            textDirection: direction,
            child: Center(child: child),
          ),
        ),
      );

  testWidgets('sized segmented control follows label widths and RTL', (
    tester,
  ) async {
    final value = ValueNotifier(0);
    addTearDown(value.dispose);
    Widget control() => ValueListenableBuilder<int>(
      valueListenable: value,
      builder: (_, selected, _) => ui.SegmentedControl<int>(
        segments: const [(0, 'A'), (1, 'A longer label')],
        size: ui.TonalButtonSize.compact,
        value: selected,
        onChanged: (next) => value.value = next,
      ),
    );
    await tester.pumpWidget(host(control(), direction: TextDirection.rtl));
    final segmented = find.byType(ui.SegmentedControl<int>);
    expect(tester.getSize(segmented).height, 32);
    final taps = find.descendant(of: segmented, matching: find.byType(InkWell));
    final first = tester.getRect(taps.at(0));
    final second = tester.getRect(taps.at(1));
    expect(second.width, greaterThan(first.width));
    expect(first.left, greaterThan(second.left));
    await tester.tap(find.text('A longer label'));
    await tester.pumpAndSettle();
    expect(value.value, 1);
    final thumb = find.descendant(
      of: segmented,
      matching: find.byType(FractionallySizedBox),
    );
    expect(tester.getRect(thumb).left, closeTo(second.left, .01));
    expect(tester.getSize(thumb).width, closeTo(second.width, .01));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'stretched segmented control keeps equal shares and button height',
    (tester) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 300,
            child: ui.SegmentedControl<int>(
              segments: const [(0, 'A'), (1, 'Longer')],
              value: 0,
              onChanged: (_) {},
              size: ui.TonalButtonSize.section,
              stretches: true,
            ),
          ),
        ),
      );
      final segmented = find.byType(ui.SegmentedControl<int>);
      expect(tester.getSize(segmented), const Size(300, 36));
      final taps = find.descendant(
        of: segmented,
        matching: find.byType(InkWell),
      );
      expect(tester.getSize(taps.at(0)), tester.getSize(taps.at(1)));
    },
  );

  testWidgets('search limits external input and keeps clear feedback', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changes = <String>[];
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 400,
          child: ui.SearchField(controller: controller, onChanged: changes.add),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'a' * 300);
    expect(controller.text.length, 256);
    expect(changes.last.length, 256);
    await tester.pump();
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(controller.text, isEmpty);
    expect(changes.last, isEmpty);
  });

  testWidgets('switch tap and drag settle without Material ink', (
    tester,
  ) async {
    final value = ValueNotifier(false);
    addTearDown(value.dispose);
    await tester.pumpWidget(
      host(
        ValueListenableBuilder<bool>(
          valueListenable: value,
          builder: (_, selected, _) => ui.CommonSwitch(
            value: selected,
            onChanged: (next) => value.value = next,
          ),
        ),
      ),
    );
    final control = find.byType(ui.CommonSwitch);
    expect(
      find.descendant(of: control, matching: find.byType(InkResponse)),
      findsNothing,
    );
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(value.value, isTrue);
    final drag = await tester.startGesture(tester.getCenter(control));
    await drag.moveBy(const Offset(-20, 0));
    await drag.moveBy(const Offset(-20, 0));
    await drag.up();
    await tester.pumpAndSettle();
    expect(value.value, isFalse);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(value.value, isTrue);
    expect(tester.takeException(), isNull);
  });
}
