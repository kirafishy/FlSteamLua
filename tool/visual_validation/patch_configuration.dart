import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline Windows rendering of installed OnlineFix and V38 configuration.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/features/patching/online_fix_config_sheet.dart';
import 'package:fl_steam_lua/features/patching/patch_language_row.dart';
import 'package:fl_steam_lua/features/patching/patch_operation_sheet.dart';
import 'package:fl_steam_lua/features/patching/patching_service.dart';
import 'package:fl_steam_lua/features/patching/v38_config_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _hostKey = GlobalKey();
final _textScale = ValueNotifier<double>(1);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
late Directory _output;
late PatchingService _patching;
late PatchTarget _target;
late String _onlineFixId;
late String _v38Id;
Future<bool?>? _route;
var _networkAttempts = 0;

const _onlineFixSource =
    '\uFEFF; OnlineFix configuration fixture\r\n'
    '[Main]\r\n'
    'RealAppId=123456\r\n'
    'FakeAppId=480\r\n'
    '#Language=english\r\n'
    'BuildId=0\r\n'
    'EnableOverlay=true\r\n'
    'UnlockAllDLC=false\r\n'
    'CustomSetting=preserve-this-value\r\n'
    '\r\n[DLC]\r\n'
    '123457=Fixture expansion\r\n';
const _v38Source =
    '; Preserve user configuration comments\r\n'
    '[user::general]\r\n'
    'account_name=Fixture player\r\n'
    'account_steamid=76561198000000123\r\n'
    'language=english\r\n'
    'future_user_key=preserved\r\n';
const _v38AppSource =
    '; Preserve application configuration comments\r\n'
    '[app::dlcs]\r\n'
    'unlock_all=0\r\n'
    '[custom::extension]\r\n'
    'build_id=0\r\n'
    'revision=1\r\n';
final _onlineFixPath = p.join('Binaries', 'Win64', 'OnlineFix.ini');
final _v38Path = p.join(
  'Binaries',
  'Win64',
  'steam_settings',
  'configs.user.ini',
);
final _v38AppPath = p.join(
  'Binaries',
  'Win64',
  'steam_settings',
  'configs.app.ini',
);

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    _networkAttempts++;
    throw StateError('Patch configuration fixture must not access the network');
  }
}

List<Element> _elements([Element? root]) {
  final result = <Element>[];
  void visit(Element element) {
    result.add(element);
    element.visitChildren(visit);
  }

  visit(root ?? _captureKey.currentContext! as Element);
  return result;
}

Element _keyed(String key) =>
    _elements().lastWhere((element) => element.widget.key == ValueKey(key));

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle([int milliseconds = 650]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
  await File(p.join(_output.path, '$name.png')).writeAsBytes(
    bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
  );
  image.dispose();
  _captures.add('$name.png');
}

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

bool _contains(Rect outer, Rect inner) =>
    inner.left >= outer.left - .5 &&
    inner.top >= outer.top - .5 &&
    inner.right <= outer.right + .5 &&
    inner.bottom <= outer.bottom + .5;

