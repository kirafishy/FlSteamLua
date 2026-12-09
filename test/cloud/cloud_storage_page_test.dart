import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

import 'dart:io';

import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/cloud/cloud_storage_form.dart';
import 'package:fl_steam_lua/features/cloud/cloud_storage_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/prism_test_app.dart';

Future<void> _flush(WidgetTester tester, CloudService service) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (!service.busy && attempt >= 10) break;
  }
  expect(service.busy, isFalse);
  await tester.pumpAndSettle();
}

Future<void> _mount(WidgetTester tester, CloudService service) async {
  tester.view.physicalSize = const Size(1100, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    TestApp(
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: appui.buildAppTheme(),
      home: flapp.StatusManager(child: CloudStoragePage(service: service)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late Directory temp;
  late SettingsStore settings;
  late CloudService service;
  late CloudStorageProfile archive;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cloud-storage-page-');
    final paths = AppPaths(p.join(temp.path, 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'en');
    service = CloudService(
      paths: paths,
      settings: settings,
      configDirectory: p.join(temp.path, 'config'),
      credentialCodec: CredentialCodec(protect: (b) => b, unprotect: (b) => b),
      processReader: () async => [],
    );
    await service.setSyncPath(p.join(temp.path, 'active'));
    final directory = await Directory(p.join(temp.path, 'archive')).create();
    archive = await service.saveStorage(
      name: 'Archive folder',
      kind: 'folder',
      values: {'folder': directory.path},
    );
  });

  tearDown(() async {
    await service.shutdown();
    service.dispose();
    settings.dispose();
    await temp.delete(recursive: true);
  });

  testWidgets('row selection requires a centered confirmation and can cancel', (
    tester,
  ) async {
    await _mount(tester, service);
    await tester.tap(find.text('Archive folder'));
    await tester.pumpAndSettle();
    expect(find.byType(ui.AlertDialog), findsOneWidget);
    expect(find.byType(flapp.SideSheetScaffold), findsNothing);
    expect(find.byType(CloudStorageForm), findsNothing);
    expect(service.activeStorageId, 'current');
    final dialog = find.byType(ui.AlertDialog);
    final surface = find.descendant(
      of: dialog,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ui.Surface &&
            widget.shape == ui.AppShape.all(ui.AppCorner.alert),
      ),
    );
    expect(surface, findsOneWidget);
    expect(tester.getSize(surface).width, lessThan(600));
    expect(tester.getCenter(surface).dx, closeTo(550, 1));
    expect(tester.getCenter(surface).dy, closeTo(450, 1));

    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Cancel')),
    );
    await tester.pumpAndSettle();
    expect(service.activeStorageId, 'current');
    expect(find.byType(ui.AlertDialog), findsNothing);

    await tester.tap(find.text('Archive folder'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Confirm')),
    );
    await _flush(tester, service);
    expect(service.activeStorageId, archive.id);
    expect(service.syncPath, archive.folder);
    expect(find.byType(CloudStorageForm), findsNothing);
    final selected = find.descendant(
      of: find.byKey(ValueKey(archive.id)),
      matching: find.byType(ui.DecorationListItem),
    );
    expect(tester.widget<ui.DecorationListItem>(selected).isSelected, isTrue);

    await tester.tap(find.text('Archive folder'));
    await tester.pumpAndSettle();
    expect(find.byType(ui.AlertDialog), findsNothing);
    expect(find.byType(CloudStorageForm), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('right-click tests the saved profile without selecting it', (
    tester,
  ) async {
    await _mount(tester, service);
    await tester.tapAt(
      tester.getCenter(find.text('Archive folder')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ui.PopupMenu), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Test reading'), findsOneWidget);
    expect(find.text('Test writing and cleanup'), findsOneWidget);
    expect(find.text('Use for synchronization'), findsNothing);
    await tester.tap(find.text('Test reading'));
    await _flush(tester, service);
    expect(service.activeStorageId, 'current');
    expect(service.storage(archive.id).checkedAt, isNotNull);
    expect(service.storage(archive.id).writeTested, isFalse);
    expect(find.textContaining('Reading verified'), findsWidgets);

    await tester.tapAt(
      tester.getCenter(find.text('Archive folder')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test writing and cleanup'));
    await _flush(tester, service);
    expect(service.activeStorageId, 'current');
    expect(service.storage(archive.id).writeTested, isTrue);
    expect(find.textContaining('Reading and writing verified'), findsWidgets);
    await tester.runAsync(() async {
      expect(await Directory(archive.folder).list().toList(), isEmpty);
      await service.loadProfiles();
    });
    expect(service.storage(archive.id).checkedAt, isNotNull);
    expect(service.storage(archive.id).writeTested, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'management menu opens editing with no connection-test controls',
    (tester) async {
      await _mount(tester, service);
      final row = find.byKey(ValueKey(archive.id));
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Manage')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test reading'), findsOneWidget);
      expect(find.text('Test writing and cleanup'), findsOneWidget);
      await tester.tap(find.text('Edit'));
      await _flush(tester, service);
      expect(find.byType(CloudStorageForm), findsOneWidget);
      expect(find.text('Test reading'), findsNothing);
      expect(find.text('Test writing and cleanup'), findsNothing);
      expect(service.activeStorageId, 'current');
      final form = tester.widget<CloudStorageForm>(
        find.byType(CloudStorageForm),
      );
      expect(form.profileId, archive.id);
      expect(form.initialName, 'Archive folder');
      expect(form.initialValues['folder'], archive.folder);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
