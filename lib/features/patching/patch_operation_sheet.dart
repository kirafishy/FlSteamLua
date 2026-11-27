import 'package:flutter/material.dart';

import '../../ui/localization.dart';
import '../../ui/ui.dart' as ui;
import 'patching_service.dart';
import 'v38_config.dart';

class PatchInstallConfirmation {
  const PatchInstallConfirmation({this.v38Identity});
  final V38SteamIdentity? v38Identity;
}

Future<PatchInstallConfirmation?> showPatchInstallSheet(
  BuildContext context,
  PatchInstallPlan plan, {
  String? title,
  String? gameName,
  V38SteamIdentity? steamIdentity,
}) => ui.showModalSideSheet<PatchInstallConfirmation>(
  context: context,
  builder: (_) => _PatchInstallSheet(
    plan: plan,
    title: title,
    gameName: gameName,
    steamIdentity: steamIdentity,
  ),
);

class _PatchInstallSheet extends StatefulWidget {
  const _PatchInstallSheet({
    required this.plan,
    this.title,
    this.gameName,
    this.steamIdentity,
  });
  final PatchInstallPlan plan;
  final String? title, gameName;
  final V38SteamIdentity? steamIdentity;

  @override
  State<_PatchInstallSheet> createState() => _PatchInstallSheetState();
}

class _PatchInstallSheetState extends State<_PatchInstallSheet> {
  bool _writeAccount = false;

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final plan = widget.plan;
    final identity = widget.steamIdentity;
    final canWriteAccount = identity != null && plan.canWriteV38Identity;
    return ui.SideSheetScaffold(
      title: widget.title ?? texts.installPatch,
      actions: [
        ui.SideSheetHeaderButton(
          key: const ValueKey('confirm-patch-install'),
          tooltip: texts.install,
          onPressed: () => Navigator.pop(
            context,
            PatchInstallConfirmation(
              v38Identity: _writeAccount ? identity : null,
            ),
          ),
          icon: const ui.GlyphIcon(ui.AppGlyphs.checkCircle, size: 22),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          ui.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          if (plan.kind == 'v38')
            ui.generateSection(
              items: [
                ui.DecorationListItem(
                  title: Text(texts.v38WriteAccountOnInstall),
                  subtitle: Text(
                    !plan.canWriteV38Identity
                        ? texts.v38NoUserConfiguration
                        : identity == null
                        ? texts
                              .noRecentSteamAccountWasReadSignInToSteamThenRefreshTheState
                        : '${identity.name} · ${identity.steamId}',
                  ),
                  onPressed: canWriteAccount
                      ? () => setState(() => _writeAccount = !_writeAccount)
                      : null,
                  trailing: ui.CommonCheckBox(
                    key: const ValueKey('patch-write-steam-account'),
                    value: _writeAccount,
                    onChanged: canWriteAccount
                        ? (value) => setState(() => _writeAccount = value!)
                        : null,
                  ),
                ),
              ],
              footer: texts.v38AccountWriteHint,
            ),
          _targetSection(target: plan.target, gameName: widget.gameName),
          ui.generateSection(
            title: texts.patchPackage,
            items: [
              ui.DecorationListItem(
                leading: const ui.GlyphIcon(ui.AppGlyphs.puzzle, size: 20),
                title: Text(plan.label ?? plan.kind),
                subtitle: Text(
                  texts.patchFileCount('${plan.preview.fileCount}'),
                ),
              ),
              ui.DecorationListItem(
                title: Text(texts.patchTargetBuild),
                subtitle: Text(plan.buildId ?? texts.patchUnknownCompatibility),
              ),
              ui.DecorationListItem(
                title: Text(texts.patchArchiveRoot),
                subtitle: SelectableText(
                  texts.patchPathMapping(
                    plan.archiveRoot?.isNotEmpty == true
                        ? plan.archiveRoot!
                        : texts.patchPackageRoot,
                    plan.target.directory,
                  ),
                ),
              ),
              if (plan.isNoOp)
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.verified, size: 20),
                  title: Text(texts.patchAlreadyInstalled),
                ),
            ],
          ),
          if (plan.preview.affectedInstallations.isNotEmpty)
            ui.generateSection(
              title: texts.patchAffectedInstallations,
              items: [
                for (final installation in plan.preview.affectedInstallations)
                  ui.DecorationListItem(
                    leading: const ui.GlyphIcon(ui.AppGlyphs.warning, size: 20),
                    title: Text(installation.label ?? installation.kind),
                    subtitle: Text(
                      texts.gameBuildVersion(installation.gameVersion),
                    ),
                  ),
              ],
            ),
          if (plan.preview.conflictFiles.isNotEmpty) ...[
            ui.generateSection(
              title: texts.patchConflictTitle,
              items: [
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.warning, size: 20),
                  title: Text(
                    texts.patchConflictWarning(
                      '${plan.preview.conflictFiles.length}',
                    ),
                  ),
                ),
              ],
            ),
            _fileSection(
              title: texts.patchConflictTitle,
              paths: plan.preview.conflictFiles,
              glyph: ui.AppGlyphs.warning,
            ),
          ],
          _fileSection(
            title: texts.patchWillReplaceFiles,
            paths: plan.preview.replacedFiles,
            glyph: ui.AppGlyphs.swap,
          ),
          _fileSection(
            title: texts.patchWillAddFiles,
            paths: plan.preview.addedFiles,
            glyph: ui.AppGlyphs.add,
          ),
          _fileSection(
            title: texts.patchWillRestoreFiles,
            paths: plan.preview.restoredFiles,
            glyph: ui.AppGlyphs.undo,
          ),
          _fileSection(
            title: texts.patchWillReapplyFiles,
            paths: plan.preview.reappliedFiles,
            glyph: ui.AppGlyphs.layers,
          ),
          _fileSection(
            title: texts.patchWillRemoveFiles,
            paths: plan.preview.removedFiles,
            glyph: ui.AppGlyphs.delete,
          ),
          _fileSection(
            title: texts.patchWillPreserveFiles,
            paths: plan.preview.preservedFiles,
            glyph: ui.AppGlyphs.info,
          ),
        ],
      ),
    );
  }
}

