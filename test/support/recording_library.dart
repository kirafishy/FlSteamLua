import 'package:fl_steam_lua/core/game_entry.dart';
import 'package:fl_steam_lua/features/library/library_service.dart';

/// Keeps tests of file consumers independent from Steam catalogue discovery.
class RecordingLibrary extends LibraryService {
  RecordingLibrary({required super.paths, required super.settings});

  List<GameEntry> entries = const [];
  final reconciliations = <Set<int>>[];

  @override
  List<GameEntry> get games => entries;

  @override
  Future<void> refreshLuaApps(Iterable<int> appIds) async {
    reconciliations.add(appIds.toSet());
  }
}
