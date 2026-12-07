// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/game_entry.dart';
import '../../core/task_center.dart';
import '../../ui/ui.dart' as ui;
import '../content_sources/lua_import_summary.dart';
import '../content_sources/lua_structure_page.dart';
import '../editor/editor_development_guide.dart';
import '../steam_protocol/steam_dlc_catalog.dart';
import 'library_service.dart';
import 'file_recovery_sheet.dart';
import 'manifest_validation_feedback.dart';
import '../../ui/localization.dart';

class LuaEditorPage extends StatefulWidget {
  const LuaEditorPage({
    super.key,
    required this.library,
    required this.game,
    this.tasks,
    this.catalogService,
  });

  final LibraryService library;
  final GameEntry game;
  final TaskCenter? tasks;
  final SteamDlcCatalogService? catalogService;

  @override
  State<LuaEditorPage> createState() => _LuaEditorPageState();
}

class _LuaEditorPageState extends State<LuaEditorPage> {
  final _editor = ui.CodeEditorController();
  String _saved = '';
  String? _error;
  bool _loading = true;
  bool _saving = false;
  bool _loaded = false;
  bool _allowPop = false;
  bool get _dirty => _editor.text != _saved;

  @override
  void initState() {
    super.initState();
    _editor.addListener(_changed);
    _load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final text = await widget.library.readLua(widget.game.appId);
      if (!mounted) return;
      _saved = text;
      _editor.text = text;
      setState(() {
        _loading = false;
        _loaded = true;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$error';
        });
      }
    }
  }

  Future<void> _save() async {
    final localeText = context.l10n;
    if (_loading || _saving || !_dirty || !_loaded) return;
    setState(() => _saving = true);
    final text = _editor.text;
    try {
      final validation = await widget.library.saveLua(widget.game.appId, text);
      if (!mounted) return;
      setState(() {
        _saved = text;
        _error = null;
      });
      if (!showLuaValidationFeedback(
        context,
        validation,
        gameName: widget.game.name,
      )) {
        ui.showAppSuccess(context, localeText.luaSavedTheOriginalWasBackedUp);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _backups() async {
    if (_dirty) {
      final discard = await ui.AppDialogs.confirm(
        context,
        title: context.l10n.discardUnsavedChanges,
        message: context.l10n.theseChangesHaveNotBeenSavedToTheLuaFile,
        confirmText: context.l10n.discard,
        destructive: true,
      );
      if (discard != true || !mounted) return;
    }
    final restored = await showFileRecoverySheet(
      context: context,
      library: widget.library,
      tasks: widget.tasks,
      appId: widget.game.appId,
    );
    if (restored && mounted) await _load();
  }

  Future<void> _close() async {
    final localeText = context.l10n;
    if (_saving) return;
    if (_dirty) {
      final discard = await ui.showFlDialog<bool>(
        context: context,
        builder: (context) => ui.CommonDialog(
          title: localeText.discardUnsavedChanges,
          destructive: true,
          actions: [
            ui.CommonDialogAction(
              label: localeText.keepEditing,
              onPressed: () => Navigator.pop(context, false),
            ),
            ui.CommonDialogAction(
              label: localeText.discard,
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
          child: Text(localeText.theseChangesHaveNotBeenSavedToTheLuaFile),
        ),
      );
      if (discard != true || !mounted) return;
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _insert(String text) {
    final selection = _editor.selection;
    final start = selection.isValid ? selection.start : _editor.text.length;
    final end = selection.isValid ? selection.end : start;
    _editor.replaceRange(start, end, text);
    _editor.requestFocus();
  }

  void _setPins(bool enabled) {
    var changed = 0;
    final text = _editor.text.replaceAllMapped(
      RegExp(
        r'^([ \t]*)(--[ \t]*)?(setManifestid[ \t]*\([^\r\n]*\))[ \t]*$',
        multiLine: true,
      ),
      (match) {
        if ((match[2] == null) == enabled) return match[0]!;
        changed++;
        return '${match[1]}${enabled ? '' : '-- '}${match[3]}';
      },
    );
    _editor.replaceRange(0, _editor.text.length, text);
    ui.showAppFeedback(
      context,
      context.l10n.manifestPinsSaveToApply(
        (changed).toString(),
        ((enabled ? context.l10n.enabled2 : context.l10n.commented)).toString(),
      ),
    );
  }

  Future<void> _inspect() => showLuaStructureSheet(
    context,
    summary: LuaImportSummary.parse(
      source: _editor.text,
      targetAppId: widget.game.appId,
      storeDlcIds: const [],
    ),
    catalogService: widget.catalogService,
  );

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Like FlClash's editor, keep drag-back disabled during text selection.
    canPop: _allowPop,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) _close();
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
      },
      child: ui.CommonScaffold(
        isLoading: _saving,
        title:
            '${context.l10n.editLua} · ${widget.game.name}${_dirty ? ' *' : ''}',
        backAction: _close,
        actions: [
          ui.DashboardIconButton(
            key: const ValueKey('lua-editor-inspect'),
            tooltip: context.l10n.contentImportLuaStructure,
            glyph: ui.AppGlyphs.info,
            onPressed: _loading || _saving || !_loaded ? null : _inspect,
          ),
          ui.DashboardIconButton(
            key: const ValueKey('lua-editor-search'),
            tooltip: context.l10n.search,
            glyph: ui.AppGlyphs.search,
            onPressed: _loading || _saving || !_loaded ? null : _editor.search,
          ),
          ui.DashboardIconButton(
            key: const ValueKey('lua-editor-backups'),
            glyph: ui.AppGlyphs.undo,
            tooltip: context.l10n.fileRecoveryTitle,
            onPressed: _loading || _saving ? null : _backups,
          ),
          ui.CommonPopupBox(
            key: const ValueKey('lua-editor-tools'),
            targetBuilder: (open) => IconButton(
              tooltip: context.l10n.more,
              onPressed: _loading || _saving ? null : open,
              style: IconButton.styleFrom(
                minimumSize: const Size.square(40),
                fixedSize: const Size.square(40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const CircleBorder(),
              ),
              icon: const ui.GlyphIcon(ui.AppGlyphs.more, size: 20),
            ),
            popupBuilder: (_) => ui.CommonPopupMenu(
              items: [
                ..._editor.menuItems(
                  context,
                  enabled: !_loading && !_saving && _loaded,
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.info,
                  label: context.l10n.editorDevelopmentGuide,
                  section: const ui.CommonPopupMenuSection(),
                  onPressed: () => showEditorDevelopmentGuide(
                    context,
                    kind: EditorGuideKind.lua,
                  ),
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.code,
                  label: 'addappid(AppID)',
                  section: const ui.CommonPopupMenuSection(),
                  onPressed: _loading || _saving
                      ? null
                      : () => _insert('addappid(${widget.game.appId})\n'),
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.code,
                  label: 'addappid(DepotID, 1, "key")',
                  onPressed: _loading || _saving
                      ? null
                      : () => _insert('addappid(DepotID, 1, "key")\n'),
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.code,
                  label: 'addtoken(AppID, "token")',
                  onPressed: _loading || _saving
                      ? null
                      : () => _insert(
                          'addtoken(${widget.game.appId}, "token")\n',
                        ),
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.code,
                  label: 'setManifestid',
                  onPressed: _loading || _saving
                      ? null
                      : () => _insert(
                          'setManifestid(DepotID, "manifestId", 0)\n',
                        ),
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.pin,
                  label: context.l10n.enablePins,
                  section: const ui.CommonPopupMenuSection(),
                  onPressed: _loading || _saving ? null : () => _setPins(true),
                ),
                ui.CommonPopupMenuItem(
                  glyph: ui.AppGlyphs.lockOpen,
                  label: context.l10n.disablePins,
                  onPressed: _loading || _saving ? null : () => _setPins(false),
                ),
              ],
            ),
          ),
        ],
        trailingAction: IconButton(
          key: const ValueKey('lua-editor-save'),
          tooltip: context.l10n.save,
          onPressed: _loading || _saving || !_dirty || !_loaded ? null : _save,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(40),
            fixedSize: const Size.square(40),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const CircleBorder(),
          ),
          icon: const ui.GlyphIcon(ui.AppGlyphs.check, size: 20),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  ui.pageContentTopInset,
                  16,
                  8,
                ),
                child: ui.CommonCard(
                  isError: true,
                  inert: true,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Expanded(child: SelectableText(_error!)),
                      TextButton(
                        onPressed: _saving ? null : _load,
                        child: Text(context.l10n.reload),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: ui.CommonCircleLoading.page())
                  : ui.CommonCodeEditor(
                      key: const ValueKey('lua-editor-content'),
                      controller: _editor,
                      language: ui.CodeEditorLanguage.lua,
                      readOnly: _saving || !_loaded,
                      topInset: _error == null ? ui.pageContentTopInset : 8,
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'AppID ${widget.game.appId} · ${widget.game.luaPath}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ui.AppTextStyle.caption1.of(context),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    context.l10n.editorStatus(
                      _editor.line,
                      _editor.column,
                      _editor.lineCount,
                    ),
                    style: ui.AppTextStyle.caption1.of(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
