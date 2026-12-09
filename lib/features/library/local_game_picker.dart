import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../../core/game_entry.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'game_picker_sheet.dart';

/// The local library available to routes and sheets, supplied above Navigator.
class LocalGameCatalog extends InheritedWidget {
  const LocalGameCatalog({
    super.key,
    required this.games,
    required super.child,
  });

  final List<GameEntry> games;

  static LocalGameCatalog? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocalGameCatalog>();

  @override
  bool updateShouldNotify(LocalGameCatalog oldWidget) =>
      games != oldWidget.games;
}

/// A game can belong to both lists, but is only offered once by AppID.
List<GameEntry> localPickerGames(Iterable<GameEntry> games) {
  final byId = <int, GameEntry>{};
  for (final game in games) {
    if (!game.hasLua && !game.isInstalled) continue;
    final previous = byId[game.appId];
    byId[game.appId] = previous == null
        ? game
        : previous.copyWith(
            luaPath: game.luaPath,
            installPath: game.installPath,
            executablePath: game.executablePath,
            libraryPath: game.libraryPath,
            isInstalled: previous.isInstalled || game.isInstalled,
          );
  }
  return byId.values.toList()..sort((a, b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName == 0 ? a.appId.compareTo(b.appId) : byName;
  });
}

class LocalGamePickerButton extends StatelessWidget {
  const LocalGamePickerButton({
    super.key,
    required this.onSelected,
    this.enabled = true,
    this.selectedAppId,
  });

  final ValueChanged<GameEntry> onSelected;
  final bool enabled;
  final int? selectedAppId;

  @override
  Widget build(BuildContext context) {
    final catalog = LocalGameCatalog.maybeOf(context);
    return flapp.DashboardIconButton(
      glyph: flapp.AppGlyphs.appsList,
      tooltip: context.l10n.chooseLocalGame,
      onPressed: enabled && catalog != null
          ? () async {
              final game = await showGamePickerSheet(
                context,
                localPickerGames(catalog.games),
                title: context.l10n.chooseLocalGame,
                emptyLabel: context.l10n.noLocalGamesForPicker,
                selectedAppId: selectedAppId,
              );
              if (context.mounted && game != null) onSelected(game);
            }
          : null,
    );
  }
}

/// AppID input retains manual typing and adds the shared local library picker.
/// Composes FormRowTextField like FlClash's FormRowSecretTextField.
class AppIdPickerField extends StatefulWidget {
  const AppIdPickerField({
    super.key,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.hintText,
    this.enabled = true,
    this.autofocus = false,
    this.textInputAction,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
    this.onFieldSubmitted,
    this.onGamePicked,
  }) : assert(controller == null || initialValue == null);

  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final String? hintText;
  final bool enabled;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final ValueChanged<GameEntry>? onGamePicked;

  @override
  State<AppIdPickerField> createState() => _AppIdPickerFieldState();
}

class _AppIdPickerFieldState extends State<AppIdPickerField> {
  TextEditingController? _ownedController;
  TextEditingController get _controller =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = TextEditingController(text: widget.initialValue);
    }
  }

  @override
  void didUpdateWidget(AppIdPickerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != null) {
      _ownedController?.dispose();
      _ownedController = null;
    } else {
      _ownedController ??= TextEditingController(
        text: oldWidget.controller?.text ?? widget.initialValue,
      );
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  void _pick(GameEntry game) {
    final value = game.appId.toString();
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    widget.onChanged?.call(value);
    widget.onGamePicked?.call(game);
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Flexible(
        child: flapp.FormRowTextField(
          controller: _controller,
          focusNode: widget.focusNode,
          hintText: widget.hintText,
          enabled: widget.enabled,
          autofocus: widget.autofocus,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: widget.textInputAction,
          keyboardType: widget.keyboardType,
          inputFormatters: widget.inputFormatters,
          onChanged: widget.onChanged,
          onFieldSubmitted: widget.onFieldSubmitted,
        ),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) => LocalGamePickerButton(
          enabled: widget.enabled,
          selectedAppId: int.tryParse(value.text.trim()),
          onSelected: _pick,
        ),
      ),
    ],
  );
}
