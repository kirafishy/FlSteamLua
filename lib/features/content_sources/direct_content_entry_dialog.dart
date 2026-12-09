import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/game_entry.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../library/local_game_picker.dart';

class DirectContentEntryResult {
  const DirectContentEntryResult(this.game);

  final GameEntry game;
}

Future<DirectContentEntryResult?> showDirectContentEntryDialog(
  BuildContext context,
) => ui.showFormSheet<DirectContentEntryResult>(
  context: context,
  builder: (_) => const DirectContentEntryDialog(),
);

class DirectContentEntryDialog extends StatefulWidget {
  const DirectContentEntryDialog({super.key});

  @override
  State<DirectContentEntryDialog> createState() =>
      _DirectContentEntryDialogState();
}

class _DirectContentEntryDialogState extends State<DirectContentEntryDialog> {
  final _input = TextEditingController();
  GameEntry? _selectedGame;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  int? _appId(String value) {
    final trimmed = value.trim();
    if (RegExp(r'^\d{1,10}$').hasMatch(trimmed)) {
      final id = int.tryParse(trimmed);
      return id == null || id <= 0 ? null : id;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.host.toLowerCase() != 'store.steampowered.com' ||
        uri.pathSegments.length < 2 ||
        uri.pathSegments[0] != 'app') {
      return null;
    }
    final id = int.tryParse(uri.pathSegments[1]);
    return id == null || id <= 0 ? null : id;
  }

  void _submit() {
    final appId = _appId(_input.text);
    if (appId == null) return;
    Navigator.pop(
      context,
      DirectContentEntryResult(
        _selectedGame?.appId == appId
            ? _selectedGame!
            : GameEntry(
                appId: appId,
                name: context.l10n.appIdFallback((appId).toString()),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appId = _appId(_input.text);
    return flapp.FormPage(
      title: context.l10n.directContentEntry,
      onSave: _submit,
      saveLabel: context.l10n.directContentEntry,
      canSave: appId != null,
      children: [
        ui.generateSection(
          items: [
            flapp.FormRow(
              title: context.l10n.appIdOrStoreLink,
              trailing: AppIdPickerField(
                key: const ValueKey('direct-content-input'),
                controller: _input,
                textInputAction: TextInputAction.done,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onGamePicked: (game) => setState(() => _selectedGame = game),
                onFieldSubmitted: (_) {
                  if (appId != null) _submit();
                },
              ),
            ),
          ],
        ),
        if (_input.text.trim().isNotEmpty && appId == null)
          ui.ListFooter(text: context.l10n.invalidDirectAppId),
      ],
    );
  }
}
