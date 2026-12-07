// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'online_fix_config.dart';
import 'online_fix_labels.dart';
import 'patch_ini.dart';
import 'patch_language_row.dart';
import 'patching_service.dart';

/// OnlineFix's file-backed fields in the shared V38 configuration sheet pattern.
class OnlineFixConfigSheet extends StatefulWidget {
  const OnlineFixConfigSheet({
    super.key,
    required this.patching,
    required this.configuration,
  });

  final PatchingService patching;
  final PatchConfiguration configuration;

  @override
  State<OnlineFixConfigSheet> createState() => _OnlineFixConfigSheetState();
}

class _OnlineFixConfigSheetState extends State<OnlineFixConfigSheet> {
  final _fields = <String, List<_ConfigField>>{};
  final _languageEnabled = <String, bool>{};
  final _scroll = ScrollController();
  String? _selected;
  bool _saving = false;
  bool _translatedFields = false;

  @override
  void initState() {
    super.initState();
    for (final file in widget.configuration.files.entries) {
      _languageEnabled[file.key] =
          readOnlineFixLanguage(file.value)?.enabled ?? false;
      _fields[file.key] = readOnlineFixEntries(
        file.value,
      ).map(_ConfigField.new).toList();
    }
    _selected = _fields.keys.firstOrNull;
  }

  @override
  void dispose() {
    for (final fields in _fields.values) {
      for (final field in fields) {
        field.controller.dispose();
      }
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final configuration = widget.configuration;
      final files = <String, String>{};
      for (final file in configuration.files.entries) {
        var updated = updateOnlineFixEntries(file.value, [
          for (final field in _fields[file.key]!)
            if (!field.isLanguageOverride &&
                field.controller.text != field.original.value)
              PatchIniEntry(
                section: field.original.section,
                key: field.original.key,
                value: field.controller.text,
              ),
        ]);
        final language = _fields[file.key]!
            .where((field) => field.isLanguageOverride)
            .firstOrNull;
        final originalLanguage = readOnlineFixLanguage(file.value);
        if (language != null &&
            (_languageEnabled[file.key] != originalLanguage!.enabled ||
                language.controller.text != originalLanguage.value)) {
          updated = updateOnlineFixLanguage(
            updated,
            enabled: _languageEnabled[file.key]!,
            value: language.controller.text,
          );
        }
        files[file.key] = updated;
      }
      final cleanupPending = await widget.patching.saveOnlineFixConfiguration(
        configuration,
        files,
      );
      if (cleanupPending) await widget.patching.recover(configuration.target);
      if (!mounted) return;
      ui.showAppSuccess(context, context.l10n.onlineFixConfigurationSaved);
      Navigator.of(context).pop(true);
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
    final sections = fields.map((field) => field.original.section).toSet();
    final filenames = _fields.keys.map(p.basename).toList();
    String fieldTitle(_ConfigField field) => _translatedFields
        ? onlineFixFieldLabel(texts, field.original.section, field.original.key)
        : field.original.key;
    return ui.SideSheetScaffold(
      title: texts.onlineFixConfiguration,
      actions: [
        ui.SideSheetHeaderButton(
          key: const ValueKey('online-fix-translate-fields'),
          tooltip: _translatedFields
              ? texts.onlineFixShowRawFields
              : texts.onlineFixTranslateFields,
          selected: _translatedFields,
          onPressed: _saving
              ? null
              : () => setState(() => _translatedFields = !_translatedFields),
          icon: const ui.GlyphIcon(ui.AppGlyphs.language),
        ),
        ui.SideSheetHeaderButton(
          key: const ValueKey('online-fix-save'),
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
                label: texts.onlineFixNoConfiguration,
                description: texts.onlineFixNoConfigurationHint,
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
                        key: const ValueKey('online-fix-file'),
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
                      title: _translatedFields
                          ? onlineFixSectionLabel(texts, section)
                          : section.isEmpty
                          ? texts.general
                          : '[$section]',
                      items: [
                        for (final field in fields.where(
                          (field) => field.original.section == section,
                        )) ...[
                          if (field.isLanguageOverride)
                            ui.FormRow(
                              title: texts.onlineFixLanguageOverride,
                              trailing: ui.CommonSwitch(
                                key: const ValueKey(
                                  'online-fix-language-enabled',
                                ),
                                value: _languageEnabled[selected]!,
                                onChanged: _saving
                                    ? null
                                    : (enabled) => setState(
                                        () => _languageEnabled[selected] =
                                            enabled,
                                      ),
                              ),
                            ),
                          if (field.original.key.toLowerCase() == 'language')
                            PatchLanguageRow(
                              fieldKey: ValueKey(
                                'online-fix-field-$selected-$section-${field.original.key}',
                              ),
                              title: fieldTitle(field),
                              controller: field.controller,
                              enabled:
                                  !_saving &&
                                  (!field.isLanguageOverride ||
                                      _languageEnabled[selected]!),
                            )
                          else if (field.originalBoolean != null)
                            ui.FormRow(
                              title: fieldTitle(field),
                              trailing: ui.CommonSwitch(
                                key: ValueKey(
                                  'online-fix-field-$selected-$section-${field.original.key}',
                                ),
                                semanticLabel: fieldTitle(field),
                                value:
                                    field.controller.text.toLowerCase() ==
                                    'true',
                                onChanged: _saving
                                    ? null
                                    : (value) => setState(() {
                                        field.controller.text =
                                            value == field.originalBoolean
                                            ? field.original.value
                                            : value.toString();
                                      }),
                              ),
                            )
                          else
                            ui.FormRow(
                              title: fieldTitle(field),
                              trailing: ui.FormRowTextField(
                                key: ValueKey(
                                  'online-fix-field-$selected-$section-${field.original.key}',
                                ),
                                controller: field.controller,
                                enabled: !_saving,
                                autocorrect: false,
                                enableSuggestions: false,
                              ),
                            ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}

class _ConfigField {
  _ConfigField(this.original)
    : controller = TextEditingController(text: original.value);

  final PatchIniEntry original;
  final TextEditingController controller;
  bool? get originalBoolean =>
      bool.tryParse(original.value, caseSensitive: false);
  bool get isLanguageOverride =>
      original.section.toLowerCase() == 'main' &&
      original.key.toLowerCase() == 'language';
}
