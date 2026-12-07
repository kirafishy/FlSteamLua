import 'package:fl_steam_lua/features/editor/editor_development_guide.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';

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
          MaterialApp(
            locale: Locale(language),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            theme: ui.buildAppTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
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

        expect(find.byType(ui.SideSheetScaffold), findsOneWidget);
        final markdown = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
        expect(markdown.data, document);
        expect(markdown.selectable, isTrue);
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
        expect(tester.widget<ui.FadeEdge>(fade).side, ui.FadeEdgeSide.bottom);
        expect(
          find.descendant(of: fade, matching: find.byType(ui.CommonScrollBar)),
          findsOneWidget,
        );
        final viewport = tester.getRect(
          find.byKey(const ValueKey('editor-development-guide-scroll')),
        );
        final sheet = tester.getRect(find.byType(ui.SideSheetScaffold));
        expect(viewport.top, sheet.top);
        expect(viewport.bottom, sheet.bottom);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('side-sheet-close')));
        await tester.pumpAndSettle();
        expect(find.byType(ui.SideSheetScaffold), findsNothing);
      });
    }
  }
}
