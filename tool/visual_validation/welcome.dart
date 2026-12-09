import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;

// Isolated offline Windows rendering of the production welcome flow.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:fl_steam_lua/app/app_services.dart';
import 'package:fl_steam_lua/app/kernel_setup_sheet.dart';
import 'package:fl_steam_lua/app/quick_start_page.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/cloud/cloud_redirect_plugin_page.dart';
import 'package:fl_steam_lua/features/cloud/cloud_service.dart';
import 'package:fl_steam_lua/features/kernel/kernel_settings_page.dart';
import 'package:fl_steam_lua/features/kernel/kernel_setup_service.dart';
import 'package:fl_steam_lua/main.dart';
import 'package:fl_steam_lua/l10n/localization.dart';
import 'package:flapp_ui/toolbar_search.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

final captureKey = GlobalKey();
final assertions = <String, bool>{};
final captures = <String>[];
final errors = <String>[];
late Directory output;
AppServices? services;
_PluginLoadingService? _pluginService;
http.Client? pluginClient;

class _PluginLoadingService extends CloudService {
  _PluginLoadingService({
    required super.paths,
    required super.settings,
    required super.configDirectory,
    required super.client,
  }) : super(
         processReader: () async => [],
         credentialCodec: CredentialCodec(
           protect: (value) => value,
           unprotect: (value) => value,
         ),
       );

  final ready = Completer<void>();

  @override
  Future<void> refresh({
    int? appId,
    TaskContext? context,
    bool includeRemote = true,
  }) => ready.future;

  @override
  Future<CloudPluginStatus> inspectPlugin() async => CloudPluginStatus(
    installed: true,
    enabled: true,
    path: p.join(configDirectory, 'cloud_redirect.dll'),
    managedVersion: 'v2.6.14',
  );
}

List<Element> elements([Element? root]) {
  final result = <Element>[];
  void visit(Element element) {
    result.add(element);
    element.visitChildren(visit);
  }

  visit(root ?? captureKey.currentContext! as Element);
  return result;
}

Element keyed(String key) =>
    elements().lastWhere((element) => element.widget.key == ValueKey(key));

bool has(String key) =>
    elements().any((element) => element.widget.key == ValueKey(key));