Widget _app() => TestApp(
  theme: appui.buildAppTheme(),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  scrollBehavior: const ui.BaseScrollBehavior(),
  builder: (context, child) => ValueListenableBuilder<double>(
    valueListenable: _textScale,
    child: child,
    builder: (context, scale, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: ui.LiquidGlassScope(
        enabled: true,
        quality: ui.LiquidGlassQuality.ultra,
        child: ui.LiquidGlassHost(
          enabled: true,
          child: flapp.StatusManager(
            topOffset: appui.windowHeaderHeight + ui.pageToolbarHeight,
            child: child!,
          ),
        ),
      ),
    ),
  ),
  home: Builder(
    key: _hostKey,
    builder: (context) => TestPage(
      child: Column(
        children: [
          const appui.WindowHeader(),
          Expanded(
            child: flapp.AppScaffold(
              title: context.l10n.onlineFixConfiguration,
              body: ListView(
                padding: const EdgeInsets.fromLTRB(
                  24,
                  flapp.pageContentTopInset,
                  24,
                  24,
                ),
                children: [
                  ui.generateSection(
                    items: [
                      ui.DecorationListItem(
                        title: Text(context.l10n.onlineFixConfiguration),
                        subtitle: Text(_onlineFixPath),
                        onPressed: () => _open(onlineFix: true),
                      ),
                      ui.DecorationListItem(
                        title: Text(context.l10n.v38Configuration),
                        subtitle: Text(_v38Path),
                        onPressed: () => _open(onlineFix: false),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);

Future<void> _installFixtures() async {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string(
        _onlineFixPath.replaceAll('\\', '/'),
        _onlineFixSource,
      ),
    )
    ..addFile(
      ArchiveFile.string('Binaries/Win64/OnlineFix64.dll', 'fixture-only'),
    );
  final zip = await File(p.join(_output.path, 'fixture', 'online-fix.zip'))
      .writeAsBytes(ZipEncoder().encode(archive));
  final digest = (await sha256.bind(zip.openRead()).first).toString();
  final plan = await _patching.prepareArchive(
    _target,
    zip.path,
    downloadId: 'offline-online-fix',
    archiveSha256: digest,
    kind: 'fix',
  );
  final installed = await _patching.executeInstall(plan);
  _onlineFixId = installed.installation.id;
  _require(
    installed.installation.archiveSha256 == digest &&
        installed.installation.files.contains(_onlineFixPath),
    'online-fix-installed-from-local-zip',
  );
  final v38 = await _patching.executeInstall(
    await _patching.prepareFiles(
      _target,
      {
        _v38Path: utf8.encode(_v38Source),
        _v38AppPath: utf8.encode(_v38AppSource),
      },
      downloadId: 'offline-v38',
      kind: 'v38',
    ),
  );
  _v38Id = v38.installation.id;
}

Future<void> _open({required bool onlineFix}) async {
  final configuration = onlineFix
      ? await _patching.loadOnlineFixConfiguration(_target, _onlineFixId)
      : await _patching.loadV38Configuration(_target, _v38Id);
  _route = ui.showModalSideSheet<bool>(
    context: _hostKey.currentContext!,
    builder: (_) => onlineFix
        ? OnlineFixConfigSheet(
            patching: _patching,
            configuration: configuration,
          )
        : V38ConfigSheet(patching: _patching, configuration: configuration),
  );
  await _settle();
}

String _languageKey(bool onlineFix) => onlineFix
    ? 'online-fix-field-$_onlineFixPath-Main-Language'
    : 'v38-field-$_v38Path-user::general-language';

flapp.FormRowTextField _languageField(bool onlineFix) =>
    _keyed(_languageKey(onlineFix)).widget as flapp.FormRowTextField;

ui.Switch get _languageSwitch =>
    _keyed('online-fix-language-enabled').widget as ui.Switch;

Element _booleanField(String key) =>
    _keyed('online-fix-field-$_onlineFixPath-Main-$key');

ui.Switch _booleanSwitch(String key) => _booleanField(key).widget as ui.Switch;

Future<void> _setBooleans({required bool overlay, required bool dlc}) async {
  _booleanSwitch('EnableOverlay').onChanged!(overlay);
  _booleanSwitch('UnlockAllDLC').onChanged!(dlc);
  await _settle();
  _require(
    _booleanSwitch('EnableOverlay').value == overlay &&
        _booleanSwitch('UnlockAllDLC').value == dlc,
    'boolean-drafts-overlay-$overlay-dlc-$dlc',
  );
}

Future<void> _checkBooleans(String prefix) async {
  _require(
    (_keyed('online-fix-field-$_onlineFixPath-Main-BuildId').widget
                as flapp.FormRowTextField)
            .controller!
            .text ==
        '0',
    '$prefix-zero-build-id-remains-text-input',
  );
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  for (final key in ['EnableOverlay', 'UnlockAllDLC']) {
    final toggle = _booleanField(key);
    _require(toggle.widget is ui.Switch, '$prefix-$key-shared-switch');
    final row = _elements().singleWhere(
      (element) =>
          element.widget is flapp.FormRow &&
          (element.widget as flapp.FormRow).title == key,
    );
    await Scrollable.ensureVisible(row, alignment: .5);
    await _settle(100);
    final label = _elements(row).singleWhere(
      (element) =>
          element.widget is Text && (element.widget as Text).data == key,
    );
    final rowRect = _rect(row);
    final toggleRect = _rect(toggle);
    final labelRect = _rect(label);
    _require(
      _contains(_rect(sheet), rowRect) &&
          _contains(rowRect, toggleRect) &&
          _contains(rowRect, labelRect) &&
          labelRect.right <= toggleRect.left,
      '$prefix-$key-label-and-switch-fit-row',
    );
  }
}

Future<void> _setLanguageEnabled(bool enabled) async {
  _languageSwitch.onChanged!(enabled);
  await _settle();
  _require(_languageSwitch.value == enabled, 'language-switch-$enabled');
  _require(
    _languageField(true).enabled == enabled &&
        ((_keyed('patch-language-choose').widget as IconButton).onPressed !=
                null) ==
            enabled,
    'language-input-and-presets-enabled-$enabled',
  );
}

Future<void> _captureTranslatedFields() async {
  flapp.SideSheetHeaderButton translationButton() =>
      _keyed('online-fix-translate-fields').widget
          as flapp.SideSheetHeaderButton;

  _require(!translationButton().selected, 'field-translation-starts-disabled');
  final translationRect = _rect(_keyed('online-fix-translate-fields'));
  final saveRect = _rect(_keyed('online-fix-save'));
  _require(
    translationRect.right <= saveRect.left &&
        (translationRect.center.dy - saveRect.center.dy).abs() < 1,
    'translation-button-before-save-in-header',
  );
  translationButton().onPressed!();
  await _settle();
  _require(translationButton().selected, 'field-translation-enabled');
  final labels = _elements()
      .map((element) => element.widget)
      .whereType<Text>()
      .map((text) => text.data)
      .toSet();
  _require(
    [
      '基本设置',
      '真实 AppID',
      '伪装 AppID',
      '游戏语言',
      '构建 ID',
      '解锁全部 DLC',
      'CustomSetting',
    ].every(labels.contains),
    'field-translation-uses-app-language-and-retains-unknown-keys',
  );
  _require(
    !_languageSwitch.value &&
        _languageField(true).controller!.text == 'english' &&
        _booleanSwitch('EnableOverlay').value &&
        !_booleanSwitch('UnlockAllDLC').value,
    'field-translation-preserves-current-values',
  );
  await Scrollable.ensureVisible(
    _keyed('online-fix-field-$_onlineFixPath-Main-RealAppId'),
    alignment: .3,
  );
  await _settle(200);
  await _capture('07-online-fix-translated-1280');
  translationButton().onPressed!();
  await _settle();
  _require(!translationButton().selected, 'field-translation-can-be-disabled');
  await _checkLanguage('online-fix-restored-original-labels', onlineFix: true);
}

Future<void> _captureV38TranslatedFields() async {
  flapp.SideSheetHeaderButton translationButton() =>
      _keyed('v38-translate-fields').widget as flapp.SideSheetHeaderButton;

  _require(
    !translationButton().selected,
    'v38-field-translation-starts-disabled',
  );
  final translationRect = _rect(_keyed('v38-translate-fields'));
  final saveRect = _rect(_keyed('v38-save'));
  _require(
    translationRect.right <= saveRect.left &&
        (translationRect.center.dy - saveRect.center.dy).abs() < 1,
    'v38-translation-button-before-save-in-header',
  );
  translationButton().onPressed!();
  await _settle();
  _require(translationButton().selected, 'v38-field-translation-enabled');
  final labels = _elements()
      .map((element) => element.widget)
      .whereType<Text>()
      .map((text) => text.data)
      .toSet();
  _require(
    [
      '用户设置',
      '账号名',
      'SteamID',
      '游戏语言',
      'future_user_key',
    ].every(labels.contains),
    'v38-field-translation-uses-app-language-and-retains-unknown-keys',
  );
  _require(
    _languageField(false).controller!.text == 'english',
    'v38-field-translation-preserves-current-language',
  );
  await _checkLanguage('v38-translated', onlineFix: false);
  await _capture('08-v38-translated-1280');
  translationButton().onPressed!();
  await _settle();
  _require(
    !translationButton().selected &&
        _elements().any(
          (element) =>
              element.widget is Text &&
              (element.widget as Text).data == '[user::general]',
        ),
    'v38-field-translation-restores-original-group',
  );
}

Future<void> _captureV38BooleanOptions() async {
  Future<void> selectAppFile() async {
    (_keyed('v38-file').widget as flapp.FormRowSelect<String>).onChanged!(
      _v38AppPath,
    );
    await _settle();
  }

  ui.Switch unlockAllSwitch() =>
      _keyed('v38-field-$_v38AppPath-app::dlcs-unlock_all').widget as ui.Switch;

  _textScale.value = 1;
  await windowManager.setSize(const Size(1280, 820));
  await _settle();
  await _open(onlineFix: false);
  await selectAppFile();
  _require(!unlockAllSwitch().value, 'v38-zero-boolean-starts-disabled');
  for (final (key, value) in [('build_id', '0'), ('revision', '1')]) {
    final field = _keyed('v38-field-$_v38AppPath-custom::extension-$key')
        .widget;
    _require(
      field is flapp.FormRowTextField && field.controller!.text == value,
      'v38-unknown-$key-remains-text-input',
    );
  }
  unlockAllSwitch().onChanged!(true);
  await _settle();
  _require(unlockAllSwitch().value, 'v38-boolean-draft-enabled');
  await _save(onlineFix: false);
  _require(
    await _matchesFile(
      _v38AppPath,
      _v38AppSource.replaceFirst('unlock_all=0', 'unlock_all=1'),
    ),
    'v38-boolean-save-keeps-numeric-encoding-and-unknown-fields',
  );
  await _open(onlineFix: false);
  await selectAppFile();
  _require(unlockAllSwitch().value, 'v38-boolean-remains-enabled-after-reopen');
  (_keyed('v38-translate-fields').widget as flapp.SideSheetHeaderButton)
      .onPressed!();
  await _settle();
  final row = _elements().singleWhere(
    (element) =>
        element.widget is flapp.FormRow &&
        (element.widget as flapp.FormRow).title == '解锁全部 DLC',
  );
  final toggle = _keyed('v38-field-$_v38AppPath-app::dlcs-unlock_all');
  final label = _elements(row).singleWhere(
    (element) =>
        element.widget is Text && (element.widget as Text).data == '解锁全部 DLC',
  );
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  _require(
    _contains(_rect(sheet), _rect(row)) &&
        _contains(_rect(row), _rect(toggle)) &&
        _rect(label).right <= _rect(toggle).left,
    'v38-boolean-translated-label-and-switch-fit-row',
  );
  _require(_errors.isEmpty, 'v38-boolean-options-no-rendering-errors');
  await _capture('09-v38-boolean-options-1280');
  Navigator.of(_keyed('v38-save')).pop();
  await _route;
  await _settle();
}

Future<void> _checkLanguage(String prefix, {required bool onlineFix}) async {
  if (onlineFix) await _checkBooleans(prefix);
  final field = _keyed(_languageKey(onlineFix));
  await Scrollable.ensureVisible(field, alignment: .45);
  await _settle(200);
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  final viewport = _captureKey.currentContext!.findRenderObject()! as RenderBox;
  final sheetRect = _rect(sheet);
  final fieldRect = _rect(field);
  final chooser = _keyed('patch-language-choose');
  _require(
    (sheetRect.right - viewport.size.width).abs() < 1 && sheetRect.width <= 560,
    '$prefix-shared-right-side-sheet',
  );
  _require(
    _contains(sheetRect, fieldRect) && _contains(sheetRect, _rect(chooser)),
    '$prefix-language-input-and-chooser-visible',
  );
  _require(
    _elements().any((element) => element.widget is PatchLanguageRow),
    '$prefix-shared-language-row',
  );
  if (onlineFix) {
    _require(
      _contains(sheetRect, _rect(_keyed('online-fix-language-enabled'))),
      '$prefix-language-switch-visible',
    );
  }
  _require(_errors.isEmpty, '$prefix-no-rendering-errors');
}

Future<Element> _openLanguages() async {
  (_keyed('patch-language-choose').widget as IconButton).onPressed!();
  await _settle();
  return _elements().singleWhere((element) => element.widget is ui.PopupMenu);
}

Future<void> _chooseLanguage(Element menu, String value) async {
  final entries = (menu.widget as ui.PopupMenu).items;
  final selected = entries.singleWhere((item) => item.subtitle == value);
  _require(selected.onPressed != null, '$value-preset-action-enabled');
  Navigator.of(menu).pop();
  selected.onPressed!();
  await _settle();
}

Future<void> _save({required bool onlineFix}) async {
  (_keyed(onlineFix ? 'online-fix-save' : 'v38-save').widget
          as flapp.SideSheetHeaderButton)
      .onPressed!();
  final saved = await _route;
  _require(saved == true, '${onlineFix ? 'online-fix' : 'v38'}-saved');
  await _settle();
}

Future<bool> _matchesFile(String path, String expected) async => listEquals(
  await File(p.join(_target.directory, path)).readAsBytes(),
  utf8.encode(expected),
);

Future<void> _captureMissingBackupUninstall() async {
  final game = await Directory(
    p.join(_output.path, 'fixture', 'missing-backup-game'),
  ).create(recursive: true);
  final target = PatchTarget(
    appId: 123457,
    directory: game.path,
    gameVersion: '100',
  );
  final configuration = File(p.join(game.path, 'OnlineFix.ini'));
  final original = File(p.join(game.path, 'api.dll'));
  final added = File(p.join(game.path, 'helper.txt'));
  const originalConfiguration = '[Main]\nLanguage=english\n';
  const patchedConfiguration = '[Main]\nLanguage=schinese\n';
  await configuration.writeAsString(originalConfiguration);
  await original.writeAsString('original-api');
  final archive = Archive()
    ..addFile(ArchiveFile.string('OnlineFix.ini', patchedConfiguration))
    ..addFile(ArchiveFile.string('api.dll', 'patched-api'))
    ..addFile(ArchiveFile.string('helper.txt', 'patch-added-file'));
  final zip = await File(
    p.join(_output.path, 'fixture', 'missing-backup-patch.zip'),
  ).writeAsBytes(ZipEncoder().encode(archive));
  final digest = (await sha256.bind(zip.openRead()).first).toString();
  final installed = await _patching.executeInstall(
    await _patching.prepareArchive(
      target,
      zip.path,
      downloadId: 'local-missing-backup',
      archiveSha256: digest,
      kind: 'fix',
      label: 'Local patch · missing original backup',
    ),
  );
  await File('${configuration.path}.bak').delete();
  final plan = await _patching.prepareUninstall(
    target,
    installed.installation.id,
  );
  _require(
    plan.preservedFiles.length == 1 &&
        plan.preservedFiles.single == 'OnlineFix.ini' &&
        plan.restoredFiles.contains('api.dll') &&
        plan.removedFiles.contains('helper.txt'),
    'missing-backup-uninstall-preserves-only-the-unavailable-original',
  );

  _textScale.value = 1;
  await windowManager.setSize(const Size(1280, 960));
  await _settle();
  final confirmation = showPatchUninstallSheet(
    _hostKey.currentContext!,
    plan,
    gameName: 'Fixture game · missing backup',
  );
  await _settle();
  final texts = _hostKey.currentContext!.l10n;
  _require(
    _elements().any(
          (element) =>
              element.widget is Text &&
              (element.widget as Text).data == texts.patchRestoreIncomplete,
        ) &&
        !_elements().any((element) => element.widget is ui.AlertDialog),
    'missing-backup-opens-the-uninstall-warning-without-an-error-dialog',
  );
  final sheet = _elements().singleWhere(
    (element) => element.widget is flapp.SideSheetScaffold,
  );
  final list = _elements(sheet)
      .singleWhere((element) => element.widget is ListView);
  final scroll = _elements(list).firstWhere(
    (element) => element is StatefulElement && element.state is ScrollableState,
  ) as StatefulElement;
  final position = (scroll.state as ScrollableState).position;
  position.jumpTo(position.maxScrollExtent);
  await _settle(150);
  final preserved = _elements(sheet).singleWhere(
    (element) =>
        element.widget is SelectableText &&
        (element.widget as SelectableText).data == 'OnlineFix.ini',
  );
  _require(
    _elements(sheet).any(
          (element) =>
              element.widget is Text &&
              (element.widget as Text).data == texts.patchWillPreserveFiles,
        ) &&
        _contains(_rect(sheet), _rect(preserved)),
    'missing-original-file-is-visible-in-the-uninstall-preserve-list',
  );
  _require(
    await configuration.readAsString() == patchedConfiguration &&
        await original.readAsString() == 'patched-api' &&
        await added.exists(),
    'missing-backup-confirmation-does-not-change-game-files',
  );
  await _capture('10-missing-backup-uninstall-1280');
  final confirm = _elements(sheet)
      .map((element) => element.widget)
      .whereType<flapp.SideSheetHeaderButton>()
      .singleWhere((button) => button.tooltip == texts.uninstall);
  _require(
    confirm.onPressed != null,
    'missing-backup-uninstall-remains-enabled',
  );
  confirm.onPressed!();
  _require(
    await confirmation == true,
    'missing-backup-uninstall-can-be-confirmed',
  );
  await _settle();
  final result = await _patching.executeUninstall(plan);
  _require(
    result.preservedFiles == 1 &&
        result.restoredFiles == 1 &&
        result.removedFiles == 1 &&
        await configuration.readAsString() == patchedConfiguration &&
        await original.readAsString() == 'original-api' &&
        !await added.exists() &&
        !await File('${original.path}.bak').exists() &&
        (await _patching.installedPatches(game.path)).isEmpty,
    'missing-backup-uninstall-completes-remaining-files-and-keeps-the-current-configuration',
  );
  _require(_errors.isEmpty, 'missing-backup-uninstall-no-rendering-errors');
}

Future<void> _runScenario() async {
  await _open(onlineFix: true);
  _require(
    _booleanSwitch('EnableOverlay').value &&
        !_booleanSwitch('UnlockAllDLC').value,
    'boolean-switches-load-true-and-false',
  );
  _require(
    !_languageSwitch.value &&
        !_languageField(true).enabled &&
        _languageField(true).controller!.text == 'english' &&
        (_keyed('patch-language-choose').widget as IconButton).onPressed ==
            null,
    'commented-language-starts-disabled-and-keeps-value',
  );
  await _checkLanguage('online-fix-disabled', onlineFix: true);
  await _capture('01-online-fix-disabled-1280');
  await _captureTranslatedFields();
  await _save(onlineFix: true);
  _require(
    await _matchesFile(_onlineFixPath, _onlineFixSource),
    'unchanged-save-keeps-commented-language-and-original-bytes',
  );

  await _open(onlineFix: true);
  await _setLanguageEnabled(true);
  await _checkLanguage('online-fix-menu', onlineFix: true);
  final menu = await _openLanguages();
  final presets = (menu.widget as ui.PopupMenu).items;
  _require(
    [
      'schinese',
      'tchinese',
      'english',
      'japanese',
    ].every((language) => presets.any((item) => item.subtitle == language)),
    'common-language-presets-present',
  );
  _require(
    presets.every((item) => item.subtitle != null),
    'language-switch-replaces-default-preset',
  );
  await _capture('02-online-fix-language-menu-1280');
  await _chooseLanguage(menu, 'schinese');
  _require(
    _languageField(true).controller!.text == 'schinese',
    'preset-updates-editable-value',
  );
  await _setBooleans(overlay: false, dlc: true);
  await _checkLanguage('online-fix-boolean-draft', onlineFix: true);
  await _capture('03-online-fix-schinese-1280');
  await _setBooleans(overlay: true, dlc: false);
  await _save(onlineFix: true);
  _require(
    await _matchesFile(
      _onlineFixPath,
      _onlineFixSource.replaceFirst('#Language=english', 'Language=schinese'),
    ),
    'preset-enables-only-language-line',
  );

  _textScale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle();
  await _open(onlineFix: true);
  _languageField(true).controller!.text = 'custom-game-language';
  await _checkLanguage('online-fix-custom-large-text', onlineFix: true);
  await _capture('04-online-fix-custom-large-text-760');
  await _save(onlineFix: true);
  final onlineFixSaved = _onlineFixSource.replaceFirst(
    '#Language=english',
    'Language=custom-game-language',
  );
  _require(
    await _matchesFile(_onlineFixPath, onlineFixSaved),
    'custom-language-preserves-unrelated-ini-content',
  );
  final snapshot = await _patching.loadOnlineFixConfiguration(
    _target,
    _onlineFixId,
  );
  _require(
    snapshot.files[_onlineFixPath] == onlineFixSaved,
    'online-fix-reloaded-snapshot-matches-saved-file',
  );
  final uninstall = await _patching.prepareUninstall(_target, _onlineFixId);
  _require(
    uninstall.preservedFiles.isEmpty,
    'online-fix-save-updates-managed-file-digest',
  );

  await _open(onlineFix: true);
  await _setLanguageEnabled(false);
  _require(
    _languageField(true).controller!.text == 'custom-game-language',
    'disabling-language-keeps-selection',
  );
  await _save(onlineFix: true);
  _require(
    await _matchesFile(
      _onlineFixPath,
      onlineFixSaved.replaceFirst(
        'Language=custom-game-language',
        '#Language=custom-game-language',
      ),
    ),
    'disabling-language-comments-only-language-line',
  );
  await _open(onlineFix: true);
  _require(
    !_languageSwitch.value &&
        _languageField(true).controller!.text == 'custom-game-language',
    'reopen-preserves-disabled-language-selection',
  );
  await _setLanguageEnabled(true);
  await _save(onlineFix: true);
  _require(
    await _matchesFile(_onlineFixPath, onlineFixSaved),
    'reenabling-language-restores-selected-language-line',
  );

  _textScale.value = 1;
  await windowManager.setSize(const Size(1280, 820));
  await _settle();
  await _open(onlineFix: false);
  await _captureV38TranslatedFields();
  await _checkLanguage('v38-menu', onlineFix: false);
  final v38Menu = await _openLanguages();
  await _capture('05-v38-language-menu-1280');
  await _chooseLanguage(v38Menu, 'japanese');
  await _save(onlineFix: false);
  _require(
    await _matchesFile(
      _v38Path,
      _v38Source.replaceFirst('language=english', 'language=japanese'),
    ),
    'v38-language-preset-saves-with-comments-preserved',
  );

  _textScale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle();
  await _open(onlineFix: false);
  _languageField(false).controller!.text = 'custom-v38-language';
  await _checkLanguage('v38-custom-large-text', onlineFix: false);
  await _capture('06-v38-custom-large-text-760');
  await _save(onlineFix: false);
  _require(
    await _matchesFile(
      _v38Path,
      _v38Source.replaceFirst(
        'language=english',
        'language=custom-v38-language',
      ),
    ),
    'v38-custom-language-saves',
  );
  await _captureV38BooleanOptions();
  await _captureMissingBackupUninstall();
  _require(_networkAttempts == 0, 'no-network-attempts');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _output = Directory(Platform.environment['FLSTEAMLUA_VISUAL_OUTPUT']!);
  await _output.create(recursive: true);
  FlutterError.onError = (details) => _errors.add(details.toString());
  graphics.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  final previousOverrides = HttpOverrides.current;
  HttpOverrides.global = _OfflineOverrides();
  final deadline = Timer(const Duration(seconds: 75), () => exit(124));
  SettingsStore? settings;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    settings = SettingsStore(paths);
    await settings.set('language', 'zh');
    final game = await Directory(p.join(_output.path, 'fixture', 'game'))
        .create(recursive: true);
    _target = PatchTarget(
      appId: 123456,
      directory: game.path,
      gameVersion: '100',
    );
    _patching = PatchingService(paths: paths, settings: settings);
    await _installFixtures();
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
    runApp(RepaintBoundary(key: _captureKey, child: _app()));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _settle();
    await _runScenario();
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    settings?.dispose();
    HttpOverrides.global = previousOverrides;
    _textScale.dispose();
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'steamIpc': false,
        'network': false,
        'inputInjection': false,
      }),
    );
    deadline.cancel();
    exit(code);
  }
}
