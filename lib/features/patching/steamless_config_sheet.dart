import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'steamless_options.dart';

Future<SteamlessOptions?> showSteamlessConfiguration(
  BuildContext context, {
  required String executable,
  required SteamlessOptions options,
}) => ui.showModalSideSheet<SteamlessOptions>(
  context: context,
  builder: (_) =>
      SteamlessConfigSheet(executable: executable, options: options),
);

/// Edits the official CLI's unpacking options before the host starts a task.
class SteamlessConfigSheet extends StatefulWidget {
  const SteamlessConfigSheet({
    super.key,
    required this.executable,
    required this.options,
  });

  final String executable;
  final SteamlessOptions options;

  @override
  State<SteamlessConfigSheet> createState() => _SteamlessConfigSheetState();
}

class _SteamlessConfigSheetState extends State<SteamlessConfigSheet> {
  late SteamlessOptions _options = widget.options;

  Widget _option(
    String key,
    String title,
    String help,
    bool value,
    ValueChanged<bool> onChanged,
  ) => flapp.ListItem<bool>.toggle(
    key: ValueKey('steamless-config-$key'),
    title: Row(
      children: [
        Flexible(child: Text(title)),
        ui.Tooltip(
          message: help,
          triggerMode: TooltipTriggerMode.tap,
          preferBelow: false,
          child: const Padding(
            padding: EdgeInsets.all(10),
            child: ui.GlyphIcon(flapp.AppGlyphs.info, size: 18),
          ),
        ),
      ],
    ),
    value: value,
    onChanged: onChanged,
  );

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    return flapp.FormSideSheet(
      key: const ValueKey('steamless-config-sheet'),
      title: texts.steamlessConfigurationTitle,
      saveLabel: texts.steamlessStartUnpack,
      onSave: () => Navigator.of(context).pop(_options),
      children: [
        ui.generateSection(
          items: [
            ui.DecorationListItem(
              key: const ValueKey('steamless-config-executable'),
              title: Text(texts.offlinePatchGameExecutable),
              subtitle: Text(
                widget.executable,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: ui.Tooltip(
                message: widget.executable,
                triggerMode: TooltipTriggerMode.tap,
                preferBelow: false,
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: ui.GlyphIcon(flapp.AppGlyphs.info, size: 18),
                ),
              ),
            ),
          ],
        ),
        ui.generateSection(
          items: [
            _option(
              'keep-bind',
              texts.steamlessKeepBind,
              texts.steamlessKeepBindHelp,
              _options.keepBind,
              (value) =>
                  setState(() => _options = _options.copyWith(keepBind: value)),
            ),
            _option(
              'keep-stub',
              texts.steamlessKeepStub,
              texts.steamlessKeepStubHelp,
              _options.keepStub,
              (value) =>
                  setState(() => _options = _options.copyWith(keepStub: value)),
            ),
            _option(
              'realign',
              texts.steamlessRealign,
              texts.steamlessRealignHelp,
              _options.realign,
              (value) =>
                  setState(() => _options = _options.copyWith(realign: value)),
            ),
            _option(
              'checksum',
              texts.steamlessRecalculateChecksum,
              texts.steamlessRecalculateChecksumHelp,
              _options.recalculateChecksum,
              (value) => setState(
                () => _options = _options.copyWith(recalculateChecksum: value),
              ),
            ),
          ],
        ),
        ui.generateSection(
          items: [
            _option(
              'experimental',
              texts.steamlessExperimental,
              texts.steamlessExperimentalHelp,
              _options.experimental,
              (value) => setState(
                () => _options = _options.copyWith(experimental: value),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
