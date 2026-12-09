import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:flutter/widgets.dart';

import '../features/cloud/cloud_recovery_sheet.dart';
import '../features/kernel/kernel_recovery_sheet.dart';
import '../features/library/file_recovery_sheet.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import 'app_services.dart';

/// Recovery entry points composed from the shared grouped tool-list pattern.
Future<void> showBackupRecoverySheet(
  BuildContext context,
  AppServices services,
) => ui.showModalSideSheet<void>(
  context: context,
  builder: (context) => flapp.SideSheetScaffold(
    title: context.l10n.operationBackupRecovery,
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
              key: const ValueKey('recover-files'),
              leading: const ui.GlyphIcon(flapp.AppGlyphs.resources),
              title: Text(context.l10n.recoverLuaAndImports),
              trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
              onPressed: () => showFileRecoverySheet(
                context: context,
                library: services.library,
                tasks: services.tasks,
              ),
            ),
            ui.DecorationListItem(
              key: const ValueKey('recover-kernel-data'),
              leading: const ui.GlyphIcon(flapp.AppGlyphs.memory),
              title: Text(context.l10n.recoverKernelCleanupAndMigration),
              trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
              onPressed: () => showKernelRecoverySheet(
                context: context,
                service: services.kernel,
                tasks: services.tasks,
                steamProcess: services.library.processActions,
              ),
            ),
            ui.DecorationListItem(
              key: const ValueKey('recover-cloud-data'),
              leading: const ui.GlyphIcon(flapp.AppGlyphs.cloudSync),
              title: Text(context.l10n.recoverCloudPluginAndMigration),
              trailing: const ui.GlyphIcon(flapp.AppGlyphs.chevronForward),
              onPressed: () => showCloudRecoverySheet(
                context,
                service: services.cloud,
                tasks: services.tasks,
                steam: services.library.processActions,
              ),
            ),
          ],
        ),
      ],
    ),
  ),
);
