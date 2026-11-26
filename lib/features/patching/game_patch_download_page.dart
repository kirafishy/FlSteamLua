part of 'patching_page.dart';

class GamePatchDownloadPage extends StatelessWidget {
  const GamePatchDownloadPage({
    super.key,
    required this.tasks,
    required this.tools,
    required this.library,
    this.game,
    this.games = const [],
  });

  final TaskCenter tasks;
  final ToolsService tools;
  final PatchLibrary library;
  final GameEntry? game;
  final List<GameEntry> games;

  @override
  Widget build(BuildContext context) => _PatchPage(
    tasks: tasks,
    tools: tools,
    library: library,
    game: game,
    games: games,
    manager: false,
  );
}
