import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:fl_steam_lua/features/store/steam_store_integration_page.dart';
import 'package:fl_steam_lua/platform/desktop/store_integration.dart';
import 'package:fl_steam_lua/platform/desktop/store_extension_installer.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/prism_test_app.dart';

class _Integration extends StoreIntegration {
  _Integration() : super(executable: r'C:\Fixture\FlSteamLua.exe');

  bool enabled = false;
  bool extensionAvailable = true;
  bool rejectWrite = false;
  final writes = <bool>[];

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> hasExtension() async => extensionAvailable;

  @override
  Future<void> setEnabled(bool value) async {
    if (rejectWrite) throw StateError('Registration denied');
    writes.add(value);
    enabled = value;
  }
}

class _Extensions extends StoreExtensionInstaller {
  bool registered = false;
  bool nativeHostRegistered = false;
  bool prepared = false;
  bool packageAvailable = true;
  bool rejectInstall = false;
  bool deploymentPresent = false;
  bool rejectReceiptRead = false;
  int installs = 0;
  int removals = 0;
  int browserOpens = 0;
  int nativeHostTests = 0;

  @override
  Future<bool> hasSteamPackage() async => packageAvailable;
  @override
  Future<bool> isSteamRegistered() async {
    if (rejectReceiptRead) {
      throw const FormatException('Invalid extension package metadata');
    }
    return registered;
  }

  @override
  Future<bool> hasSteamDeployment() async => deploymentPresent;
  @override
  Future<bool> isNativeHostRegistered() async => nativeHostRegistered;
  @override
  Future<bool> isBrowserPrepared(StoreBrowser browser) async => prepared;
  @override
  Future<void> installSteam() async {
    if (rejectInstall) throw StateError('Install failed');
    installs++;
    registered = true;
    nativeHostRegistered = true;
    deploymentPresent = true;
  }

  @override
  Future<void> uninstallSteam() async {
    removals++;
    registered = false;
    nativeHostRegistered = false;
    deploymentPresent = false;
  }

  @override
  Future<void> prepareBrowser(StoreBrowser browser) async => prepared = true;
  @override
  Future<bool> openBrowserManager(StoreBrowser browser) async {
    browserOpens++;
    return true;
  }

  @override
  Future<void> removeBrowserFiles(StoreBrowser browser) async =>
      prepared = false;

  @override
  Future<void> testNativeHost({int appId = 620}) async {
    nativeHostTests++;
  }
}

