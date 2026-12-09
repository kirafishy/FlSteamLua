import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import 'package:fl_steam_lua/l10n/localization.dart';

import 'patching_service.dart';
import 'v38_config.dart';

class PatchInstallConfirmation {
  const PatchInstallConfirmation({this.v38Identity, this.plan});
  final V38SteamIdentity? v38Identity;
  final PatchInstallPlan? plan;
}

Future<PatchInstallConfirmation?> showPatchInstallSheet(
  BuildContext context,
  PatchInstallPlan plan, {
  String? title,
  String? gameName,
  V38SteamIdentity? steamIdentity,
  Future<PatchInstallPlan> Function(Set<String>)? onSelectExecutables,
}) => ui.showModalSideSheet<PatchInstallConfirmation>(
  context: context,
  builder: (_) => _PatchInstallSheet(
    plan: plan,
    title: title,
    gameName: gameName,
    steamIdentity: steamIdentity,
    onSelectExecutables: onSelectExecutables,
  ),
);

class _PatchInstallSheet extends StatefulWidget {
  const _PatchInstallSheet({
    required this.plan,
    this.title,
    this.gameName,
    this.steamIdentity,
    this.onSelectExecutables,
  });
  final PatchInstallPlan plan;
  final String? title, gameName;
  final V38SteamIdentity? steamIdentity;
  final Future<PatchInstallPlan> Function(Set<String>)? onSelectExecutables;

  @override
  State<_PatchInstallSheet> createState() => _PatchInstallSheetState();
}

class _PatchInstallSheetState extends State<_PatchInstallSheet> {
  late PatchInstallPlan _plan = widget.plan;
  bool _writeAccount = false;
  bool _updating = false;

