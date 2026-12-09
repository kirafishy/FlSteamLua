import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

class PatchLanguageRow extends StatelessWidget {
  const PatchLanguageRow({
    super.key,
    required this.title,
    required this.controller,
    this.fieldKey,
    this.enabled = true,
  });

  final String title;
  final TextEditingController controller;
  final Key? fieldKey;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final presets = <(String, String)>[
      ('schinese', texts.patchLanguageSimplifiedChinese),
      ('tchinese', texts.patchLanguageTraditionalChinese),
      ('english', texts.patchLanguageEnglish),
      ('japanese', texts.patchLanguageJapanese),
      ('koreana', texts.patchLanguageKorean),
      ('french', texts.patchLanguageFrench),
      ('german', texts.patchLanguageGerman),
      ('spanish', texts.patchLanguageSpanish),
      ('russian', texts.patchLanguageRussian),
      ('portuguese', texts.patchLanguagePortuguese),
      ('brazilian', texts.patchLanguageBrazilian),
    ];
    return flapp.FormRow(
      title: title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: flapp.FormRowTextField(
              key: fieldKey,
              controller: controller,
              enabled: enabled,
              hintText: texts.patchLanguageManual,
              autocorrect: false,
              enableSuggestions: false,
            ),
          ),
          ui.PopupAnchor(
            key: const ValueKey('patch-language-presets'),
            popupBuilder: (_) => ui.PopupMenu(
              items: [
                for (final (code, label) in presets)
                  ui.PopupMenuItem(
                    label: label,
                    subtitle: code,
                    checked: controller.text.toLowerCase() == code,
                    onPressed: () => controller.value = TextEditingValue(
                      text: code,
                      selection: TextSelection.collapsed(offset: code.length),
                    ),
                  ),
              ],
            ),
            targetBuilder: (open) => IconButton(
              key: const ValueKey('patch-language-choose'),
              tooltip: texts.patchLanguagePresets,
              onPressed: enabled ? open : null,
              style: ButtonStyle.from(
                minimumSize: const Size.square(40),
                fixedSize: const Size.square(40),
                padding: EdgeInsets.zero,
              ),
              icon: const ui.GlyphIcon(flapp.AppGlyphs.picker),
            ),
          ),
        ],
      ),
    );
  }
}
