import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'kernel_service.dart';

Future<bool?> showKernelTomlPreviewSheet({
  required BuildContext context,
  required SteamDllTomlInfo info,
}) => ui.showModalSideSheet<bool>(
  context: context,
  builder: (_) => _KernelTomlPreviewSheet(info: info),
);

Future<void> showKernelTomlResultSheet({
  required BuildContext context,
  required List<TomlFetchResult> results,
}) => ui.showModalSideSheet<void>(
  context: context,
  builder: (_) => _KernelTomlResultSheet(results: results),
);

class _KernelTomlPreviewSheet extends StatelessWidget {
  const _KernelTomlPreviewSheet({required this.info});

  final SteamDllTomlInfo info;

  @override
  Widget build(BuildContext context) {
    final files = [
      'pattern/steamclient/${info.clientSha}.toml',
      'pattern/steamui/${info.uiSha}.toml',
      'ipc/steamclient/${info.clientSha}.toml',
    ];
    return flapp.SideSheetScaffold(
      fadeBottom: false,
      title: context.l10n.kernelTomlPreviewTitle,
      body: Column(
        children: [
          Expanded(
            child: flapp.FadeEdge(
              side: flapp.FadeEdgeSide.bottom,
              extent: 24,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  ui.pageToolbarHeight + 12,
                  16,
                  24,
                ),
                children: [
                  ui.generateSection(
                    title: context.l10n.steamVersionCurrent,
                    items: [
                      flapp.FormRow(
                        title: context.l10n.kernelBuildId,
                        trailing: Text(
                          info.buildId ?? context.l10n.unknownVersion,
                        ),
                      ),
                      flapp.FormRow(
                        title: context.l10n.kernelClientSha,
                        trailing: Text(
                          info.clientSha,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      flapp.FormRow(
                        title: context.l10n.kernelUiSha,
                        trailing: Text(
                          info.uiSha,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  ui.generateSection(
                    title: context.l10n.kernelTomlFiles,
                    items: [
                      for (final file in files)
                        ui.DecorationListItem(
                          leading: const ui.GlyphIcon(flapp.AppGlyphs.code),
                          title: Text(
                            file,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: ui.AlertActions(
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(context.l10n.cancel),
                ),
                TextButton(
                  key: const ValueKey('steam-compatibility-confirm-download'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(context.l10n.kernelStartFetch),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KernelTomlResultSheet extends StatelessWidget {
  const _KernelTomlResultSheet({required this.results});

  final List<TomlFetchResult> results;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return flapp.SideSheetScaffold(
      fadeBottom: false,
      title: context.l10n.kernelTomlResults,
      body: Column(
        children: [
          Expanded(
            child: flapp.FadeEdge(
              side: flapp.FadeEdgeSide.bottom,
              extent: 24,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  ui.pageToolbarHeight + 12,
                  16,
                  24,
                ),
                children: [
                  ui.generateSection(
                    title: context.l10n.kernelTomlResults,
                    items: [
                      for (final result in results)
                        ui.DecorationListItem(
                          leading: ui.GlyphIcon(
                            result.success
                                ? flapp.AppGlyphs.checkCircle
                                : flapp.AppGlyphs.error,
                            color: result.success
                                ? colors.primary
                                : colors.error,
                          ),
                          title: Text(result.relativePath),
                          subtitle: Text(
                            result.success
                                ? context.l10n.kernelTomlReady
                                : result.notFound
                                ? context.l10n.kernelTomlNoUpstream
                                : '${context.l10n.kernelTomlFailed}: ${result.error ?? ''}',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.l10n.close),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
