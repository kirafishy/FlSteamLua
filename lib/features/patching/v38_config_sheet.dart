import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import '../library/library_service.dart' show SteamLocalAccount;
import 'patching_service.dart';
import 'v38_config.dart';

/// A patch-scoped adapter of the shared side sheet and grouped form rows.
class V38ConfigSheet extends StatefulWidget {
  const V38ConfigSheet({
    super.key,
    required this.patching,
    required this.configuration,
    this.currentAccountReader,
  });

  final PatchingService patching;
  final V38Configuration configuration;
  final Future<SteamLocalAccount?> Function()? currentAccountReader;

  @override
  State<V38ConfigSheet> createState() => _V38ConfigSheetState();
}

class _V38ConfigSheetState extends State<V38ConfigSheet> {
  late V38Configuration _configuration = widget.configuration;
  final _fields = <String, List<_ConfigField>>{};
  final _scroll = ScrollController();
  String? _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    for (final file in _configuration.files.entries) {
      final entries = readV38Entries(file.value);
      if (isV38UserConfigurationPath(file.key)) {
        for (final key in ['account_name', 'account_steamid']) {
          if (!entries.any(
            (entry) => entry.section == 'user::general' && entry.key == key,
          )) {
            entries.add(
              V38IniEntry(section: 'user::general', key: key, value: ''),
            );
          }
        }
      }
      _fields[file.key] = entries.map(_ConfigField.new).toList();
    }
    _selected =
        _fields.keys.where(isV38UserConfigurationPath).firstOrNull ??
        _fields.keys.firstOrNull;
  }

  @override
  void dispose() {
    for (final file in _fields.values) {
      for (final field in file) {
        field.controller.dispose();
      }
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final files = <String, String>{};
      for (final file in _configuration.files.entries) {
        final original = readV38Entries(file.value);
        files[file.key] = updateV38Entries(file.value, [
          for (final field in _fields[file.key]!)
            if (field.controller.text !=
                (original
                        .where(
                          (entry) =>
                              entry.section == field.section &&
                              entry.key == field.key,
                        )
                        .firstOrNull
                        ?.value ??
                    ''))
              V38IniEntry(
                section: field.section,
                key: field.key,
                value: field.controller.text,
              ),
        ]);
      }
      final cleanupPending = await widget.patching.saveV38Configuration(
        _configuration,
        files,
      );
      if (cleanupPending) await widget.patching.recover(_configuration.target);
      if (!mounted) return;
      ui.showAppSuccess(context, context.l10n.v38ConfigurationSaved);
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _writeAccount() async {
    setState(() => _saving = true);
    try {
      final account = await widget.currentAccountReader!();
      if (!mounted) return;
      if (account == null) {
        ui.showAppFeedback(
          context,
          context
              .l10n
              .noRecentSteamAccountWasReadSignInToSteamThenRefreshTheState,
        );
        return;
      }
      final identity = V38SteamIdentity(
        name: account.personaName,
        steamId: account.steamId,
      );
      final files = {
        for (final file in _configuration.files.entries)
          file.key: isV38UserConfigurationPath(file.key)
              ? writeV38Identity(file.value, identity)
              : file.value,
      };
      final cleanupPending = await widget.patching.saveV38Configuration(
        _configuration,
        files,
      );
      if (cleanupPending) await widget.patching.recover(_configuration.target);
      final updated = await widget.patching.loadV38Configuration(
        _configuration.target,
        _configuration.installationId,
      );
      if (!mounted) return;
      setState(() {
        _configuration = updated;
        for (final file in _fields.entries.where(
          (file) => isV38UserConfigurationPath(file.key),
        )) {
          for (final field in file.value.where(
            (field) => field.section == 'user::general',
          )) {
            if (field.key == 'account_name') {
              field.controller.text = identity.name;
            }
            if (field.key == 'account_steamid') {
              field.controller.text = identity.steamId;
            }
          }
        }
      });
      ui.showAppSuccess(context, context.l10n.v38AccountWritten);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final selected = _selected;
    final fields = _fields[selected] ?? [];
    final sections = fields.map((field) => field.section).toSet();
    final filenames = _fields.keys.map(p.basename).toList();
    return ui.SideSheetScaffold(
      title: texts.v38Configuration,
      actions: [
        ui.SideSheetHeaderButton(
          key: const ValueKey('v38-use-current-account'),
          tooltip: texts.v38UseCurrentAccount,
          onPressed:
              _saving ||
                  widget.currentAccountReader == null ||
                  !_fields.keys.any(isV38UserConfigurationPath)
              ? null
              : _writeAccount,
          icon: const ui.GlyphIcon(ui.AppGlyphs.account),
        ),
        ui.SideSheetHeaderButton(
          key: const ValueKey('v38-save'),
          tooltip: texts.save,
          onPressed: _saving || selected == null ? null : _save,
          icon: const ui.GlyphIcon(ui.AppGlyphs.check),
        ),
      ],
      body: selected == null
          ? Padding(
              padding: const EdgeInsets.only(
                top: ui.SideSheetScaffold.headerHeight,
              ),
              child: ui.NullStatus(
                label: texts.v38NoConfiguration,
                description: texts.v38NoConfigurationHint,
              ),
            )
          : ui.CommonScrollBar(
              controller: _scroll,
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(
                  16,
                  ui.SideSheetScaffold.headerHeight + 16,
                  16,
                  24,
                ),
                children: [
                  ui.generateSection(
                    items: [
                      ui.FormRowSelect<String>(
                        key: const ValueKey('v38-file'),
                        title: texts.v38ConfigurationFile,
                        value: selected,
                        options: [
                          for (final path in _fields.keys)
                            (
                              path,
                              filenames
                                          .where(
                                            (name) => name == p.basename(path),
                                          )
                                          .length ==
                                      1
                                  ? p.basename(path)
                                  : path,
                            ),
                        ],
                        enabled: !_saving,
                        onChanged: (path) => setState(() => _selected = path!),
                      ),
                    ],
                    footer: selected,
                  ),
                  for (final section in sections)
                    ui.generateSection(
                      title: section.isEmpty ? texts.general : '[$section]',
                      items: [
                        for (final field in fields.where(
                          (field) => field.section == section,
                        ))
                          ui.FormRow(
                            title: field.key,
                            trailing: ui.FormRowTextField(
                              key: ValueKey(
                                'v38-field-$selected-${field.section}-${field.key}',
                              ),
                              controller: field.controller,
                              enabled: !_saving,
                              autocorrect: false,
                              enableSuggestions: false,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}

class _ConfigField {
  _ConfigField(V38IniEntry entry)
    : section = entry.section,
      key = entry.key,
      controller = TextEditingController(text: entry.value);
  final String section, key;
  final TextEditingController controller;
}
