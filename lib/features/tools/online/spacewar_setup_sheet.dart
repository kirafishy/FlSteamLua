import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../../library/library_service.dart';
import '../../steam/steam_close_action.dart';

Future<void> showSpacewarSetupSheet(
  BuildContext context, {
  required LibraryService library,
}) => ui.showModalSideSheet<void>(
  context: context,
  builder: (_) => SpacewarSetupSheet(library: library),
);

class SpacewarSetupSheet extends StatefulWidget {
  const SpacewarSetupSheet({super.key, required this.library});

  final LibraryService library;

  @override
  State<SpacewarSetupSheet> createState() => _SpacewarSetupSheetState();
}

class _SpacewarSetupSheetState extends State<SpacewarSetupSheet> {
  String? _language;
  bool _loading = true;
  bool _saving = false;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _readFailed = false;
    });
    try {
      final language = await widget.library.readSpacewarLanguage();
      if (mounted) setState(() => _language = language);
    } catch (error) {
      if (mounted) {
        setState(() => _readFailed = true);
        appui.showAppError(context, error);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setLanguage(String language) async {
    if (_saving || language == _language) return;
    setState(() => _saving = true);
    try {
      if (!await confirmAndStopSteam(context, widget.library.processActions) ||
          !mounted) {
        return;
      }
      await widget.library.setSpacewarLanguage(language);
      if (!mounted) return;
      setState(() => _language = language);
      appui.showAppSuccess(context, context.l10n.spacewarLanguageSaved);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _install() async {
    try {
      await widget.library.install(480);
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    }
  }

  Widget _languageRow(BuildContext context) {
    final texts = context.l10n;
    final language = _language;
    const key = ValueKey('spacewar-language');
    const icon = ui.GlyphIcon(flapp.AppGlyphs.language, size: 20);
    if (_loading) {
      return ui.DecorationListItem(
        key: key,
        leading: icon,
        title: Text(texts.spacewarLanguage),
        trailing: const ui.ActivityIndicator(size: 18),
      );
    }
    if (_readFailed) {
      return ui.DecorationListItem(
        key: key,
        leading: icon,
        title: Text(texts.spacewarLanguage),
        trailing: ui.TonalButton(
          glyph: flapp.AppGlyphs.refresh,
          label: texts.retry,
          onPressed: _load,
        ),
      );
    }
    if (language == null) {
      return ui.DecorationListItem(
        key: key,
        leading: icon,
        title: Text(texts.spacewarLanguage),
        subtitle: Text(texts.spacewarLanguageUnavailable),
      );
    }
    final languages = <String, String>{
      'schinese': texts.patchLanguageSimplifiedChinese,
      'tchinese': texts.patchLanguageTraditionalChinese,
      'english': texts.patchLanguageEnglish,
      'japanese': texts.patchLanguageJapanese,
      'koreana': texts.patchLanguageKorean,
      'french': texts.patchLanguageFrench,
      'german': texts.patchLanguageGerman,
      'spanish': texts.patchLanguageSpanish,
      'russian': texts.patchLanguageRussian,
      'portuguese': texts.patchLanguagePortuguese,
      'brazilian': texts.patchLanguageBrazilian,
    };
    return flapp.ListItem<String>.options(
      key: key,
      leading: icon,
      title: Text(texts.spacewarLanguage),
      value: language,
      options: [
        if (language.isNotEmpty && !languages.containsKey(language)) language,
        ...languages.keys,
      ],
      textBuilder: (code) =>
          code.isEmpty ? texts.defaultText : languages[code] ?? code,
      onChanged: _saving ? null : _setLanguage,
    );
  }

  @override
  Widget build(BuildContext context) => flapp.SideSheetScaffold(
    title: context.l10n.spacewar480,
    body: ListView(
      padding: const EdgeInsets.fromLTRB(
        16,
        flapp.SideSheetScaffold.headerHeight + 16,
        16,
        24,
      ),
      children: [
        ui.generateSection(
          items: [
            ui.DecorationListItem(
              leading: const ui.GlyphIcon(
                flapp.AppGlyphs.connections,
                size: 20,
              ),
              title: Text(context.l10n.spacewar480Multiplayer),
              subtitle: Text(
                context
                    .l10n
                    .withAKernelThatSupportsOst480MultiplayerLaunchOptionsMapTheGameToSpacewarBothPlayersM,
              ),
            ),
          ],
        ),
        ui.generateSection(
          title: context.l10n.setup,
          items: [
            ui.DecorationListItem(
              leading: const ui.GlyphIcon(flapp.AppGlyphs.info, size: 20),
              title: Text(
                context
                    .l10n
                    .message1RightClickTheGameInSteamAndOpenProperties2AddTheOptionBelowToLaunchOptions3St,
              ),
            ),
            ui.DecorationListItem(
              leading: const ui.GlyphIcon(flapp.AppGlyphs.keyboard, size: 20),
              title: const SelectableText('-onlinefix'),
              trailing: ui.MinIconButtonTheme(
                child: IconButton(
                  tooltip: context.l10n.copyLaunchOption,
                  icon: const ui.GlyphIcon(flapp.AppGlyphs.copy, size: 18),
                  onPressed: () => Clipboard.setData(
                    const ClipboardData(text: '-onlinefix'),
                  ),
                ),
              ),
            ),
            ui.DecorationListItem(
              title: const SelectableText('-onlinefix -realappid'),
              subtitle: Text(context.l10n.onlineFixRealAppIdDescription),
              trailing: IconButton(
                tooltip: context.l10n.copyLaunchOption,
                icon: const ui.GlyphIcon(flapp.AppGlyphs.copy),
                onPressed: () => Clipboard.setData(
                  const ClipboardData(text: '-onlinefix -realappid'),
                ),
              ),
            ),
          ],
          footer: context
              .l10n
              .requiresACompatibleKernelAndLobbyBasedGameOnlyOneSuchGameCanRunAtATime,
        ),
        ui.generateSection(
          items: [
            ui.DecorationListItem(
              key: const ValueKey('spacewar-install'),
              leading: const ui.GlyphIcon(flapp.AppGlyphs.arrowDown, size: 20),
              title: Text(context.l10n.installSpacewar),
              trailing: const ui.GlyphIcon(
                flapp.AppGlyphs.openExternal,
                size: 18,
              ),
              onPressed: _install,
            ),
            _languageRow(context),
          ],
          footer: context.l10n.spacewarLanguageHint,
        ),
      ],
    ),
  );
}
