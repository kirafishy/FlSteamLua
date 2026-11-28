import 'package:flutter/foundation.dart';

import '../../core/game_entry.dart';
import '../library/library_service.dart' show SteamLocalAccount;
import 'achievement_models.dart';
import 'local_achievement_session.dart';
import 'worker_session.dart';

class AchievementService extends ChangeNotifier {
  AchievementService({
    String? workerExecutable,
    String? bridgeLibrary,
    WorkerSessionFactory? sessionFactory,
    this.accountReader,
  }) : _factory =
           sessionFactory ??
           ((appId, steamPath) => SteamWorkerSession.start(
             appId,
             steamPath,
             executable: workerExecutable,
             bridgeLibrary: bridgeLibrary,
           ));

  final WorkerSessionFactory _factory;
  final Future<List<SteamLocalAccount>> Function()? accountReader;
  AchievementWorkerSession? _session;
  LocalAchievementSession? _localSession;
  AchievementEditMode _mode = AchievementEditMode.online;
  String? _accountId;
  String _language = 'english';
  List<SteamLocalAccount> _accounts = const [];
  GameEntry? _game;
  AchievementSnapshot? _data;
  final Map<String, bool> _pending = {};
  final Map<String, num> _pendingStats = {};
  final Map<String, DateTime?> _pendingTimes = {};
  String _steamPath = '';
  Object? _error;
  bool _loading = false;
  bool _saving = false;

  GameEntry? get game => _game;
  AchievementSnapshot? get data => _data;
  Map<String, bool> get pending => Map.unmodifiable(_pending);
  Map<String, num> get pendingStats => Map.unmodifiable(_pendingStats);
  Map<String, DateTime?> get pendingTimes => Map.unmodifiable(_pendingTimes);
  AchievementEditMode get mode => _mode;
  String? get accountId => _accountId;
  List<SteamLocalAccount> get accounts => List.unmodifiable(_accounts);
  int get changeCount =>
      {..._pending.keys, ..._pendingTimes.keys}.length + _pendingStats.length;
  Object? get error => _error;
  bool get isLoading => _loading;
  bool get isSaving => _saving;
  bool get hasChanges => changeCount > 0;

  static String accountIdOf(SteamLocalAccount account) {
    final id = BigInt.tryParse(account.steamId);
    final accountId = id == null ? null : id - BigInt.from(76561197960265728);
    if (accountId == null ||
        accountId <= BigInt.zero ||
        accountId > BigInt.from(0xffffffff)) {
      throw const FormatException('Invalid Steam account ID');
    }
    return accountId.toString();
  }

  Future<void> loadAccounts() async {
    _accounts = await accountReader?.call() ?? const [];
    notifyListeners();
  }

  bool effectiveAchieved(Achievement item) =>
      _pending[item.id] ?? item.achieved;
  bool isAchievementKnown(Achievement item) =>
      item.stateKnown || _pending.containsKey(item.id);
  bool isStatKnown(GameStat item) =>
      item.valueKnown || _pendingStats.containsKey(item.id);
  DateTime? effectiveUnlockedAt(Achievement item) =>
      _pendingTimes.containsKey(item.id)
      ? _pendingTimes[item.id]
      : item.unlockedAt;

  Future<void> load(
    GameEntry game, {
    required String steamPath,
    AchievementEditMode? mode,
    String? accountId,
    String language = 'english',
  }) async {
    if (_loading || _saving) {
      throw StateError('An achievement operation is already running');
    }
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final nextMode = mode ?? _mode;
      final nextAccount = nextMode == AchievementEditMode.offline
          ? accountId ?? _accountId
          : null;
      if (_game?.appId != game.appId ||
          _steamPath != steamPath ||
          _mode != nextMode ||
          _accountId != nextAccount ||
          nextMode == AchievementEditMode.offline ||
          _session == null) {
        await _session?.close();
        _session = null;
        _data = null;
        _pending.clear();
        _pendingStats.clear();
        _pendingTimes.clear();
        _localSession = null;
        _game = game;
        _steamPath = steamPath;
        _mode = nextMode;
        _accountId = nextAccount;
        _language = language;
        if (nextMode == AchievementEditMode.offline) {
          await loadAccounts();
          final recent =
              _accounts.where((item) => item.mostRecent).firstOrNull ??
              _accounts.firstOrNull;
          _accountId ??= recent == null ? null : accountIdOf(recent);
          if (_accountId == null) {
            throw StateError('No local Steam account is available');
          }
          _localSession = LocalAchievementSession(
            appId: game.appId,
            steamPath: steamPath,
            accountId: _accountId!,
            language: language,
          );
        } else {
          _session = await _factory(game.appId, steamPath);
        }
      }
      final snapshot = _mode == AchievementEditMode.offline
          ? await _localSession!.load()
          : await _session!.load();
      if (snapshot.appId != game.appId) {
        throw StateError('Steam returned data for a different game');
      }
      _data = snapshot;
      _pending.clear();
      _pendingStats.clear();
      _pendingTimes.clear();
    } catch (error) {
      _error = error;
      final failedSession = _session;
      _session = null;
      await failedSession?.close();
      rethrow;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> reload() {
    final selected = _game;
    if (selected == null) throw StateError('Select a game first');
    return load(
      selected,
      steamPath: _steamPath,
      mode: _mode,
      accountId: _accountId,
      language: _language,
    );
  }

  void setAchievement(String id, bool achieved) {
    if (_loading || _saving) throw StateError('Wait for the current operation');
    final achievement = _data?.achievements
        .where((a) => a.id == id)
        .firstOrNull;
    if (achievement == null) {
      throw ArgumentError.value(id, 'id', 'Unknown achievement');
    }
    if (isAchievementKnown(achievement) &&
        effectiveAchieved(achievement) == achieved) {
      return;
    }
    if (achieved == achievement.achieved && achievement.stateKnown) {
      _pending.remove(id);
      _pendingTimes.remove(id);
    } else {
      _pending[id] = achieved;
      if (_mode == AchievementEditMode.offline) {
        if (!achieved) {
          _pendingTimes[id] = null;
        } else if (!achievement.stateKnown || !achievement.achieved) {
          _pendingTimes[id] = DateTime.fromMillisecondsSinceEpoch(
            DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
            isUtc: true,
          );
        }
      }
    }
    notifyListeners();
  }

  void setAchievementTime(String id, DateTime? value) {
    if (_mode != AchievementEditMode.offline) {
      throw StateError('Time editing requires offline mode');
    }
    if (_loading || _saving) throw StateError('Wait for the current operation');
    final item = _data?.achievements.where((item) => item.id == id).firstOrNull;
    if (item == null || !isAchievementKnown(item) || !effectiveAchieved(item)) {
      throw StateError('Unlock the achievement before editing its time');
    }
    final stamp = value?.toUtc();
    if (stamp != null &&
        (stamp.millisecondsSinceEpoch ~/ 1000 <= 0 ||
            stamp.millisecondsSinceEpoch ~/ 1000 > 0xffffffff)) {
      throw const FormatException('Unlock time is outside the supported range');
    }
    final normalized = stamp == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            stamp.millisecondsSinceEpoch ~/ 1000 * 1000,
            isUtc: true,
          );
    if (normalized == item.unlockedAt) {
      _pendingTimes.remove(id);
    } else {
      _pendingTimes[id] = normalized;
    }
    notifyListeners();
  }

