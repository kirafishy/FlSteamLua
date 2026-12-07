import 'dart:async';

import 'package:flutter/foundation.dart';

import 'settings_store.dart';
import 'steam_process_actions.dart';

class SteamClientStatus extends ChangeNotifier {
  SteamClientStatus({required this.actions, required this.settings});

  final SteamProcessActions actions;
  final SettingsStore settings;
  bool? running;
  bool busy = false;
  Object? error;
  Timer? _timer;
  Future<void>? _pendingRefresh;
  String _observedPath = '';
  bool _disposed = false;
  bool _foreground = true;

  void start() {
    if (_disposed || _timer != null) return;
    _observedPath = settings.steamPath;
    settings.addListener(_settingsChanged);
    _schedule();
    unawaited(refresh());
  }

  void setForeground(bool value) {
    if (_disposed || _foreground == value) return;
    _foreground = value;
    if (_timer == null) return;
    _schedule();
    if (value) unawaited(refresh());
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer.periodic(Duration(seconds: _foreground ? 5 : 30), (_) {
      if (!busy) unawaited(refresh());
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    settings.removeListener(_settingsChanged);
  }

  void _settingsChanged() {
    if (_observedPath == settings.steamPath) return;
    _observedPath = settings.steamPath;
    unawaited(_refreshChangedPath());
  }

  Future<void> _refreshChangedPath() async {
    await _pendingRefresh;
    if (!_disposed && !busy) await refresh();
  }

  Future<void> refresh() {
    if (_disposed || busy) return Future.value();
    return _pendingRefresh ??= _refresh().whenComplete(() {
      _pendingRefresh = null;
    });
  }

  Future<void> _refresh() async {
    final previousRunning = running;
    final previousError = error;
    await _readRunning();
    if (!_disposed &&
        (running != previousRunning ||
            error?.runtimeType != previousError?.runtimeType ||
            error?.toString() != previousError?.toString())) {
      notifyListeners();
    }
  }

  Future<void> _readRunning() async {
    try {
      final value = await actions.isRunning();
      if (_disposed) return;
      running = value;
      error = null;
    } catch (failure) {
      if (_disposed) return;
      running = null;
      error = failure;
    }
  }

  Future<void> activate() async {
    if (_disposed || busy) return;
    busy = true;
    notifyListeners();
    try {
      await _pendingRefresh;
      if (_disposed) return;
      final active = await actions.isRunning();
      if (_disposed) return;
      running = active;
      error = null;
      if (active) {
        await actions.restart();
      } else {
        await actions.start();
      }
      await _readRunning();
    } catch (failure) {
      await _readRunning();
      if (!_disposed) error = failure;
      rethrow;
    } finally {
      if (!_disposed) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    stop();
    _disposed = true;
    super.dispose();
  }
}