void main() {
  Future<void> render(
    WidgetTester tester,
    _Integration integration, {
    _Extensions? extensions,
  }) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
        scrollBehavior: const ui.BaseScrollBehavior(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: flapp.StatusManager(child: child!),
        ),
        home: SteamStoreIntegrationPage(
          integration: integration,
          extensions: extensions ?? _Extensions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ui.Switch toggle(WidgetTester tester) => tester.widget<ui.Switch>(
    find.descendant(
      of: find.byKey(const ValueKey('integration-enabled')),
      matching: find.byType(ui.Switch),
    ),
  );

  testWidgets('registration state follows the platform and explicit changes', (
    tester,
  ) async {
    final integration = _Integration();
    await render(tester, integration);
    expect(toggle(tester).value, isFalse);
    expect(integration.writes, isEmpty);
    expect(find.text('文件就绪'), findsOneWidget);
    expect(find.text('扩展已安装'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('integration-enabled')));
    await tester.pumpAndSettle();
    expect(toggle(tester).value, isTrue);
    expect(integration.writes, [true]);

    // Another executable can take the protocol between visits.
    integration.enabled = false;
    await tester.tap(find.byKey(const ValueKey('refresh-store-integration')));
    await tester.pumpAndSettle();
    expect(toggle(tester).value, isFalse);
    expect(integration.writes, [true]);
    integration.extensionAvailable = false;
    await tester.tap(find.byKey(const ValueKey('refresh-store-integration')));
    await tester.pumpAndSettle();
    expect(find.text('文件缺失'), findsOneWidget);
    expect(
      tester
          .widget<ui.DecorationListItem>(
            find.byKey(const ValueKey('open-extension-folder')),
          )
          .onPressed,
      isNull,
    );
    integration.rejectWrite = true;
    await tester.tap(find.byKey(const ValueKey('integration-enabled')));
    await tester.pumpAndSettle();
    expect(toggle(tester).value, isFalse);
    expect(integration.writes, [true]);
    expect(
      find.text(localizationsFor('zh').operationFailedDetails),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid local receipt leaves repair and uninstall available', (
    tester,
  ) async {
    final extensions = _Extensions()
      ..rejectReceiptRead = true
      ..deploymentPresent = true;
    await render(tester, _Integration(), extensions: extensions);

    expect(tester.takeException(), isNull);
    expect(find.byType(SteamStoreIntegrationPage), findsOneWidget);
    expect(
      tester
          .widget<ui.DecorationListItem>(
            find.byKey(const ValueKey('install-steam-extension')),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<ui.DecorationListItem>(
            find.byKey(const ValueKey('uninstall-steam-extension')),
          )
          .onPressed,
      isNotNull,
    );
    final uninstall = find.byKey(const ValueKey('uninstall-steam-extension'));
    await tester.ensureVisible(uninstall);
    await tester.tap(uninstall);
    await tester.pumpAndSettle();
    await tester.tap(find.text(localizationsFor('zh').confirm));
    await tester.pumpAndSettle();
    expect(extensions.removals, 1);
  });

  testWidgets('guide copies the extension manager and tests the native host', (
    tester,
  ) async {
    final integration = _Integration()..enabled = true;
    final extensions = _Extensions()..nativeHostRegistered = true;
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    final launched = <String>[];
    const launchChannel = MethodChannel('plugins.flutter.io/url_launcher');
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(launchChannel, (call) async {
      if (call.method == 'launch') {
        launched.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(launchChannel, null);
    });
    await render(tester, integration, extensions: extensions);
    await tester.ensureVisible(
      find.byKey(const ValueKey('copy-extensions-url')),
    );
    await tester.tap(find.byKey(const ValueKey('copy-extensions-url')));
    await tester.pumpAndSettle();
    expect(copied, 'chrome://extensions/');
    await tester.ensureVisible(find.byKey(const ValueKey('open-store-test')));
    await tester.tap(find.byKey(const ValueKey('open-store-test')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('test-store-activation')),
    );
    await tester.tap(find.byKey(const ValueKey('test-store-activation')));
    await tester.pumpAndSettle();
    expect(launched, ['steam://store']);
    expect(extensions.nativeHostTests, 1);
    expect(integration.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Steam extension guide shows all setup steps and update tip', (
    tester,
  ) async {
    await render(tester, _Integration());

    await tester.tap(find.byKey(const ValueKey('open-steam-extension-guide')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('steam-extension-guide-sheet')),
      findsOneWidget,
    );

    for (var step = 1; step <= 3; step++) {
      final image = find.byKey(ValueKey('steam-extension-guide-step-$step'));
      await tester.ensureVisible(image);
      expect(image, findsOneWidget);
    }

    final updateTip = localizationsFor('zh')
        .storeIntegrationUpdateDoesNotNeedReenable;
    await tester.ensureVisible(find.text(updateTip));
    expect(find.text(updateTip), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Steam install shows success feedback and uninstall needs confirmation',
    (tester) async {
      final extensions = _Extensions();
      final integration = _Integration();
      await render(tester, integration, extensions: extensions);
      await tester.tap(find.byKey(const ValueKey('install-steam-extension')));
      await tester.pumpAndSettle();
      expect(extensions.installs, 1);
      expect(integration.enabled, isFalse);
      expect(integration.writes, isEmpty);
      expect(find.byType(ui.AlertDialog), findsNothing);
      expect(
        find.text(localizationsFor('zh').storeIntegrationSteamRegistered),
        findsWidgets,
      );
      final uninstall = find.byKey(const ValueKey('uninstall-steam-extension'));
      await tester.ensureVisible(uninstall);
      await tester.tap(uninstall);
      await tester.pumpAndSettle();
      await tester.tap(find.text(localizationsFor('zh').cancel));
      await tester.pumpAndSettle();
      expect(extensions.removals, 0);
      await tester.tap(uninstall);
      await tester.pumpAndSettle();
      await tester.tap(find.text(localizationsFor('zh').confirm));
      await tester.pumpAndSettle();
      expect(extensions.removals, 1);
      expect(integration.enabled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('browser preparation opens manager without claiming installed', (
    tester,
  ) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final extensions = _Extensions();
    await render(tester, _Integration(), extensions: extensions);
    final install = find.byKey(const ValueKey('install-browser-extension'));
    await tester.ensureVisible(install);
    await tester.tap(install);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(extensions.browserOpens, 1);
    expect(extensions.prepared, isTrue);
    expect(copied, extensions.browserDirectory(StoreBrowser.edge));
    expect(find.text('扩展已安装'), findsNothing);
    expect(
      find.descendant(
        of: install,
        matching: find.text(
          localizationsFor('zh').storeIntegrationBrowserPrepared,
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed Steam install keeps the protocol unchanged', (
    tester,
  ) async {
    final integration = _Integration();
    final extensions = _Extensions()..rejectInstall = true;
    await render(tester, integration, extensions: extensions);
    await tester.tap(find.byKey(const ValueKey('install-steam-extension')));
    await tester.pumpAndSettle();
    expect(integration.writes, isEmpty);
    expect(extensions.registered, isFalse);
    expect(
      find.text(localizationsFor('zh').operationFailedDetails),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
