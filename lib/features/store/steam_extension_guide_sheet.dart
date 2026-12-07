// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;

Future<void> showSteamExtensionGuide(BuildContext context) =>
    ui.showModalSideSheet<void>(
      context: context,
      builder: (_) => const _SteamExtensionGuideSheet(),
    );

class _SteamExtensionGuideSheet extends StatelessWidget {
  const _SteamExtensionGuideSheet();

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final steps = [
      (
        title: texts.storeIntegrationGuideStep1,
        asset: 'assets/steam_extension_guide/step_1_open_game_in_new_tab.png',
        key: const ValueKey('steam-extension-guide-step-1'),
      ),
      (
        title: texts.storeIntegrationGuideStep2,
        asset: 'assets/steam_extension_guide/step_2_open_extensions_page.png',
        key: const ValueKey('steam-extension-guide-step-2'),
      ),
      (
        title: texts.storeIntegrationGuideStep3,
        asset: 'assets/steam_extension_guide/step_3_enable_extension.png',
        key: const ValueKey('steam-extension-guide-step-3'),
      ),
    ];

    return ui.SideSheetScaffold(
      key: const ValueKey('steam-extension-guide-sheet'),
      title: texts.storeIntegrationGuide,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          ui.SideSheetScaffold.headerHeight + 16,
          16,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          for (final step in steps) ...[
            Text(
              step.title,
              style: ui.AppTextStyle.title3.of(context),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.asset(
                  step.asset,
                  key: step.key,
                  fit: BoxFit.contain,
                  semanticLabel: step.title,
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
          ui.generateSection(
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.info),
                title: Text(texts.storeIntegrationUpdateDoesNotNeedReenable),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
