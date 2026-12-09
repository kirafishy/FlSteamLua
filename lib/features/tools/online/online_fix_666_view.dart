import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:fl_steam_lua/app/presentation/dialogs.dart' as appui;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'online_fix_666_service.dart';
import 'online_fix_list_view.dart';
import 'online_services.dart';
import 'online_widgets.dart';

class OnlineFix666View extends StatelessWidget {
  const OnlineFix666View({
    super.key,
    required this.service,
    this.query = '',
    this.refreshToken = 0,
  });

  final OnlineFix666Service service;
  final String query;
  final int refreshToken;

  @override
  Widget build(BuildContext context) => OnlineFixListView(
    query: query,
    refreshToken: refreshToken,
    title: context.l10n.onlineFixes,
    loadPage: (query, page) => service.list(query: query, page: page),
    onOpenDetails: (entry) => ui.showModalSideSheet<void>(
      context: context,
      builder: (_) => _OnlineFix666DetailSheet(service: service, entry: entry),
    ),
  );
}

class _OnlineFix666DetailSheet extends StatefulWidget {
  const _OnlineFix666DetailSheet({required this.service, required this.entry});

  final OnlineFix666Service service;
  final OnlineFixEntry entry;

  @override
  State<_OnlineFix666DetailSheet> createState() =>
      _OnlineFix666DetailSheetState();
}

class _OnlineFix666DetailSheetState extends State<_OnlineFix666DetailSheet> {
  OnlineFix666Detail? _detail;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final detail = await widget.service.details(widget.entry.url);
      if (mounted) setState(() => _detail = detail);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _open(String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        appui.showAppFeedback(
          context,
          context.l10n.sourceBrowserOpenFailed,
          level: flapp.MessageLevel.error,
        );
      }
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final error = _error;
    return flapp.SideSheetScaffold(
      title: widget.entry.title,
      actions: [
        IconButton(
          tooltip: context.l10n.sourcePage,
          icon: const ui.GlyphIcon(flapp.AppGlyphs.link),
          onPressed: () => _open(widget.entry.url),
        ),
      ],
      body: error != null
          ? ui.NullStatus(
              label: context.l10n.operationFailed,
              illustration: flapp.AppIllustration.error,
              action: ui.TonalButtonGroup(
                children: [
                  ui.TonalButton(
                    label: context.l10n.retry,
                    glyph: flapp.AppGlyphs.refresh,
                    onPressed: _load,
                  ),
                  ui.TonalButton(
                    label: context.l10n.details,
                    glyph: flapp.AppGlyphs.info,
                    onPressed: () => appui.AppDialogs.alert(
                      context,
                      title: context.l10n.operationFailed,
                      message: '$error',
                    ),
                  ),
                ],
              ),
            )
          : detail == null
          ? const Center(child: ui.ActivityIndicator.page())
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                16,
                flapp.SideSheetScaffold.headerHeight + 16,
                16,
                24,
              ),
              children: [
                if (detail.entry.coverUrl.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(ui.AppCorner.xl),
                    child: OnlineCover(url: detail.entry.coverUrl, height: 190),
                  ),
                ui.generateSection(
                  title: context.l10n.cloudDriveLinks,
                  footer: context.l10n.onlineFix666CloudDriveHint,
                  items: [
                    for (final link in detail.links)
                      ui.DecorationListItem(
                        title: Text(link.label),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (link.accessCode.isNotEmpty)
                              SelectableText(
                                context.l10n.cloudDriveAccessCode(
                                  link.accessCode,
                                ),
                              ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ui.TonalButton(
                                  key: ValueKey(
                                    'online-fix-666-link-${link.url}',
                                  ),
                                  label: context.l10n.openCloudDrive,
                                  glyph: flapp.AppGlyphs.link,
                                  size: ui.TonalButtonSize.compact,
                                  onPressed: () => _open(link.url),
                                ),
                                if (link.accessCode.isNotEmpty)
                                  ui.TonalButton(
                                    key: ValueKey(
                                      'online-fix-666-code-${link.url}',
                                    ),
                                    label:
                                        context.l10n.copyCloudDriveAccessCode,
                                    glyph: flapp.AppGlyphs.copy,
                                    size: ui.TonalButtonSize.compact,
                                    onPressed: () => Clipboard.setData(
                                      ClipboardData(text: link.accessCode),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (detail.links.isEmpty)
                  ui.NullStatus(
                    label: context.l10n.noCloudDriveLinks,
                    illustration: flapp.AppIllustration.search,
                  ),
                if (detail.entry.version.isNotEmpty ||
                    detail.entry.updated.isNotEmpty)
                  ui.generateSection(
                    title: context.l10n.details,
                    items: [
                      if (detail.entry.version.isNotEmpty)
                        ui.DecorationListItem(
                          title: Text(context.l10n.versionLabel),
                          subtitle: Text(detail.entry.version),
                        ),
                      if (detail.entry.updated.isNotEmpty)
                        ui.DecorationListItem(
                          title: Text(context.l10n.updatedLabel),
                          subtitle: Text(detail.entry.updated),
                        ),
                    ],
                  ),
                if (detail.instructions.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  flapp.ExpandableTextCard(
                    title: context.l10n.instructionsOriginalText,
                    text: detail.instructions,
                    expandLabel: context.l10n.showMore,
                    collapseLabel: context.l10n.showLess,
                  ),
                ],
              ],
            ),
    );
  }
}
