import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  Widget app(
    flapp.AppBarSearchState? searchState, {
    List<List<Widget>>? actionGroups,
    Widget Function(List<Widget> actions)? actionGroupBuilder,
    Widget body = const SizedBox.expand(),
  }) => TestApp(
    theme: ThemeData(),
    locale: const Locale('en'),
    home: flapp.AppScaffold(
      title: 'Patches',
      searchState: searchState,
      actionGroups: actionGroups,
      actionGroupBuilder: actionGroupBuilder,
      body: body,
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

  void expectQueryField(WidgetTester tester, String query) {
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, query);
    expect(tester.getSize(field).width, greaterThan(200));
  }

  void expectVisibleQuery(WidgetTester tester, String query) {
    expectQueryField(tester, query);
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
  }

  testWidgets(
    'an action beside search keeps an empty search open when it takes focus',
    (tester) async {
      final actionFocus = FocusNode();
      addTearDown(actionFocus.dispose);
      var presses = 0;
      await tester.pumpWidget(
        app(
          flapp.AppBarSearchState(onSearch: (_) {}),
          actionGroups: [
            [
              Focus(
                focusNode: actionFocus,
                child: IconButton(
                  key: const ValueKey('refresh'),
                  tooltip: 'Refresh',
                  onPressed: () {
                    presses++;
                    actionFocus.requestFocus();
                  },
                  icon: const SizedBox.square(dimension: 20),
                ),
              ),
            ],
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      final queryField = tester.widget<TextField>(find.byType(TextField));
      expect(queryField.focusNode!.hasFocus, isTrue);

      await tester.tap(
        find.byKey(const ValueKey('refresh')).last,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(presses, 1);
      expectVisibleQuery(tester, '');
    },
  );

  testWidgets(
    'an ActionButtonGroup action keeps an empty search open when it takes focus',
    (tester) async {
      final actionFocus = FocusNode();
      addTearDown(actionFocus.dispose);
      var presses = 0;
      await tester.pumpWidget(
        app(
          flapp.AppBarSearchState(onSearch: (_) {}),
          actionGroups: [
            [
              Focus(
                focusNode: actionFocus,
                child: flapp.ActionButton(
                  key: const ValueKey('refresh'),
                  label: 'Refresh',
                  onPressed: () {
                    presses++;
                    actionFocus.requestFocus();
                  },
                ),
              ),
            ],
          ],
          actionGroupBuilder: (actions) =>
              flapp.ActionButtonGroup(children: actions),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      final queryField = tester.widget<TextField>(find.byType(TextField));
      expect(queryField.focusNode!.hasFocus, isTrue);

      await tester.tap(
        find.byKey(const ValueKey('refresh')).last,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(presses, 1);
      expectVisibleQuery(tester, '');
    },
  );

  testWidgets(
    'a PopupAnchor menu beside empty search preserves it after closing',
    (tester) async {
      const menuKey = ValueKey('category-menu');
      var picks = 0;
      await tester.pumpWidget(
        app(
          flapp.AppBarSearchState(onSearch: (_) {}),
          actionGroups: [
            [
              PopupAnchor(
                key: menuKey,
                targetBuilder: (open) => flapp.DashboardIconButton(
                  key: const ValueKey('category-menu-target'),
                  glyph: flapp.AppGlyphs.sort,
                  tooltip: 'Category',
                  onPressed: open,
                ),
                popupBuilder: (_) => PopupMenu(
                  items: [
                    PopupMenuItem(label: 'All', onPressed: () => picks++),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      expectQueryField(tester, '');

      await tester.tap(
        find.byKey(const ValueKey('category-menu-target')).last,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenu), findsOneWidget);
      expectQueryField(tester, '');

      await tester.tap(find.text('All'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();

      expect(picks, 1);
      expect(find.byType(PopupMenu), findsNothing);
      expectVisibleQuery(tester, '');
    },
  );

  testWidgets(
    'focus moving outside the search group still collapses an empty search',
    (tester) async {
      final actionFocus = FocusNode();
      addTearDown(actionFocus.dispose);
      var presses = 0;
      await tester.pumpWidget(
        app(
          flapp.AppBarSearchState(onSearch: (_) {}),
          body: Center(
            child: Focus(
              focusNode: actionFocus,
              child: IconButton(
                key: const ValueKey('outside-action'),
                tooltip: 'Outside action',
                onPressed: () {
                  presses++;
                  actionFocus.requestFocus();
                },
                icon: const SizedBox.square(dimension: 20),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );

      await tester.tap(
        find.byKey(const ValueKey('outside-action')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(presses, 1);
      expect(find.byType(TextField), findsNothing);
      expect(
        find.byKey(const ValueKey('toolbar-search-button')).hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a non-empty query stays open when a search-group action takes focus',
    (tester) async {
      final actionFocus = FocusNode();
      addTearDown(actionFocus.dispose);
      var presses = 0;
      await tester.pumpWidget(
        app(
          flapp.AppBarSearchState(onSearch: (_) {}),
          actionGroups: [
            [
              Focus(
                focusNode: actionFocus,
                child: IconButton(
                  key: const ValueKey('refresh'),
                  tooltip: 'Refresh',
                  onPressed: () {
                    presses++;
                    actionFocus.requestFocus();
                  },
                  icon: const SizedBox.square(dimension: 20),
                ),
              ),
            ],
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toolbar-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Game');

      await tester.tap(
        find.byKey(const ValueKey('refresh')).last,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(presses, 1);
      expectVisibleQuery(tester, 'Game');
    },
  );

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
