import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  Widget app(flapp.AppBarSearchState? searchState) => TestApp(
    theme: ThemeData(),
    locale: const Locale('en'),
    home: flapp.AppScaffold(
      title: 'Patches',
      searchState: searchState,
      body: const SizedBox.expand(),
    ),
  );

  testWidgets('trailing toolbar actions retain the surrounding glass pane', (
    tester,
  ) async {
    const saveKey = ValueKey('save');
    await tester.pumpWidget(
      TestApp(
        theme: ThemeData(),
        home: LiquidGlassScope(
          enabled: true,
          child: flapp.AppScaffold(
            title: 'Editor',
            trailingAction: IconButton(
              key: saveKey,
              onPressed: null,
              icon: const Text('Save'),
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(saveKey),
        matching: find.byType(LiquidGlass),
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byKey(saveKey)),
      Size.square(TonalButtonSize.bar.button),
    );
    expect(tester.takeException(), isNull);
  });

  void expectVisibleQuery(WidgetTester tester, String query) {
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, query);
    expect(field.hitTestable(), findsOneWidget);
    expect(tester.getSize(field).width, greaterThan(200));
  }

  testWidgets('an initial search query is visible in the expanded toolbar', (
    tester,
  ) async {
    final searched = <String>[];
    await tester.pumpWidget(
      app(
        flapp.AppBarSearchState(
          onSearch: searched.add,
          query: 'Risk of Rain 2',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expectVisibleQuery(tester, 'Risk of Rain 2');
    expect(searched, isEmpty);
  });

  testWidgets('an external query opens search and clearQuery closes it', (
    tester,
  ) async {
    final searched = <String>[];
    final initial = flapp.AppBarSearchState(onSearch: searched.add);
    await tester.pumpWidget(app(initial));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);

    final resolved = initial.copyWith(query: 'Canonical game');
    await tester.pumpWidget(app(resolved));
    await tester.pumpAndSettle();
    expectVisibleQuery(tester, 'Canonical game');

    await tester.pumpWidget(app(resolved.copyWith(clearQuery: true)));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(
      find.byKey(const ValueKey('toolbar-search-button')).hitTestable(),
      findsOneWidget,
    );
    expect(searched, isEmpty);
  });

  testWidgets(
    'manual input survives parent rebuild and uses the new callback',
    (tester) async {
      final firstSearches = <String>[];
      final nextSearches = <String>[];
      final initial = flapp.AppBarSearchState(onSearch: firstSearches.add);
      await tester.pumpWidget(app(initial));
      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'My custom query');

      await tester.pumpWidget(
        app(flapp.AppBarSearchState(onSearch: nextSearches.add)),
      );
      await tester.pumpAndSettle();
      expectVisibleQuery(tester, 'My custom query');
      await tester.enterText(find.byType(TextField), 'My revised query');
      expect(firstSearches, ['My custom query']);
      expect(nextSearches, ['My revised query']);
    },
  );

  testWidgets(
    'an explicit new query replaces a manually edited initial query',
    (tester) async {
      final searched = <String>[];
      final initial = flapp.AppBarSearchState(
        onSearch: searched.add,
        query: 'First game',
      );
      await tester.pumpWidget(app(initial));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Manual term');

      await tester.pumpWidget(app(initial));
      await tester.pumpAndSettle();
      expectVisibleQuery(tester, 'Manual term');

      await tester.pumpWidget(app(initial.copyWith(query: 'Second game')));
      await tester.pumpAndSettle();
      expectVisibleQuery(tester, 'Second game');
      expect(searched, ['Manual term']);
    },
  );
}
