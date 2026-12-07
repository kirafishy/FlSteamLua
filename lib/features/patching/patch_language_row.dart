// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;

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
    return ui.FormRow(
      title: title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ui.FormRowTextField(
              key: fieldKey,
              controller: controller,
              enabled: enabled,
              hintText: texts.patchLanguageManual,
              autocorrect: false,
              enableSuggestions: false,
            ),
          ),
          ui.CommonPopupBox(
            key: const ValueKey('patch-language-presets'),
            popupBuilder: (_) => ui.CommonPopupMenu(
              items: [
                for (final (code, label) in presets)
                  ui.CommonPopupMenuItem(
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
              style: IconButton.styleFrom(
                minimumSize: const Size.square(40),
                fixedSize: const Size.square(40),
                padding: EdgeInsets.zero,
              ),
              icon: const ui.GlyphIcon(ui.AppGlyphs.picker),
            ),
          ),
        ],
      ),
    );
  }
}
