import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/presentation/theme.dart' as appui;
import 'package:fl_steam_lua/app/presentation/window_header.dart' as appui;
import 'package:fl_steam_lua/l10n/localization.dart';

// Offline rendering of history removal through the production LAN page/service.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as graphics;

import 'package:crypto/crypto.dart';
import 'package:fl_steam_lua/core/app_paths.dart';
import 'package:fl_steam_lua/core/settings_store.dart';
import 'package:fl_steam_lua/core/task_center.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_engine_client.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_page.dart';
import 'package:fl_steam_lua/features/lan_transfer/lan_transfer_service.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../test/helpers/prism_test_app.dart';

final _captureKey = GlobalKey();
final _scale = ValueNotifier<double>(1);
final _assertions = <String, bool>{};
final _captures = <String>[];
final _errors = <String>[];
final _geometry = <String, Object?>{};
late Directory _output;
late LanTransferService _service;
late SettingsStore _settings;
var _networkAttempts = 0;
const _coverUrl = 'https://fixture.invalid/lan-history-cover.png';
const _completed = 'send:completed';
const _failed = 'receive:failed';
const _cancelled = 'send:cancelled';
const _paused = 'send:paused';

class _OfflineOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      _networkAttempts++;
      throw StateError('LAN history fixture must remain offline');
    };
    return client;
  }
}

Map<String, dynamic> _session(String id, String name, String status, int age) =>
    {
      'id': id,
      'bundleId': id.split(':').last,
      'appId': 42,
      'gameName': name,
      'coverUrl': _coverUrl,
      'direction': id.startsWith('receive:') ? 'receive' : 'send',
      'peerId': 'fixture-peer',
      'peerAlias': '离线设备',
      'peerAddress': '127.0.0.1',
      'peerFingerprint': 'FIXTURE-PEER',
      'status': status,
      'totalBytes': 1024 * 1024,
      'transferredBytes': status == 'completed' ? 1024 * 1024 : 524288,
      'totalChunks': 4,
      'completedChunks': status == 'completed' ? 4 : 2,
      'canPause': true,
      'createdAt': 1796576400 - age,
      'revision': 1,
    };

class _Engine implements LanTransferEngineTransport {
  final _events = StreamController<LanTransferEngineEvent>.broadcast();
  final sessions = <Map<String, dynamic>>[
    _session(_completed, '已完成传输样本', 'completed', 0),
    _session(_failed, '失败传输样本', 'failed', 1),
    _session(_cancelled, '已取消传输样本', 'cancelled', 2),
    _session(_paused, '保留的暂停传输', 'paused', 3),
  ];
  final requests = <(String, Map<String, dynamic>)>[];
  var running = false;
  var _closed = false;
  var _revision = 1;

  @override
  Stream<LanTransferEngineEvent> get events => _events.stream;
  @override
  bool get isRunning => running;
  @override
  Future<void> start(String dataDir) async => running = true;