void require(bool value, String name) {
  assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> settle([int milliseconds = 650]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

List<double> illustrationProgress(int step) {
  final widgets = elements(keyed('quick-start-illustration-$step'))
      .map((element) => element.widget);
  return [
    ...widgets.whereType<ui.FadeSlideEnterTransition>().map(
      (widget) => widget.animation.value,
    ),
    ...widgets.whereType<ui.FadeScaleEnterTransition>().map(
      (widget) => widget.animation.value,
    ),
  ];
}

Future<void> step(int value) async {
  var current = List.generate(
    4,
    (index) => index,
  ).singleWhere((index) => has('quick-start-step-$index'));
  while (current != value) {
    final forward = current < value;
    final action = keyed(forward ? 'quick-start-next' : 'quick-start-back');
    (action.widget as flapp.DashboardIconButton).onPressed!();
    await settle(1000);
    current += forward ? 1 : -1;
  }
  require(has('quick-start-step-$value'), 'step-$value-visible');
  require(
    has('quick-start-illustration-$value'),
    'step-$value-illustration-visible',
  );
}

void checkNavigation(int value, String prefix) {
  final action = keyed(value == 3 ? 'quick-start-finish' : 'quick-start-next');
  final box = action.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final viewport = captureKey.currentContext!.findRenderObject()! as RenderBox;
  if (has('quick-start-content-$value')) {
    final content =
        keyed('quick-start-content-$value').findRenderObject()! as RenderBox;
    final illustration =
        keyed('quick-start-illustration-$value').findRenderObject()!
            as RenderBox;
    require(
      (content.localToGlobal(content.size.center(Offset.zero)).dy -
                  illustration
                      .localToGlobal(illustration.size.center(Offset.zero))
                      .dy)
              .abs() <
          1,
      '$prefix-illustration-content-vertically-centered',
    );
  }
  for (var index = 0; index < 4; index++) {
    require(
      ((keyed('quick-start-progress-action-$index').widget as ui.PressRegion)
                  .onTap !=
              null) ==
          (index < value),
      '$prefix-progress-$index-back-action',
    );
  }
  var inToolbar = false;
  action.visitAncestorElements((element) {
    if (element.widget is ToolbarSearchBar) inToolbar = true;
    return true;
  });
  require(
    rect.top >= 0 && rect.bottom < viewport.size.height / 2 && inToolbar,
    '$prefix-navigation-visible-in-toolbar',
  );
  require(
    (action.widget as flapp.DashboardIconButton).onPressed != null,
    '$prefix-navigation-enabled',
  );
  require(
    has('quick-start-illustration-$value'),
    '$prefix-illustration-present',
  );
  require(
    List.generate(
      4,
      (index) => index,
    ).every((index) => has('quick-start-progress-$index')),
    '$prefix-step-progress-present',
  );
  final footerBox =
      keyed('quick-start-progress-footer').findRenderObject()! as RenderBox;
  final footerRect = footerBox.localToGlobal(Offset.zero) & footerBox.size;
  require(
    footerRect.center.dy > viewport.size.height / 2 &&
        footerRect.bottom <= viewport.size.height,
    '$prefix-progress-footer-visible-at-bottom',
  );
  for (var index = 0; index < 4; index++) {
    final bar = keyed('quick-start-progress-$index');
    Element? group;
    bar.visitAncestorElements((element) {
      if (element.widget is! Column) return true;
      group = element;
      return false;
    });
    Element? label;
    group!.visitChildren((element) {
      if (element.widget is Text) label = element;
    });
    final labelBox = label!.findRenderObject()! as RenderBox;
    final barBox = bar.findRenderObject()! as RenderBox;
    require(
      labelBox.localToGlobal(Offset(0, labelBox.size.height)).dy <
          barBox.localToGlobal(Offset.zero).dy,
      '$prefix-progress-$index-label-above-line',
    );
  }
  require(
    !elements().any((element) {
      final widget = element.widget;
      return widget is Text &&
          RegExp(r'^[1-4]\s*/\s*4$').hasMatch(widget.data ?? '');
    }),
    '$prefix-no-numeric-step-count',
  );
  require(
    !elements().any((element) => element.widget is ui.SegmentedControl<int>),
    '$prefix-no-step-selector',
  );
}

Future<void> checkScrollingNavigation(int value, String prefix) async {
  final action = keyed(value == 3 ? 'quick-start-finish' : 'quick-start-next');
  final actionBox = action.findRenderObject()! as RenderBox;
  final original = actionBox.localToGlobal(Offset.zero);
  final footerBox =
      keyed('quick-start-progress-footer').findRenderObject()! as RenderBox;
  final originalFooter = footerBox.localToGlobal(Offset.zero);
  final scrolls = <ScrollableState>[];
  void visit(Element element) {
    if (element is StatefulElement && element.state is ScrollableState) {
      scrolls.add(element.state as ScrollableState);
    }
    element.visitChildren(visit);
  }

  visit(keyed('quick-start-step-$value'));
  final position = scrolls.first.position;
  position.jumpTo(position.maxScrollExtent);
  await settle();
  checkNavigation(value, '$prefix-scrolled');
  require(
    actionBox.localToGlobal(Offset.zero) == original,
    '$prefix-scroll-keeps-toolbar-navigation-fixed',
  );
  require(
    footerBox.localToGlobal(Offset.zero) == originalFooter,
    '$prefix-scroll-keeps-progress-footer-fixed',
  );
  position.jumpTo(0);
  await settle();
}

Future<void> capture(String name, {bool wait = true}) async {
  if (wait) await settle();
  final boundary =
      captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
  await File(p.join(output.path, '$name.png')).writeAsBytes(
    bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
  image.dispose();
  captures.add('$name.png');
}

Future<Element> openSetupSheet(String kind, String prefix) async {
  final action = keyed('caption-$kind-status');
  final colors = Theme.of(action).colorScheme;
  require(
    (keyed('caption-$kind-status-icon').widget as ui.GlyphIcon).color ==
        colors.error,
    '$prefix-caption-is-red',
  );
  final onTap = (action.widget as ui.PressRegion).onTap;
  require(onTap != null, '$prefix-caption-is-actionable');
  onTap!();
  await WidgetsBinding.instance.endOfFrame;
  final sheet = elements().singleWhere(
    (element) => element.widget is KernelSetupSheet,
  );
  final scaffold = elements(sheet)
      .singleWhere((element) => element.widget is flapp.SideSheetScaffold);
  final box = scaffold.findRenderObject()! as RenderBox;
  Rect steamRowRect() {
    final row = elements(sheet).singleWhere((element) {
      final widget = element.widget;
      return widget is ui.DecorationListItem &&
          widget.title is Text &&
          (widget.title as Text).data == sheet.l10n.steamInstallationFolder;
    });
    final rowBox = row.findRenderObject()! as RenderBox;
    return rowBox.localToGlobal(Offset.zero, ancestor: box) & rowBox.size;
  }

  final firstFrameSteamRow = steamRowRect();
  require(
    !elements(sheet).any(
      (element) =>
          element.widget is ui.ListFooter &&
          (element.widget as ui.ListFooter).text ==
              sheet.l10n.selectYourSteamFolderInSettingsFirst,
    ),
    '$prefix-first-frame-no-changing-footer',
  );
  await settle(900);
  require(
    steamRowRect() == firstFrameSteamRow,
    '$prefix-steam-row-stable-after-initialization',
  );
  final viewport = captureKey.currentContext!.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  require(
    rect.width <= 560 && (rect.right - viewport.size.width).abs() < 1,
    '$prefix-is-right-side-sheet',
  );
  for (final step in KernelSetupStep.values) {
    final row = elements(sheet).singleWhere(
      (element) => element.widget.key == ValueKey('kernel-setup-${step.name}'),
    );
    await Scrollable.ensureVisible(row, alignment: .25);
    await settle(100);
    final rowBox = row.findRenderObject()! as RenderBox;
    final rowRect = rowBox.localToGlobal(Offset.zero) & rowBox.size;
    require(rect.overlaps(rowRect), '$prefix-${step.name}-reachable');
  }
  final all = elements(sheet).singleWhere(
    (element) => element.widget.key == const ValueKey('kernel-setup-all'),
  );
  await Scrollable.ensureVisible(all, alignment: .25);
  await settle();
  final allBox = all.findRenderObject()! as RenderBox;
  require(
    rect.contains(allBox.localToGlobal(allBox.size.center(Offset.zero))),
    '$prefix-all-action-visible',
  );
  return sheet;
}

Future<void> closeSetupSheet() async {
  (keyed('side-sheet-close').widget as flapp.SideSheetHeaderButton)
      .onPressed!();
  await settle();
  require(
    !elements().any((element) => element.widget is KernelSetupSheet),
    'setup-sheet-close-returns-to-guide',
  );
}

Rect rectOf(String key) {
  final box = keyed(key).findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<void> checkPluginLoading() async {
  await services!.settings.set('textScaleEnabled', false);
  await windowManager.setSize(const Size(1280, 1200));
  await settle();
  final config = Directory(
    p.join(output.path, 'fixture', 'plugin-loading-config'),
  );
  await config.create(recursive: true);
  await File(p.join(config.path, 'config.json')).writeAsString(
    jsonEncode({
      'parental_ignore_playtime': true,
      'parental_bypass_playtime': false,
    }),
  );
  pluginClient = MockClient((_) async => http.Response('offline fixture', 503));
  _pluginService = _PluginLoadingService(
    paths: services!.paths,
    settings: services!.settings,
    configDirectory: config.path,
    client: pluginClient!,
  );
  final pageRoute = Navigator.of(keyed('quick-start-step-2')).push<void>(
    FadePageRoute<void>(
      builder: (_) => CloudRedirectPluginPage(service: _pluginService!),
    ),
  );
  await settle();
  require(
    has('cloud-plugin-redirection'),
    'plugin-redirection-present-while-loading',
  );
  final beforeRedirect = rectOf('cloud-plugin-redirection');
  final beforeParental = rectOf('cloud-parental-ignore');
  require(
    (keyed('cloud-plugin-redirection').widget as ui.DecorationListItem)
            .onPressed ==
        null,
    'plugin-redirection-disabled-while-loading',
  );
  await capture('11-cloud-plugin-loading');
  _pluginService!.ready.complete();
  await settle(1000);
  require(
    rectOf('cloud-plugin-redirection') == beforeRedirect,
    'plugin-redirection-geometry-stable',
  );
  require(
    rectOf('cloud-parental-ignore') == beforeParental,
    'plugin-family-geometry-stable',
  );
  require(
    (keyed('cloud-plugin-redirection').widget as ui.DecorationListItem)
            .onPressed !=
        null,
    'plugin-redirection-enabled-after-loading',
  );
  await capture('12-cloud-plugin-ready');
  final page = elements().singleWhere(
    (element) => element.widget is CloudRedirectPluginPage,
  );
  final scroll = elements(page).firstWhere(
    (element) => element is StatefulElement && element.state is ScrollableState,
  ) as StatefulElement;
  (scroll.state as ScrollableState).position.jumpTo(
    (scroll.state as ScrollableState).position.maxScrollExtent,
  );
  await settle();
  final viewport = captureKey.currentContext!.findRenderObject()! as RenderBox;
  final viewportRect = Offset.zero & viewport.size;
  for (final key in [
    'cloud-plugin-backups',
    'cloud-plugin-reset-cache',
    'cloud-plugin-remove',
  ]) {
    require(viewportRect.overlaps(rectOf(key)), '$key-maintenance-visible');
  }
  await capture('13-cloud-plugin-maintenance');
  (scroll.state as ScrollableState).position.jumpTo(0);
  await settle();
  final info = keyed('cloud-plugin-sync-info');
  final tooltip = elements(info).firstWhere(
    (element) => element is StatefulElement && element.state is RawTooltipState,
  ) as StatefulElement;
  final beforeConfig = await File(p.join(config.path, 'config.json'))
      .readAsString();
  require(
    (tooltip.state as RawTooltipState).ensureTooltipVisible(),
    'plugin-metadata-info-opens-independently',
  );
  await settle(300);
  final message = elements().singleWhere(
    (element) =>
        element.widget is RichText &&
        (element.widget as RichText).text.toPlainText() ==
            (info.widget as ui.Tooltip).message,
  );
  Element? overlayBox;
  message.visitAncestorElements((element) {
    if (element.widget is ConstrainedBox &&
        (element.widget as ConstrainedBox).constraints.maxWidth == 360) {
      overlayBox = element;
      return false;
    }
    return true;
  });
  require(overlayBox != null, 'plugin-metadata-info-width-limited');
  final overlaySize = (overlayBox!.findRenderObject()! as RenderBox).size;
  require(
    overlaySize.width <= 360 && overlaySize.height > 40,
    'plugin-metadata-info-wraps-within-360',
  );
  require(
    await File(p.join(config.path, 'config.json')).readAsString() ==
        beforeConfig,
    'plugin-metadata-info-does-not-change-configuration',
  );
  await capture('14-cloud-plugin-info', wait: false);
  RawTooltip.dismissAllToolTips();
  Navigator.of(page).pop();
  await pageRoute;
  await settle();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await output.create(recursive: true);
  FlutterError.onError = (details) => errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    errors.add('$error\n$stack');
    return true;
  };
  final deadline = Timer(const Duration(seconds: 60), () => exit(124));
  var code = 0;
  try {
    final fixture = await Directory(p.join(output.path, 'fixture'))
        .create(recursive: true);
    final paths = AppPaths(p.join(fixture.path, 'app'));
    services = AppServices(paths);
    await paths.initialize();
    await services!.settings.set('language', 'zh');
    await services!.settings.set('theme', 'light');
    await services!.settings.set('themeFollowSystem', false);
    await services!.settings.set('autoCheckKernelUpdate', false);
    await services!.settings.set('autoCheckUpdates', false);
    await services!.settings.set('quickStartDismissed', false);
    final steam = Directory(p.join(fixture.path, 'Steam'));
    await steam.create(recursive: true);
    await File(p.join(steam.path, 'steam.exe')).writeAsString('fixture');
    await services!.settings.set('steamPath', steam.path);
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 820),
        minimumSize: Size(600, 500),
        center: false,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      ),
    );
    await windowManager.setPosition(const Offset(-2400, -1800));
    await windowManager.setSkipTaskbar(true);
    runApp(
      RepaintBoundary(
        key: captureKey,
        child: ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services!)],
          child: const FlSteamLuaApp(),
        ),
      ),
    );
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await settle(1000);
    require(
      elements().any((element) => element.widget is QuickStartWindow),
      'production-first-run-window',
    );
    require(
      has('quick-start-step-0') && has('quick-start-language'),
      'language-on-first-page',
    );
    final brand = elements().singleWhere((element) {
      final widget = element.widget;
      return widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName == 'assets/branding/app.png';
    });
    final brandBox = brand.findRenderObject()! as RenderBox;
    final brandRect = brandBox.localToGlobal(Offset.zero) & brandBox.size;
    final viewport =
        captureKey.currentContext!.findRenderObject()! as RenderBox;
    require(
      (Offset.zero & viewport.size).contains(brandRect.center),
      'first-page-brand-asset-visible',
    );
    checkNavigation(0, 'wide-language');
    final firstIllustration = illustrationProgress(0);
    require(
      firstIllustration.isNotEmpty &&
          firstIllustration.every((value) => value == 1),
      'first-illustration-entry-completed',
    );
    await capture('01-language-1280');
    (keyed('quick-start-next').widget as flapp.DashboardIconButton)
        .onPressed!();
    await settle(120);
    final enteringIllustration = illustrationProgress(1);
    require(
      enteringIllustration.isNotEmpty &&
          enteringIllustration.every((value) => value >= 0 && value <= 1) &&
          enteringIllustration.any((value) => value > 0 && value < 1),
      'illustration-entry-uses-shared-transitions',
    );
    await capture('15-illustration-entry', wait: false);
    await settle(1000);
    require(
      illustrationProgress(1).every((value) => value == 1),
      'second-illustration-entry-completed',
    );
    await step(1);
    require(
      has('quick-start-steam') && has('quick-start-network'),
      'steam-and-download-configuration',
    );
    checkNavigation(1, 'wide-steam');
    await capture('02-steam-download-1280');
    await step(2);
    checkNavigation(2, 'wide-initialization');
    await capture('03-initialization-1280');
    (keyed('quick-start-kernel').widget as ui.DecorationListItem).onPressed!();
    await settle(1000);
    final kernelPage = elements().singleWhere(
      (element) => element.widget is KernelSettingsPage,
    );
    require(
      (kernelPage.widget as KernelSettingsPage).service == services!.kernel,
      'kernel-management-reuses-application-services',
    );
    require(
      elements()
              .where((element) => element.widget is appui.WindowHeader)
              .length ==
          1,
      'kernel-management-preserves-window-header',
    );
    require(
      !elements().any(
        (element) =>
            element.widget is ui.ListFooter &&
            (element.widget as ui.ListFooter).text.contains('配置时无需'),
      ),
      'kernel-management-has-no-unneeded-description',
    );
    await capture('07-kernel-management-1280');
    Navigator.of(kernelPage).pop();
    await settle();
    require(has('quick-start-step-2'), 'kernel-management-returns-to-guide');
    await openSetupSheet('kernel', 'wide-kernel-setup');
    await capture('09-kernel-setup-side-sheet');
    await closeSetupSheet();
    final cloudSheet = await openSetupSheet('cloud', 'wide-cloud-setup');
    final advanced = elements(cloudSheet).singleWhere((element) {
      final widget = element.widget;
      return widget is ui.DecorationListItem &&
          widget.title is Text &&
          (widget.title as Text).data == cloudSheet.l10n.setupAdvanced;
    });
    (advanced.widget as ui.DecorationListItem).onPressed!();
    await settle(1000);
    require(
      !elements().any((element) => element.widget is KernelSetupSheet),
      'management-link-dismisses-sheet',
    );
    final nestedKernelPage = elements().singleWhere(
      (element) => element.widget is KernelSettingsPage,
    );
    require(
      elements()
              .where((element) => element.widget is appui.WindowHeader)
              .length ==
          1,
      'sheet-management-link-preserves-window-header',
    );
    Navigator.of(nestedKernelPage).pop();
    await settle();
    require(
      has('quick-start-step-2'),
      'sheet-management-link-returns-to-original-step',
    );
    await step(3);
    require(has('quick-start-sources'), 'content-source-management');
    checkNavigation(3, 'wide-finish');
    await capture('04-content-sources-1280');
    (keyed('quick-start-progress-action-0').widget as ui.PressRegion).onTap!();
    await settle(225);
    require(
      has('quick-start-step-0') && has('quick-start-step-3'),
      'progress-back-overlapping-content',
    );
    final transitions = elements().where(
      (element) => element.widget is flapp.SharedXContentTransition,
    );
    final opacities = <double>[];
    for (final transition in transitions) {
      void collect(Element element) {
        if (element.widget is Opacity) {
          opacities.add((element.widget as Opacity).opacity);
          return;
        }
        element.visitChildren(collect);
      }

      collect(transition);
    }
    require(
      opacities.any((opacity) => opacity >= .45),
      'progress-back-content-remains-visible',
    );
    await capture('08-progress-back-transition', wait: false);
    await settle();
    require(
      has('quick-start-step-0') && !has('quick-start-step-3'),
      'progress-click-returns-directly',
    );
    await services!.settings.set('textScaleEnabled', true);
    await services!.settings.set('textScale', 1.5);
    await windowManager.setSize(const Size(760, 560));
    await step(0);
    await Scrollable.ensureVisible(keyed('quick-start-language'));
    await settle();
    final languageBox =
        keyed('quick-start-language').findRenderObject()! as RenderBox;
    final languageRect =
        languageBox.localToGlobal(Offset.zero) & languageBox.size;
    require(
      (Offset.zero & viewport.size).overlaps(languageRect),
      'narrow-language-can-scroll-into-view',
    );
    await checkScrollingNavigation(0, 'narrow-language');
    checkNavigation(0, 'narrow-language');
    await capture('05-language-large-text-760');
    await step(2);
    await checkScrollingNavigation(2, 'narrow-initialization');
    checkNavigation(2, 'narrow-initialization');
    await capture('06-initialization-large-text-760');
    await openSetupSheet('kernel', 'narrow-kernel-setup');
    await capture('10-kernel-setup-narrow');
    await closeSetupSheet();
    await checkPluginLoading();
    require(services!.tasks.tasks.isEmpty, 'browsing-does-not-install');
    require(
      !services!.settings.quickStartDismissed,
      'browsing-keeps-guide-pending',
    );
  } catch (error, stack) {
    errors.add('$error\n$stack');
    code = 1;
  } finally {
    await _pluginService?.shutdown();
    _pluginService?.dispose();
    pluginClient?.close();
    await services?.shutdown();
    services?.dispose();
    if (errors.isNotEmpty || assertions.containsValue(false)) code = 1;
    await File(p.join(output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': errors,
        'assertions': assertions,
        'captures': captures,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
      }),
    );
    deadline.cancel();
    exit(code);
  }
}
