import 'package:fl_steam_lua/app/app_window_header.dart';
import 'package:fl_steam_lua/features/cloud/cloud_models.dart';
import 'package:fl_steam_lua/features/kernel/kernel_models.dart';
import 'package:fl_steam_lua/ui/localization.dart';
import 'package:fl_steam_lua/ui/ui.dart' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  final calls = <String>[];
  const readyKernel = KernelInstallation(
    installed: true,
    enabled: true,
    entryState: InjectionEntryState.dwmapi,
    version: '1.5.5.5',
  );

  CloudStatus cloud({
    bool installed = true,
    bool enabled = true,
    bool pendingRestart = false,
  }) => CloudStatus(
    enabled: enabled,
    pluginInstalled: installed,
    syncPath: '',
    provider: 'folder',
    configured: false,
    coreReady: false,
    pendingRestart: pendingRestart,
  );

  setUp(() {
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'isAlwaysOnTop' || 'isMaximized' || 'isFullScreen' => false,
        _ => null,
      };
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> mount(
    WidgetTester tester, {
    KernelInstallation kernel = readyKernel,
    CloudStatus? cloudStatus,
    bool kernelReading = false,
    bool cloudReading = false,
    bool kernelReadFailed = false,
    bool cloudReadFailed = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ui.buildAppTheme(),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              ui.WindowHeader(
                leading: KernelPluginStatusIndicator(
                  kernel: kernel,
                  cloud: cloudStatus ?? cloud(),
                  kernelReading: kernelReading,
                  cloudReading: cloudReading,
                  kernelReadFailed: kernelReadFailed,
                  cloudReadFailed: cloudReadFailed,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ColorScheme colors(WidgetTester tester) => Theme.of(
    tester.element(find.byType(KernelPluginStatusIndicator)),
  ).colorScheme;

  Color? iconColor(WidgetTester tester, String component) => tester
      .widget<ui.GlyphIcon>(
        find.byKey(ValueKey('caption-$component-status-icon')),
      )
      .color;

  testWidgets(
    'kernel and cloud independently report missing disabled and ready states',
    (tester) async {
      await mount(tester, kernel: const KernelInstallation());
      expect(iconColor(tester, 'kernel'), colors(tester).error);
      expect(iconColor(tester, 'cloud'), colors(tester).success);

      await mount(
        tester,
        kernel: const KernelInstallation(),
        cloudStatus: cloud(installed: false),
      );
      expect(iconColor(tester, 'kernel'), colors(tester).error);
      expect(iconColor(tester, 'cloud'), colors(tester).error);

      await mount(tester, cloudStatus: cloud(installed: false));
      expect(iconColor(tester, 'kernel'), colors(tester).success);
      expect(iconColor(tester, 'cloud'), colors(tester).error);

      await mount(
        tester,
        kernel: const KernelInstallation(
          installed: true,
          files: ['OpenSteamTool.dll.off'],
        ),
      );
      expect(iconColor(tester, 'kernel'), colors(tester).warning);
      expect(iconColor(tester, 'cloud'), colors(tester).success);

      await mount(
        tester,
        kernel: const KernelInstallation(
          installed: true,
          entryState: InjectionEntryState.bothActive,
        ),
        cloudStatus: cloud(enabled: false),
      );
      expect(iconColor(tester, 'kernel'), colors(tester).warning);
      expect(iconColor(tester, 'cloud'), colors(tester).warning);

      await mount(tester, cloudStatus: cloud(pendingRestart: true));
      expect(iconColor(tester, 'kernel'), colors(tester).success);
      expect(iconColor(tester, 'cloud'), colors(tester).success);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('reading and failures affect only their own status icon', (
    tester,
  ) async {
    await mount(tester, kernelReading: true);
    expect(iconColor(tester, 'kernel'), colors(tester).onSurfaceVariant);
    expect(iconColor(tester, 'cloud'), colors(tester).success);

    await mount(tester, cloudReading: true);
    expect(iconColor(tester, 'kernel'), colors(tester).success);
    expect(iconColor(tester, 'cloud'), colors(tester).onSurfaceVariant);

    await mount(tester, kernelReadFailed: true);
    expect(iconColor(tester, 'kernel'), colors(tester).warning);
    expect(iconColor(tester, 'cloud'), colors(tester).success);

    await mount(tester, cloudReadFailed: true);
    expect(iconColor(tester, 'kernel'), colors(tester).success);
    expect(iconColor(tester, 'cloud'), colors(tester).warning);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'caption shows two compact icons with separate details and remains draggable',
    (tester) async {
      await mount(tester);
      final indicator = find.byType(KernelPluginStatusIndicator);
      expect(
        find.descendant(of: indicator, matching: find.byType(ui.GlyphIcon)),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(ui.WindowHeader),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
      final tips = tester
          .widgetList<Tooltip>(
            find.descendant(of: indicator, matching: find.byType(Tooltip)),
          )
          .toList();
      expect(tips, hasLength(2));
      expect(tips[0].message, isNot(tips[1].message));
      expect(tips[0].message, contains('1.5.5.5'));
      expect(tips[1].message, isNot(contains('1.5.5.5')));

      final header = tester.getRect(find.byType(ui.WindowHeader));
      final core = tester.getRect(
        find.byKey(const ValueKey('caption-kernel-status-icon')),
      );
      final plugin = tester.getRect(
        find.byKey(const ValueKey('caption-cloud-status-icon')),
      );
      expect(header.height, ui.windowHeaderHeight);
      expect(core.center.dy, header.center.dy);
      expect(plugin.center.dy, core.center.dy);
      expect(plugin.right, lessThan(70));

      calls.clear();
      await tester.dragFrom(core.center, const Offset(80, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(calls, contains('startDragging'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