  Future<void> _selectExecutable(PatchExecutableFile file, bool deploy) async {
    final select = widget.onSelectExecutables;
    if (_updating || select == null) return;
    final preserved = {
      for (final executable in _plan.executableFiles)
        if (executable.preserved) executable.path,
    };
    if (deploy) {
      preserved.remove(file.path);
    } else {
      preserved.add(file.path);
    }
    setState(() => _updating = true);
    try {
      final plan = await select(preserved);
      if (mounted) {
        setState(() {
          _plan = plan;
          if (!plan.canWriteV38Identity) _writeAccount = false;
        });
      }
    } catch (error) {
      if (mounted) appui.showAppError(context, error);
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Widget _executableRow(PatchExecutableFile file) {
    final texts = context.l10n;
    final number = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    final currentSize = file.currentSize;
    final status = file.preserved
        ? currentSize == null
              ? texts.patchExecutableSkipped
              : texts.patchExecutablePreserved
        : texts.patchExecutableDeploy;
    final selectable = !_updating && widget.onSelectExecutables != null;
    return ui.DecorationListItem(
      key: ValueKey('patch-executable-${file.path}'),
      leading: const ui.GlyphIcon(flapp.AppGlyphs.code, size: 20),
      title: Text(file.path),
      subtitle: Text(
        [
          texts.patchExecutableSizes(
            currentSize == null
                ? texts.patchExecutableMissing
                : '${number.format(currentSize)} B',
            '${number.format(file.patchSize)} B',
          ),
          status,
        ].join('\n'),
      ),
      onPressed: selectable
          ? () => _selectExecutable(file, file.preserved)
          : null,
      trailing: ui.Checkbox(
        key: ValueKey('patch-executable-select-${file.path}'),
        value: !file.preserved,
        onChanged: selectable
            ? (value) => _selectExecutable(file, value!)
            : null,
      ),
    );
  }

  Widget _otherFilesSummary() {
    final texts = context.l10n;
    final preview = _plan.preview;
    final sections = [
      (
        texts.patchWillReplaceFiles,
        preview.replacedFiles,
        flapp.AppGlyphs.swap,
      ),
      (texts.patchWillAddFiles, preview.addedFiles, flapp.AppGlyphs.add),
      (
        texts.patchWillRestoreFiles,
        preview.restoredFiles,
        flapp.AppGlyphs.undo,
      ),
      (
        texts.patchWillReapplyFiles,
        preview.reappliedFiles,
        flapp.AppGlyphs.layers,
      ),
      (
        texts.patchWillRemoveFiles,
        preview.removedFiles,
        flapp.AppGlyphs.delete,
      ),
      (
        texts.patchWillPreserveFiles,
        preview.preservedFiles,
        flapp.AppGlyphs.info,
      ),
    ];
    return ui.generateSection(
      title: texts.patchOtherFilesSummary,
      items: [
        for (final (title, paths, glyph) in sections)
          if (paths.where((path) => !path.toLowerCase().endsWith('.exe')).length
              case final count when count > 0)
            ui.DecorationListItem(
              leading: ui.GlyphIcon(glyph, size: 20),
              title: Text(title),
              trailing: Text(texts.patchFileCount('$count')),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = context.l10n;
    final plan = _plan;
    final identity = widget.steamIdentity;
    final canWriteAccount =
        !_updating && identity != null && plan.canWriteV38Identity;
    return flapp.SideSheetScaffold(
      title: widget.title ?? texts.installPatch,
      actions: [
        flapp.SideSheetHeaderButton(
          key: const ValueKey('confirm-patch-install'),
          tooltip: texts.install,
          onPressed: _updating
              ? null
              : () => Navigator.pop(
                  context,
                  PatchInstallConfirmation(
                    v38Identity: _writeAccount ? identity : null,
                    plan: plan,
                  ),
                ),
          icon: _updating
              ? const ui.ActivityIndicator(size: 22)
              : const ui.GlyphIcon(flapp.AppGlyphs.checkCircle, size: 22),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          flapp.SideSheetScaffold.headerHeight + 16,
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
                  trailing: ui.Checkbox(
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
                leading: const ui.GlyphIcon(flapp.AppGlyphs.puzzle, size: 20),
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
                    p.join(plan.target.directory, plan.destinationRoot ?? ''),
                  ),
                ),
              ),
              if (plan.isNoOp)
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(
                    flapp.AppGlyphs.verified,
                    size: 20,
                  ),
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
                    leading: const ui.GlyphIcon(
                      flapp.AppGlyphs.warning,
                      size: 20,
                    ),
                    title: Text(installation.label ?? installation.kind),
                    subtitle: Text(
                      texts.gameBuildVersion(installation.gameVersion),
                    ),
                  ),
              ],
            ),
          if (plan.executableFiles.isNotEmpty)
            ui.generateSection(
              title: texts.patchExecutableFiles,
              items: plan.executableFiles.map(_executableRow),
              footer: texts.patchExecutableSelectionHint,
            ),
          if (plan.preview.conflictFiles.isNotEmpty)
            ui.generateSection(
              title: texts.patchConflictTitle,
              items: [
                ui.DecorationListItem(
                  leading: const ui.GlyphIcon(
                    flapp.AppGlyphs.warning,
                    size: 20,
                  ),
                  title: Text(
                    texts.patchConflictWarning(
                      '${plan.preview.conflictFiles.length}',
                    ),
                  ),
                ),
              ],
            ),
          _otherFilesSummary(),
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
    return flapp.SideSheetScaffold(
      title: title ?? texts.uninstallPatch,
      actions: [
        flapp.SideSheetHeaderButton(
          tooltip: texts.uninstall,
          onPressed: () => Navigator.pop(context, true),
          icon: const ui.GlyphIcon(flapp.AppGlyphs.undo, size: 22),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          flapp.SideSheetScaffold.headerHeight + 16,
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
                  leading: const ui.GlyphIcon(
                    flapp.AppGlyphs.warning,
                    size: 20,
                  ),
                  title: Text(texts.patchRestoreIncomplete),
                ),
              ],
            ),
          _fileSection(
            title: texts.patchWillRestoreFiles,
            paths: plan.restoredFiles,
            glyph: flapp.AppGlyphs.undo,
          ),
          _fileSection(
            title: texts.patchWillRemoveFiles,
            paths: plan.removedFiles,
            glyph: flapp.AppGlyphs.delete,
          ),
          _fileSection(
            title: texts.patchWillReapplyFiles,
            paths: plan.reappliedFiles,
            glyph: flapp.AppGlyphs.layers,
          ),
          _fileSection(
            title: texts.patchWillPreserveFiles,
            paths: plan.preservedFiles,
            glyph: flapp.AppGlyphs.info,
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
            leading: const ui.GlyphIcon(flapp.AppGlyphs.profiles, size: 20),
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
