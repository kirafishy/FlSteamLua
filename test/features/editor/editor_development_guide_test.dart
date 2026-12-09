import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/features/editor/editor_development_guide.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/prism_test_app.dart';

void main() {
  for (final language in ['zh', 'en']) {
    for (final kind in EditorGuideKind.values) {
      testWidgets('loads the $language ${kind.name} bundled guide', (
        tester,
      ) async {
        final subject = switch (kind) {
          EditorGuideKind.lua => 'lua',
          EditorGuideKind.contentSource => 'content_source',
          EditorGuideKind.subscriptionUrl => 'subscription_url',
        };
        final asset = 'docs/editor_${subject}_$language.md';
        final document = await rootBundle.loadString(asset);
        expect(document, isNotEmpty);
        await tester.pumpWidget(
          TestApp(
            locale: Locale(language),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationsDelegates,
            theme: appui.buildAppTheme(),
            home: Builder(
              builder: (context) => TestPage(
                child: TextButton(
                  onPressed: () =>
                      showEditorDevelopmentGuide(context, kind: kind),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.byType(flapp.SideSheetScaffold), findsOneWidget);
        final markdown = tester.widget<flapp.FlappMarkdown>(
          find.byType(flapp.FlappMarkdown),
        );
        expect(markdown.data, document);
        expect(
          find.descendant(
            of: find.byType(flapp.FlappMarkdown),
            matching: find.byType(ui.SelectionArea),
          ),
          findsOneWidget,
        );
        expect(
          find.text(language == 'zh' ? '开发说明' : 'Development guide'),
          findsOneWidget,
        );
        final scroll = tester.widget<SingleChildScrollView>(
          find.byKey(const ValueKey('editor-development-guide-scroll')),
        );
        expect(scroll.controller, isNotNull);
        expect(scroll.controller!.position.maxScrollExtent, greaterThan(0));
        final fade = find.byKey(const ValueKey('side-sheet-bottom-fade'));
        expect(fade, findsOneWidget);
        expect(
          tester.widget<flapp.FadeEdge>(fade).side,
          flapp.FadeEdgeSide.bottom,
        );
        expect(
          find.descendant(of: fade, matching: find.byType(ui.Scrollbar)),
          findsOneWidget,
        );
        final viewport = tester.getRect(
          find.byKey(const ValueKey('editor-development-guide-scroll')),
        );
        final sheet = tester.getRect(find.byType(flapp.SideSheetScaffold));
        expect(viewport.top, sheet.top);
        expect(viewport.bottom, sheet.bottom);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
        await tester.pumpAndSettle();
        expect(find.byType(flapp.SideSheetScaffold), findsNothing);
      });
    }
  }
}
