import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/routes.dart' as appui;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/features/content_sources/content_sources_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

void main() {
  testWidgets('mouse text selection stays inside a pushed editor route', (
    tester,
  ) async {
    final script = List.filled(
      40,
      'local value = "abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz0123456789"',
    ).join('\n');
    late flapp.CodeEditorController controller;
    final navigatorKey = GlobalKey<NavigatorState>();
    late PageRoute<void> editorRoute;
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      await tester.pumpWidget(
        TestApp(
          navigatorKey: navigatorKey,
          theme: appui.buildAppTheme(),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: TestPage(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  editorRoute = appui.buildAppPageRoute<void>(
                    context: context,
                    builder: (_) =>
                        DynamicSubscriptionScriptPage(script: script),
                  ) as PageRoute<void>;
                  Navigator.of(context).push(editorRoute);
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();
      final editor = find.byType(flapp.CommonCodeEditor);
      controller = tester.widget<flapp.CommonCodeEditor>(editor).controller;
      final originalPosition = tester.getTopLeft(editor);

      Future<void> dragSelect(
        Offset start,
        double delta,
        TextSelection Function() selection,
      ) async {
        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        try {
          for (var step = 1; step <= 6; step++) {
            await gesture.moveTo(start + Offset(delta * step / 6, 0));
            await tester.pump(const Duration(milliseconds: 35));
          }
          expect(selection().isCollapsed, isFalse);
          expect(
            editorRoute.animation!.value,
            1.0,
            reason: 'Dragging selected text must not start route back motion.',
          );
          expect(navigatorKey.currentState!.userGestureInProgress, isFalse);
          expect(tester.getTopLeft(editor), originalPosition);
        } finally {
          await gesture.up();
          await gesture.removePointer();
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(editorRoute.isCurrent, isTrue);
        expect(editorRoute.isActive, isTrue);
        expect(find.byType(flapp.CommonCodeEditor), findsOneWidget);
        expect(tester.getTopLeft(editor), originalPosition);
        expect(selection().isCollapsed, isFalse);
      }

      controller.requestFocus();
      await tester.pump();
      final textPosition = tester.getTopLeft(editor) + const Offset(420, 250);
      for (final direction in [1.0, -1.0]) {
        controller.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        await dragSelect(
          textPosition,
          140 * direction,
          () => controller.selection,
        );
      }

      controller.search();
      await tester.pump();
      final search = find.byKey(const ValueKey('code-editor-find'));
      final searchField = find.descendant(
        of: search,
        matching: find.byType(TextField),
      );
      await tester.enterText(
        searchField,
        'abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz',
      );
      await tester.pump();
      final searchController = tester
          .widget<TextField>(searchField)
          .controller!;
      final searchPosition = tester.getTopLeft(search) + const Offset(200, 22);
      for (final direction in [1.0, -1.0]) {
        searchController.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        await dragSelect(
          searchPosition,
          110 * direction,
          () => searchController.selection,
        );
      }
      expect(controller.text, script);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(DynamicSubscriptionScriptPage), findsNothing);
      expect(find.text('Open editor'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
