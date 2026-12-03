part of 'patching_page.dart';

class GamePatchDownloadPage extends StatelessWidget {
  const GamePatchDownloadPage({
    super.key,
    required this.tasks,
    required this.tools,
    required this.library,
    required this.patching,
    this.initialSource = PatchAcquisitionSource.catalog,
    this.game,
    this.games = const [],
  });

  final TaskCenter tasks;
  final ToolsService tools;
  final PatchLibrary library;
  final PatchingService patching;
  final PatchAcquisitionSource initialSource;
  final GameEntry? game;
  final List<GameEntry> games;

  @override
  Widget build(BuildContext context) => _PatchPage(
    tasks: tasks,
    tools: tools,
    library: library,
    patching: patching,
    initialSource: initialSource,
    game: game,
    games: games,
    manager: false,
  );
}
