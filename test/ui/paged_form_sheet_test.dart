import 'package:fl_steam_lua/l10n/app_localizations.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Form extends StatefulWidget {
  const _Form();

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final _name = TextEditingController();
  String _choice = 'Original';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final choice = await Navigator.of(context).push<String>(
      ui.PagedSheetRoute<String>(
        builder: (context) => SizedBox(
          key: const ValueKey('child-page'),
          height: 500,
          child: ui.CommonScaffold(
            title: 'Choices',
            body: ListView(
              padding: const EdgeInsets.only(top: ui.pageContentTopInset),
              children: [
                ui.FormRow(
                  title: 'Choose second',
                  onPressed: () => Navigator.of(context).pop('Second'),
                ),
                ui.FormRow(
                  title: 'Open another form',
                  onPressed: () => ui.showFormSheet<void>(
                    context: context,
                    builder: (context) => ui.FormPage(
                      key: const ValueKey('overlay-form'),
                      title: 'Another form',
                      onSave: () => Navigator.of(context).pop(),
                      children: const [Text('Overlay form body')],
                    ),
                  ),
                ),
                ui.FormRow(
                  title: 'Commit and close sheet',
                  onPressed: () =>
                      ui.closePagedSheet<String>(context, 'Committed'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && choice != null) setState(() => _choice = choice);
  }

  @override
  Widget build(BuildContext context) => ui.FormPage(
    key: const ValueKey('root-form'),
    title: 'Root form',
    onSave: () => Navigator.of(context).pop('${_name.text}:$_choice'),
    children: [
      ui.FormRow(
        title: 'Name',
        trailing: ui.FormRowTextField(
          key: const ValueKey('name-field'),
          controller: _name,
        ),
      ),
      ui.FormRow(
        title: 'Open choices',
        trailing: Text(_choice),
        onPressed: _choose,
      ),
    ],
  );
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    ValueChanged<String?> onResult, {
    Future<void> Function(bool)? onDismiss,
    VoidCallback? onExit,
  }) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => onResult(
                await ui.showPagedFormSheet<String>(
                  context: context,
                  builder: (_) => const _Form(),
                  onDismiss: onDismiss,
                  onExit: onExit,
                ),
              ),
              child: const Text('Open form'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
  }

  testWidgets('child selection retains the form and returns its final result', (
    tester,
  ) async {
    String? result;
    var completed = false;
    await mount(tester, (value) {
      completed = true;
      result = value;
    });
    final root = find.byKey(const ValueKey('root-form'));
    final rootBounds = tester.getRect(root);
    final input = find.descendant(
      of: find.byKey(const ValueKey('name-field')),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(input, 'Keep my input');
    await tester.tap(find.text('Open choices'));
    await tester.pumpAndSettle();
    final child = find.byKey(const ValueKey('child-page'));
    final childBounds = tester.getRect(child);
    expect(ui.isSheetPage(tester.element(child)), isTrue);
    expect(childBounds.width, rootBounds.width);
    expect(childBounds.center.dx, rootBounds.center.dx);
    expect(childBounds.height, 500);
    expect(childBounds.height, greaterThan(rootBounds.height));
    expect(completed, isFalse);
    expect(find.byType(ui.NestedPagedSheet), findsOneWidget);

    await tester.tap(find.text('Choose second'));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(input).controller!.text,
      'Keep my input',
    );
    expect(tester.getRect(root).height, rootBounds.height);
    expect(completed, isFalse);
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(result, 'Keep my input:Second');
    expect(completed, isTrue);
    expect(find.byType(ui.NestedPagedSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system back pops the child before closing the form', (
    tester,
  ) async {
    var completed = false;
    await mount(tester, (_) => completed = true);
    await tester.tap(find.text('Open choices'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('root-form')), findsOneWidget);
    expect(find.byKey(const ValueKey('child-page')), findsNothing);
    expect(completed, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(find.byType(ui.NestedPagedSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another form opens over the sheet at its normal width', (
    tester,
  ) async {
    await mount(tester, (_) {});
    final rootWidth = tester
        .getSize(find.byKey(const ValueKey('root-form')))
        .width;
    await tester.tap(find.text('Open choices'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open another form'));
    await tester.pumpAndSettle();
    final overlay = find.byKey(const ValueKey('overlay-form'));
    expect(tester.getSize(overlay).width, rootWidth);
    expect(ui.isSheetPage(tester.element(overlay)), isFalse);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('child-page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a child can close the whole sheet with its result', (
    tester,
  ) async {
    String? result;
    var completed = false;
    await mount(tester, (value) {
      completed = true;
      result = value;
    });
    await tester.tap(find.text('Open choices'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commit and close sheet'));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(result, 'Committed');
    expect(find.byType(ui.NestedPagedSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('outside dismissal can keep a dirty nested form open', (
    tester,
  ) async {
    final dismissals = <bool>[];
    var completed = false;
    await mount(
      tester,
      (_) => completed = true,
      onDismiss: (hasPages) async => dismissals.add(hasPages),
    );
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(dismissals, [false]);
    expect(completed, isFalse);
    await tester.tap(find.text('Open choices'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(dismissals, [false, true]);
    expect(find.byKey(const ValueKey('child-page')), findsOneWidget);
    expect(completed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'root exit callback does not pop or complete the retained route',
    (tester) async {
      var exits = 0;
      var completed = false;
      await mount(tester, (_) => completed = true, onExit: () => exits++);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits, 1);
      expect(completed, isFalse);
      expect(find.byKey(const ValueKey('root-form')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
