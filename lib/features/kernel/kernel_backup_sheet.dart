// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'kernel_service.dart';

Future<KernelBackup?> showKernelBackupSheet({
  required BuildContext context,
  required KernelService service,
}) => ui.showModalSideSheet<KernelBackup>(
  context: context,
  builder: (_) => _KernelBackupSheet(service: service),
);

class _KernelBackupSheet extends StatefulWidget {
  const _KernelBackupSheet({required this.service});

  final KernelService service;

  @override
  State<_KernelBackupSheet> createState() => _KernelBackupSheetState();
}

class _KernelBackupSheetState extends State<_KernelBackupSheet> {
  bool _busy = false;

  KernelService get service => widget.service;

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final message = await action();
      if (mounted && message != null) ui.showAppSuccess(context, message);
    } catch (error) {
      if (mounted) ui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setRetention(int count) => _run(() async {
    await service.setBackupRetentionCount(count);
    return mounted ? context.l10n.kernelBackupRetentionSaved : null;
  });

  Future<void> _prune() => _run(() async {
    final accepted = await ui.AppDialogs.confirm(
      context,
      title: context.l10n.kernelBackupPrune,
      message: context.l10n.kernelBackupPruneConfirmation(
        service.backupRetentionCount,
      ),
      destructive: true,
    );
    if (accepted != true || !mounted) return null;
    final removed = await service.pruneBackups();
    return mounted ? context.l10n.kernelBackupPruned(removed) : null;
  });

  Future<void> _delete(KernelBackup backup) => _run(() async {
    final accepted = await ui.AppDialogs.confirm(
      context,
      title: context.l10n.delete,
      message:
          '${context.l10n.kernelBackupDeleteConfirmation}\n\n'
          '${backup.reason}\n${_date(backup)}',
      destructive: true,
    );
    if (accepted != true || !mounted) return null;
    await service.deleteBackup(backup.id);
    return null;
  });

  String _date(KernelBackup backup) =>
      backup.createdAt.toLocal().toString().split('.').first;

  Widget _backupRow(KernelBackup backup) => ui.DecorationListItem(
    key: ValueKey('kernel-backup-${backup.id}'),
    leading: const ui.GlyphIcon(ui.AppGlyphs.undo),
    title: Text(backup.reason),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('${_date(backup)} · ${backup.files.length} ${context.l10n.files}'),
        if (backup.protectedFromCleanup)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ui.MetaChip(label: context.l10n.kernelBackupProtected),
          ),
      ],
    ),
    onPressed: _busy ? null : () => Navigator.of(context).pop(backup),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('delete-kernel-backup-${backup.id}'),
          tooltip: context.l10n.delete,
          icon: const ui.GlyphIcon(ui.AppGlyphs.delete, size: 18),
          onPressed: _busy ? null : () => _delete(backup),
        ),
        const ui.GlyphIcon(ui.AppGlyphs.chevronForward, size: 18),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) {
      final backups = service.backups;
      final count = service.backupRetentionCount;
      final choices = {5, 10, 20, 50, count}.toList()..sort();
      final canPrune =
          backups.where((backup) => !backup.protectedFromCleanup).length >
          count;
      return ui.SideSheetScaffold(
        title: context.l10n.switchAndRecoveryBackups,
        actions: [
          ui.CommonPopupBox(
            popupBuilder: (_) => ui.CommonPopupMenu(
              items: [
                for (final choice in choices)
                  ui.CommonPopupMenuItem(
                    label: context.l10n.kernelBackupKeepCount(choice),
                    checked: count == choice,
                    onPressed: () => _setRetention(choice),
                  ),
              ],
            ),
            targetBuilder: (open) => ui.SideSheetHeaderButton(
              key: const ValueKey('kernel-backup-retention'),
              tooltip: context.l10n.kernelBackupRetention,
              icon: const ui.GlyphIcon(ui.AppGlyphs.settings, size: 20),
              onPressed: _busy ? null : open,
            ),
          ),
          ui.SideSheetHeaderButton(
            key: const ValueKey('prune-kernel-backups'),
            tooltip: context.l10n.kernelBackupPrune,
            icon: const ui.GlyphIcon(ui.AppGlyphs.broom, size: 20),
            onPressed: _busy || !canPrune ? null : _prune,
          ),
        ],
        body: ui.CommonScrollBar(
          controller: null,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              ui.SideSheetScaffold.headerHeight + 16,
              16,
              20 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              ui.ListHeader(title: context.l10n.kernelBackupKeepCount(count)),
              ui.AnimatedEntries(
                grouped: true,
                children: [for (final backup in backups) _backupRow(backup)],
              ),
              if (backups.isEmpty)
                ui.NullStatus(
                  scrollable: false,
                  label: context.l10n.switchAndRecoveryBackups,
                  description: context
                      .l10n
                      .aRecoverableSnapshotIsSavedBeforeSwitchingOrUninstalling,
                  illustration: ui.NullStatusIllustration.data,
                ),
              ui.ListFooter(
                text: context.l10n.kernelBackupRetentionDescription,
              ),
            ],
          ),
        ),
      );
    },
  );
}