Future<bool?> showPatchUninstallSheet(
  BuildContext context,
  PatchUninstallPlan plan, {
  String? title,
  String? gameName,
}) => ui.showModalSideSheet<bool>(
  context: context,
  builder: (context) {
    final texts = context.l10n;
    return ui.SideSheetScaffold(
      title: title ?? texts.uninstallPatch,
      actions: [
        ui.SideSheetHeaderButton(
          tooltip: texts.uninstall,
          onPressed: () => Navigator.pop(context, true),
          icon: const ui.GlyphIcon(ui.AppGlyphs.undo, size: 22),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          ui.SideSheetScaffold.headerHeight + 16,
          16,
          24,
        ),
        children: [
          _targetSection(target: plan.target, gameName: gameName),
          ui.generateSection(
            title: texts.patchPackage,
            items: [
              ui.DecorationListItem(
                title: Text(plan.installation.label ?? plan.installation.kind),
                subtitle: Text(
                  texts.gameBuildVersion(plan.installation.gameVersion),
                ),
              ),
            ],
          ),
          if (plan.versionChanged || plan.preservedFiles.isNotEmpty)
            ui.generateSection(
              items: [
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(ui.AppGlyphs.warning, size: 20),
                  title: Text(texts.patchRestoreIncomplete),
                ),
              ],
            ),
          _fileSection(
            title: texts.patchWillRestoreFiles,
            paths: plan.restoredFiles,
            glyph: ui.AppGlyphs.undo,
          ),
          _fileSection(
            title: texts.patchWillRemoveFiles,
            paths: plan.removedFiles,
            glyph: ui.AppGlyphs.delete,
          ),
          _fileSection(
            title: texts.patchWillReapplyFiles,
            paths: plan.reappliedFiles,
            glyph: ui.AppGlyphs.layers,
          ),
          _fileSection(
            title: texts.patchWillPreserveFiles,
            paths: plan.preservedFiles,
            glyph: ui.AppGlyphs.info,
          ),
        ],
      ),
    );
  },
);

Widget _targetSection({required PatchTarget target, String? gameName}) =>
    Builder(
      builder: (context) => ui.generateSection(
        title: context.l10n.game,
        items: [
          ui.DecorationListItem(
            leading: const ui.GlyphIcon(ui.AppGlyphs.profiles, size: 20),
            title: Text(
              gameName == null
                  ? 'AppID ${target.appId}'
                  : context.l10n.patchDownloadedForGame(
                      gameName,
                      '${target.appId}',
                    ),
            ),
            subtitle: SelectableText(target.directory),
          ),
          ui.DecorationListItem(
            title: Text(context.l10n.gameBuildVersion(target.gameVersion)),
          ),
        ],
      ),
    );

Widget _fileSection({
  required String title,
  required List<String> paths,
  required ui.Glyph glyph,
}) {
  if (paths.isEmpty) return const SizedBox.shrink();
  return Builder(
    builder: (context) => ui.generateSection(
      title: title,
      items: [
        for (final path in paths.take(200))
          ui.DecorationListItem(
            leading: ui.GlyphIcon(glyph, size: 20),
            title: SelectableText(path),
          ),
      ],
      footer: paths.length > 200
          ? context.l10n.andMoreFiles('${paths.length - 200}')
          : null,
    ),
  );
}