  void setStat(String id, num value) {
    if (_loading || _saving) throw StateError('Wait for the current operation');
    final stat = _data?.stats.where((s) => s.id == id).firstOrNull;
    if (stat == null) throw ArgumentError.value(id, 'id', 'Unknown statistic');
    if (!value.isFinite ||
        (stat.type == StatType.floating &&
            value.abs() > 3.4028234663852886e38) ||
        (stat.type == StatType.integer &&
            (value != value.round() ||
                value < -2147483648 ||
                value > 2147483647)) ||
        (stat.minimum != null && value < stat.minimum!) ||
        (stat.maximum != null && value > stat.maximum!)) {
      throw ArgumentError.value(value, 'value', 'Outside the statistic range');
    }
    if (value == stat.value && stat.valueKnown) {
      _pendingStats.remove(id);
    } else {
      _pendingStats[id] = value;
    }
    notifyListeners();
  }

  void discardChanges() {
    if (_saving) return;
    _pending.clear();
    _pendingStats.clear();
    _pendingTimes.clear();
    notifyListeners();
  }

  Future<void> save() async {
    if ((_mode == AchievementEditMode.online
            ? _session == null
            : _localSession == null) ||
        _game == null) {
      throw StateError('Select a game first');
    }
    if (_loading || _saving) {
      throw StateError('An achievement operation is already running');
    }
    if (!hasChanges) return;
    _saving = true;
    _error = null;
    notifyListeners();
    final desiredAchievements = Map<String, bool>.from(_pending);
    final desiredStats = Map<String, num>.from(_pendingStats);
    final desiredTimes = Map<String, DateTime?>.from(_pendingTimes);
    try {
      final AchievementSnapshot confirmed;
      if (_mode == AchievementEditMode.offline) {
        await _localSession!.save(
          desiredAchievements,
          desiredStats,
          desiredTimes,
        );
        confirmed = await _localSession!.load();
      } else {
        await _session!.save(desiredAchievements, desiredStats);
        confirmed = await _session!.load();
      }
      for (final change in desiredAchievements.entries) {
        final actual = confirmed.achievements
            .where((a) => a.id == change.key)
            .firstOrNull;
        if (actual == null ||
            !actual.stateKnown ||
            actual.achieved != change.value) {
          throw StateError('Steam did not confirm achievement ${change.key}');
        }
      }
      for (final change in desiredStats.entries) {
        final actual = confirmed.stats
            .where((s) => s.id == change.key)
            .firstOrNull;
        final expected = actual?.type == StatType.floating
            ? (ByteData(
                4,
              )..setFloat32(0, change.value.toDouble())).getFloat32(0)
            : change.value;
        if (actual == null || !actual.valueKnown || actual.value != expected) {
          throw StateError('Steam did not confirm statistic ${change.key}');
        }
      }
      for (final change in desiredTimes.entries) {
        final actual = confirmed.achievements
            .where((item) => item.id == change.key)
            .firstOrNull;
        if (actual == null || actual.unlockedAt != change.value) {
          throw StateError('Local achievement time was not saved');
        }
      }
      _data = confirmed;
      _pending.clear();
      _pendingStats.clear();
      _pendingTimes.clear();
    } catch (error) {
      _error = error;
      rethrow;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<SteamTickets> extractTickets({
    required int appId,
    required String steamPath,
  }) async {
    final session = await _factory(appId, steamPath);
    try {
      return await session.tickets();
    } finally {
      await session.close();
    }
  }

  Future<void> close() async {
    await _session?.close();
    _session = null;
    _localSession = null;
  }

  @override
  void dispose() {
    final session = _session;
    _session = null;
    session?.close();
    super.dispose();
  }
}
