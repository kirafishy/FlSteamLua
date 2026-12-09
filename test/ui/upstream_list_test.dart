// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;

Widget _host(
  Widget child, {
  TextDirection direction = TextDirection.ltr,
  double scale = 1,
}) => MaterialApp(
  theme: ui.buildAppTheme(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Directionality(
        textDirection: direction,
        child: Center(
          child: SizedBox(
            width: 320,
            child: Column(mainAxisSize: MainAxisSize.min, children: [child]),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('long trailing value keeps the title visible in $direction', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const ui.DecorationListItem(
            title: Text('Cloud repository', key: ValueKey('title')),
            trailing: Text(
              'huanyuejue/OpenSteamTool/a/very/long/repository/name',
              key: ValueKey('trailing'),
            ),
          ),
          direction: direction,
          scale: 1.5,
        ),
      );
      final title = tester.getRect(find.byKey(const ValueKey('title')));
      final trailing = tester.getRect(find.byKey(const ValueKey('trailing')));
      expect(title.width, greaterThanOrEqualTo(136));
      expect(trailing.width, lessThanOrEqualTo(136));
      if (direction == TextDirection.ltr) {
        expect(title.right, lessThanOrEqualTo(trailing.left - 15.9));
      } else {
        expect(trailing.right, lessThanOrEqualTo(title.left - 15.9));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('row measures a LayoutBuilder title beside a long value', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        ui.DecorationListItem(
          title: LayoutBuilder(
            builder: (_, constraints) => Text(
              'Repository',
              key: const ValueKey('layout-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: const Text('a long repository value that must truncate'),
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('layout-title'))).width,
      greaterThan(100),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('group header caption shares the action center and atTop inset', (
    tester,
  ) async {
    var presses = 0;
    await tester.pumpWidget(
      _host(
        ui.ListHeader(
          title: 'Sources',
          caption: 'Three configured sources',
          atTop: true,
          actions: [
            ui.TonalButton(
              key: const ValueKey('header-action'),
              onPressed: () => presses++,
              label: 'Add',
            ),
          ],
        ),
      ),
    );
    final header = tester.getRect(find.byType(ui.ListHeader));
    final title = tester.getRect(find.text('Sources'));
    final caption = tester.getRect(find.text('Three configured sources'));
    final action = tester.getRect(find.byKey(const ValueKey('header-action')));
    expect(title.top, closeTo(header.top, .01));
    expect(caption.top, greaterThan(title.bottom));
    expect(action.center.dy, closeTo((title.top + caption.bottom) / 2, .01));
    await tester.tap(find.text('Add'));
    expect(presses, 1);
    expect(tester.takeException(), isNull);
  });
}
