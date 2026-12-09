import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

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

    return flapp.SideSheetScaffold(
      key: const ValueKey('steam-extension-guide-sheet'),
      title: texts.storeIntegrationGuide,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          flapp.SideSheetScaffold.headerHeight + 16,
          16,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          for (final step in steps) ...[
            Text(step.title, style: ui.AppTextStyle.title3.of(context)),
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
                leading: const ui.GlyphIcon(flapp.AppGlyphs.info),
                title: Text(texts.storeIntegrationUpdateDoesNotNeedReenable),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
