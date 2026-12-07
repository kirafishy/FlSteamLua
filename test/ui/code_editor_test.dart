import 'package:code_forge/code_forge.dart';
import 'package:fl_steam_lua/features/content_sources/content_sources_page.dart';
import 'package:fl_steam_lua/ui/context.dart';
import 'package:fl_steam_lua/ui/goo.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/surface.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_highlight/languages/lua.dart';

void main() {
  testWidgets(
    'mouse text selection stays inside a pushed editor route',
    (tester) async {
      await tester.runAsync(CustomIcons.loadAllCustomFonts);
      final script = List.filled(
        40,
        'local value = "abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz0123456789"',
      ).join('\n');
      late ui.CodeEditorController controller;
      final navigatorKey = GlobalKey<NavigatorState>();
      late PageRoute<void> editorRoute;
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      try {
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            theme: ui.buildAppTheme(),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    editorRoute =
                        ui.buildAppPageRoute<void>(
                              builder: (_) =>
                                  DynamicSubscriptionScriptPage(script: script),
                            )
                            as PageRoute<void>;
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
        final editor = find.byType(ui.CommonCodeEditor);
        controller = tester.widget<ui.CommonCodeEditor>(editor).controller;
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
              reason:
                  'Dragging selected text must not start route back motion.',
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
          expect(find.byType(ui.CommonCodeEditor), findsOneWidget);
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
        final searchPosition =
            tester.getTopLeft(search) + const Offset(200, 22);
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
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(DynamicSubscriptionScriptPage), findsNothing);
        expect(find.text('Open editor'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'search and replace cursors blink while focused and idle off focus',
    (tester) async {
      await tester.runAsync(CustomIcons.loadAllCustomFonts);
      final controller = ui.CodeEditorController()..text = 'addappid(10)';
      final outsideFocus = FocusNode();
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: ui.buildAppTheme().copyWith(
              platform: TargetPlatform.windows,
            ),
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: ui.CommonScaffold(
              title: 'Editor',
              body: Column(
                children: [
                  Expanded(
                    child: ui.CommonCodeEditor(
                      controller: controller,
                      language: ui.CodeEditorLanguage.lua,
                    ),
                  ),
                  Focus(
                    focusNode: outsideFocus,
                    child: const SizedBox(height: 1),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        controller.search();
        await tester.pump();

        Future<void> expectBlinkingCursor(Finder input) async {
          final textField = find.descendant(
            of: input,
            matching: find.byType(TextField),
          );
          await tester.tap(textField);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          final editable = find.descendant(
            of: input,
            matching: find.byType(EditableText),
          );
          final state = tester.state<EditableTextState>(editable);
          expect(state.widget.controller.text, isEmpty);
          expect(state.widget.focusNode.hasFocus, isTrue);
          expect(state.widget.showCursor, isTrue);
          expect(
            state.renderEditable.showCursor.value,
            isTrue,
            reason: 'A focused empty input must paint its caret.',
          );
          final visibleStates = <bool>{state.cursorCurrentlyVisible};
          for (var frame = 0; frame < 2; frame++) {
            await tester.pump(state.cursorBlinkInterval);
            visibleStates.add(state.cursorCurrentlyVisible);
          }
          expect(visibleStates, {true, false});
        }

        final searchInput = find.byKey(const ValueKey('code-editor-find'));
        await expectBlinkingCursor(searchInput);
        final l10n = tester.element(searchInput).l10n;
        final matchCase = find.byTooltip(l10n.editorMatchCase);
        final optionBox = tester.renderObject<RenderBox>(matchCase);
        final restingBounds = ui.ElasticPress.paintBoundsOf(optionBox);
        final press = await tester.startGesture(
          tester.getCenter(matchCase),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        await press.moveBy(const Offset(35, 8));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        final draggedBounds = ui.ElasticPress.paintBoundsOf(optionBox);
        expect(draggedBounds.width, greaterThan(restingBounds.width));
        expect(draggedBounds.center.dx, greaterThan(restingBounds.center.dx));
        await press.up();
        await press.removePointer();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final releasedBounds = ui.ElasticPress.paintBoundsOf(optionBox);
        expect(releasedBounds.left, closeTo(restingBounds.left, .1));
        expect(releasedBounds.width, closeTo(restingBounds.width, .1));

        await tester.tap(find.byTooltip(l10n.editorReplace));
        await tester.pump();
        final replaceInput = find.byKey(const ValueKey('code-editor-replace'));
        await expectBlinkingCursor(replaceInput);

        outsideFocus.requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        outsideFocus.dispose();
      }
    },
  );

  testWidgets('code editor finds, replaces and undoes document changes', (
    tester,
  ) async {
    await tester.runAsync(CustomIcons.loadAllCustomFonts);
    final controller = ui.CodeEditorController()
      ..text = 'addappid(10)\naddappid(20)';
    await tester.binding.setSurfaceSize(const Size(620, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: ui.CommonScaffold(
          title: 'Editor',
          body: ui.CommonCodeEditor(
            controller: controller,
            language: ui.CodeEditorLanguage.lua,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final code = tester.widget<CodeForge>(find.byType(CodeForge));
    expect(code.language, same(langLua));
    expect(code.enableGutter, isTrue);
    expect(code.innerPadding!.top, ui.pageToolbarHeight);
    expect(find.byType(TextField), findsNothing);

    controller.search();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final findInput = find.byKey(const ValueKey('code-editor-find'));
    final findPanel = find.byKey(const ValueKey('code-editor-find-panel'));
    final inputPane = find.ancestor(
      of: findInput,
      matching: find.byType(GooPane),
    );
    expect(inputPane, findsOneWidget);
    expect(tester.getRect(inputPane), tester.getRect(findInput));
    expect(tester.getSize(inputPane).height, 44);
    expect(tester.getSize(inputPane).width, greaterThan(300));
    expect(
      find.descendant(of: findInput, matching: find.byType(GooPane)),
      findsNothing,
      reason: 'Inline search options share the full input background.',
    );
    final fieldContext = tester.element(findInput);
    expect(
      tester.widget<GooSurface>(find.byType(GooSurface)).color,
      fieldContext.raisedSurfaceLevel.colorOf(fieldContext.colorScheme),
    );
    expect(find.byKey(const ValueKey('code-editor-replace')), findsNothing);
    expect(tester.getSize(findPanel).height, ui.pageToolbarHeight + 60);

    await tester.tap(find.byTooltip(fieldContext.l10n.editorReplace));
    await tester.pump();
    final replaceInput = find.byKey(const ValueKey('code-editor-replace'));
    expect(replaceInput, findsOneWidget);
    expect(tester.getSize(replaceInput).height, 44);
    expect(
      tester.getRect(replaceInput).top - tester.getRect(findInput).bottom,
      8,
    );
    expect(tester.getSize(findPanel).height, ui.pageToolbarHeight + 112);
    await tester.enterText(
      find.descendant(of: findInput, matching: find.byType(TextField)),
      'addappid',
    );
    await tester.enterText(
      find.descendant(of: replaceInput, matching: find.byType(TextField)),
      'addtoken',
    );
    await tester.tap(find.byKey(const ValueKey('code-editor-replace-all')));
    await tester.pump();
    expect(controller.text, 'addtoken(10)\naddtoken(20)');

    final context = tester.element(find.byType(ui.CommonCodeEditor));
    controller.menuItems(context, enabled: true).first.onPressed!();
    await tester.pump();
    expect(controller.text, 'addappid(10)\naddappid(20)');
    controller.menuItems(context, enabled: true)[1].onPressed!();
    await tester.pump();
    expect(controller.text, 'addtoken(10)\naddtoken(20)');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
