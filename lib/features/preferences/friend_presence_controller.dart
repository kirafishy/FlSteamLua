import 'package:flutter/foundation.dart';

import 'friend_presence_settings.dart';

class FriendPresenceController extends ChangeNotifier {
  FriendPresenceController(this._settings);

  final FriendPresenceSettings _settings;
  String _root = '';
  bool? _enabled;
  Object? _error;
  bool _loading = false;
  bool _saving = false;
  bool _disposed = false;
  int _generation = 0;

  bool? get enabled => _enabled;
  Object? get error => _error;
  bool get busy => _loading || _saving;

  Future<void> load(String root, {bool force = false}) async {
    if (_root == root && !force) return;
    final generation = ++_generation;
    _root = root;
    _enabled = null;
    _error = null;
    _loading = root.isNotEmpty;
    _emit();
    if (root.isEmpty) return;
    try {
      final enabled = await _settings.read(root);
      if (generation == _generation) _enabled = enabled;
    } catch (error) {
      if (generation == _generation) _error = error;
    } finally {
      if (generation == _generation) {
        _loading = false;
        _emit();
      }
    }
  }

  Future<void> save(bool enabled) async {
    final root = _root;
    _saving = true;
    _error = null;
    _emit();
    try {
      await _settings.write(root, enabled);
      if (_root == root) await load(root, force: true);
    } catch (error) {
      if (_root == root) _error = error;
    } finally {
      _saving = false;
      _emit();
    }
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
