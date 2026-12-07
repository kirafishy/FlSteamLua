// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'chip.dart';
import 'context.dart';
import 'feedback.dart';
import 'icons/icons.dart';
import 'localization.dart';
import 'release_notes.dart';
import 'scroll.dart';
import 'side_sheet.dart';
import 'typography.dart';

/// Shared release details for the application, kernel, and cloud plugin.
class UpdateReleaseSheet extends StatelessWidget {
  const UpdateReleaseSheet({
    super.key,
    required this.title,
    required this.version,
    required this.notes,
    this.currentVersion,
    this.releaseUrl,
    this.publishedAt,
    this.isCurrent = false,
    required this.onDownload,
    this.downloadLabel,
  });

  final String title;
  final String version;
  final String notes;
  final String? currentVersion;
  final Uri? releaseUrl;
  final DateTime? publishedAt;
  final bool isCurrent;
  final VoidCallback? onDownload;
  final String? downloadLabel;

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final colors = context.colorScheme;
    return SideSheetScaffold(
      title: title,
      actions: [
        if (onDownload != null)
          SideSheetHeaderButton(
            key: const ValueKey('download-update-sheet'),
            tooltip: downloadLabel ?? texts.downloadUpdate,
            icon: const GlyphIcon(AppGlyphs.cloudDownload, size: 20),
            selected: true,
            onPressed: onDownload,
          ),
        if (releaseUrl case final url?)
          SideSheetHeaderButton(
            tooltip: texts.releasePage,
            icon: const GlyphIcon(AppGlyphs.openExternal, size: 20),
            onPressed: () async {
              try {
                if (!await launchUrl(
                  url,
                  mode: LaunchMode.externalApplication,
                )) {
                  throw StateError(texts.operationFailedDetails);
                }
              } catch (error) {
                if (context.mounted) showAppError(context, error);
              }
            },
          ),
      ],
      body: CommonScrollBar(
        controller: null,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            24,
            SideSheetScaffold.headerHeight + 16,
            24,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Text(
              texts.updateLatestVersion(version),
              style: AppTextStyle.headline.of(context),
            ),
            const SizedBox(height: 6),
            Text(
              texts.updateCurrentVersion(currentVersion ?? texts.notInstalled),
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
            if (isCurrent || publishedAt != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (isCurrent)
                    TonalChip(
                      label: texts.updateLatestInstalled,
                      color: colors.primaryContainer,
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                  if (publishedAt case final date?)
                    MetaChip(
                      label: MaterialLocalizations.of(
                        context,
                      ).formatMediumDate(date.toLocal()),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            Text(
              texts.releaseAnnouncement,
              style: AppTextStyle.headline.of(context),
            ),
            const SizedBox(height: 12),
            ReleaseNotes(
              baseUrl: releaseUrl,
              data: notes.trim().isEmpty
                  ? texts.noReleaseNotesWereProvided
                  : notes,
            ),
          ],
        ),
      ),
    );
  }
}