  @override
  Future<dynamic> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    requests.add((method, params));
    switch (method) {
      case 'configure':
        return {'fingerprint': 'FIXTURE-SELF', 'receiving': false};
      case 'session.list':
        return {'sessions': sessions};
      case 'discovery.start':
        _events.add(
          const LanTransferEngineEvent('peers.changed', {
            'value': [
              {
                'id': 'fixture-peer',
                'alias': '离线设备',
                'address': '127.0.0.1',
                'fingerprint': 'FIXTURE-PEER',
                'trusted': true,
              },
            ],
          }),
        );
        return {'running': true};
      case 'cache.stats':
        return {'bytes': 16384, 'files': 2};
      case 'history.clear':
        final ids = (params['sessionIds'] as List?)?.cast<String>().toSet();
        final removed = <String>[
          for (final session in sessions)
            if (session['status'] != 'paused' &&
                (ids == null || ids.contains(session['id'])))
              session['id'] as String,
        ];
        sessions.removeWhere((session) => removed.contains(session['id']));
        return {'removedIds': removed, 'revision': ++_revision};
      default:
        throw StateError('Unexpected fixture engine request: $method');
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    running = false;
    await _events.close();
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
    _elements().singleWhere((element) => element.widget.key == ValueKey(key));

bool _hasKey(String key) =>
    _elements().any((element) => element.widget.key == ValueKey(key));

Element _text(String text) => _elements().singleWhere(
  (element) => element.widget is Text && (element.widget as Text).data == text,
);

Rect _rect(Element element) {
  final box = element.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

void _require(bool value, String name) {
  _assertions[name] = value;
  if (!value) throw StateError(name);
}

Future<void> _settle([int milliseconds = 450]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Future<void> _until(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('LAN history fixture timed out');
    }
    await _settle(30);
  }
}

void _press(String key) =>
    (_keyed(key).widget as flapp.DashboardIconButton).onPressed!();

ScrollPosition _outerPosition() =>
    _elements(
          _elements().singleWhere(
            (element) => element.widget is LanTransferPage,
          ),
        )
        .whereType<StatefulElement>()
        .map((element) => element.state)
        .whereType<ScrollableState>()
        .first
        .position;

Future<void> _showHistory() async {
  final outer = _outerPosition();
  outer.jumpTo(outer.maxScrollExtent);
  await _settle();
  final page = _elements()
      .map((element) => element.widget)
      .whereType<PageView>()
      .single;
  final controller = page.controller!;
  await _until(
    () => controller.hasClients && controller.position.hasViewportDimension,
  );
  final segment = _elements()
      .map((element) => element.widget)
      .whereType<ui.SegmentedControl<int>>()
      .single;
  segment.onChanged(1);
  await _until(() => (controller.page! - 1).abs() < .001);
  await _settle();
  _geometry['history-viewport'] = {
    'windowSize': _rect(_captureKey.currentContext! as Element).size.toString(),
    'outerOffset': outer.pixels,
    'outerMaximum': outer.maxScrollExtent,
    'page': controller.page,
    'pageViewport': controller.position.viewportDimension,
  };
}

Future<void> _capture(String name) async {
  final boundary =
      _captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1.25);
  try {
    final bytes = await image.toByteData(format: graphics.ImageByteFormat.png);
    await File(p.join(_output.path, '$name.png')).writeAsBytes(
      bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      flush: true,
    );
    _captures.add('$name.png');
  } finally {
    image.dispose();
  }
}

Widget _app() => TestApp(
  theme: appui.buildAppTheme().copyWith(platform: TargetPlatform.windows),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  scrollBehavior: const ui.BaseScrollBehavior(),
  builder: (context, child) => ValueListenableBuilder<double>(
    valueListenable: _scale,
    child: child,
    builder: (context, scale, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: flapp.StatusManager(child: child!),
    ),
  ),
  home: TestPage(
    child: Column(
      children: [
        const appui.WindowHeader(),
        Expanded(
          child: LanTransferPage(
            service: _service,
            settings: _settings,
            games: const [],
          ),
        ),
      ],
    ),
  ),
);

Future<void> _scenario(_Engine engine) async {
  await _until(() => _service.initialized && _service.sessions.length == 4);
  await _showHistory();
  final trustedPeer = _service.peers.single;
  await _capture('01-lan-history-controls-1280');
  for (final id in [_completed, _failed, _cancelled]) {
    _require(
      _hasKey('lan-clear-history-$id'),
      'terminal-$id-has-an-individual-clear-action',
    );
  }
  _require(
    !_hasKey('lan-clear-history-$_paused'),
    'paused-session-has-no-history-removal-action',
  );
  final before = _rect(_text('失败传输样本')).top;
  _press('lan-clear-history-$_completed');
  await _until(() => _service.sessions.length == 3);
  await _settle(80);
  final middle = _rect(_text('失败传输样本')).top;
  await _capture('02-lan-history-removal-intermediate-1280');
  await _settle();
  final after = _rect(_text('失败传输样本')).top;
  _require(after < before - 1, 'individual-removal-closes-the-list-gap');
  _require(
    middle < before && middle > after,
    'individual-removal-has-a-continuous-intermediate-layout',
  );
  _geometry['next-history-row'] = {
    'before': before,
    'middle': middle,
    'after': after,
  };
  _require(
    engine.requests
            .where((request) => request.$1 == 'history.clear')
            .single
            .$2['sessionIds']
            .toString() ==
        '[$_completed]',
    'individual-action-selects-only-its-session',
  );
  _scale.value = 1.5;
  await windowManager.setSize(const Size(760, 560));
  await _settle(700);
  _outerPosition().jumpTo(_outerPosition().maxScrollExtent);
  await _settle();
  _require(_errors.isEmpty, 'narrow-large-text-has-no-rendering-errors');
  await _capture('03-lan-history-after-removal-large-text-760');
  _press('lan-clear-history');
  await _until(() => _service.sessions.length == 1);
  await _settle();
  final texts = localizationsFor('zh');
  _require(
    _elements().any(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data == texts.lanHistoryEmpty,
    ),
    'clearing-all-history-shows-the-shared-empty-row',
  );
  _require(
    (_keyed('lan-clear-history').widget as flapp.DashboardIconButton)
            .onPressed ==
        null,
    'bulk-action-is-disabled-without-removable-history',
  );
  _require(
    _service.activeSessions.single.id == _paused &&
        engine.sessions.single['id'] == _paused,
    'clearing-history-retains-the-paused-transfer',
  );
  _require(
    trustedPeer.trusted && identical(_service.peers.single, trustedPeer),
    'clearing-history-retains-the-trusted-device',
  );
  _require(
    engine.requests.every(
      (request) => !{
        'cache.clear',
        'session.cancel',
        'session.pause',
        'session.resume',
        'trust.set',
      }.contains(request.$1),
    ),
    'history-actions-do-not-change-transfers-cache-or-pairing',
  );
  _require(
    await _service.chunkCacheStats() == (bytes: 16384, files: 2),
    'resume-cache-statistics-are-preserved',
  );
  _require(_networkAttempts == 0, 'no-network-attempts');
  await _capture('04-lan-history-cleared-large-text-760');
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
  final deadline = Timer(const Duration(seconds: 50), () => exit(124));
  final tasks = TaskCenter();
  final engine = _Engine();
  LibraryService? library;
  var code = 0;
  try {
    final paths = AppPaths(p.join(_output.path, 'fixture', 'app'));
    await paths.initialize();
    _settings = SettingsStore(paths);
    final steam = await Directory(
      p.join(_output.path, 'fixture', 'Steam', 'steamapps'),
    ).create(recursive: true);
    await _settings.set('steamPath', steam.parent.path);
    await _settings.set('language', 'zh');
    await _settings.set('coverCdn', 'direct');
    final digest = sha256.convert(utf8.encode(_coverUrl)).toString();
    final cover = File(paths.file('cache/covers/network-$digest.img'));
    await cover.parent.create(recursive: true);
    await cover.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jVmoAAAAASUVORK5CYII=',
      ),
    );
    library = LibraryService(
      paths: paths,
      settings: _settings,
      processSnapshotReader: () async => [],
    );
    _service = LanTransferService(
      paths: paths,
      settings: _settings,
      library: library,
      tasks: tasks,
      engine: engine,
    );
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1280, 900),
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
    await _scenario(engine);
  } catch (error, stack) {
    _errors.add('$error\n$stack');
    code = 1;
  } finally {
    runApp(const SizedBox.shrink());
    await _settle(50);
    if (library != null) {
      await _service.shutdown();
      _service.dispose();
      library.dispose();
      _settings.dispose();
    }
    await engine.close();
    tasks.dispose();
    _scale.dispose();
    HttpOverrides.global = previousOverrides;
    if (_errors.isNotEmpty || _assertions.containsValue(false)) code = 1;
    await File(p.join(_output.path, 'render-result.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'exit': code,
        'errors': _errors,
        'assertions': _assertions,
        'captures': _captures,
        'geometry': _geometry,
        'networkAttempts': _networkAttempts,
        'network': false,
        'steamIpc': false,
        'inputInjection': false,
      }),
      encoding: utf8,
      flush: true,
    );
    deadline.cancel();
    exit(code);
  }
}
