import 'package:prism_ui/prism_ui.dart' as ui;
import 'package:prism_ui/icons/icons.dart' as ui;
import 'package:flapp_ui/flapp_ui.dart' as flapp;
import 'package:fl_steam_lua/app/feedback.dart' as appui;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter/services.dart';

import 'package:fl_steam_lua/l10n/localization.dart';

import '../editor/editor_development_guide.dart';
import '../manifests/manifest_script_parser.dart';
import '../manifests/manifest_source_service.dart';

class ScriptSourceEditorPage extends StatefulWidget {
  const ScriptSourceEditorPage({
    super.key,
    required this.service,
    required this.sourceId,
    required this.title,
  });

  final ManifestSourceService service;
  final String sourceId;
  final String title;

  @override
  State<ScriptSourceEditorPage> createState() => _ScriptSourceEditorPageState();
}

class _ScriptSourceEditorPageState extends State<ScriptSourceEditorPage> {
  final _editor = flapp.CodeEditorController();
  String _saved = '';
  String? _error;
  bool _loading = true;
  bool _saving = false;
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
      final text = widget.service.scriptFor(widget.sourceId);
      if (!mounted) return;
      _saved = text;
      _editor.text = text;
      setState(() {
        _loading = false;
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
    if (_loading || _saving || !_dirty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final text = _editor.text;
    try {
      await widget.service.saveScript(widget.sourceId, text);
      if (!mounted) return;
      setState(() => _saved = text);
      appui.showAppSuccess(context, context.l10n.scriptSaved);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _validate() {
    try {
      final definition = ManifestScriptParser.parse(_editor.text);
      if (definition.id != widget.sourceId) {
        throw FormatException(
          'Script ID changed from ${widget.sourceId} to ${definition.id}',
        );
      }
      appui.showAppSuccess(context, context.l10n.scriptIsValid);
    } catch (error) {
      setState(() => _error = '$error');
    }
  }

  Future<void> _close() async {
    if (_saving) return;
    if (_dirty) {
      final discard = await ui.showFloatingDialog<bool>(
        context: context,
        child: Builder(
          builder: (context) => ui.AlertDialog(
            title: context.l10n.discardUnsavedChanges,
            destructive: true,
            actions: [
              ui.TextButton(
                child: Text(context.l10n.keepEditing),
                onPressed: () => Navigator.pop(context, false),
              ),
              ui.TextButton(
                child: Text(context.l10n.discard),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
            child: Text(context.l10n.theseScriptChangesHaveNotBeenSaved),
          ),
        ),
      );
      if (discard != true || !mounted) return;
    }
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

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
      child: flapp.AppScaffold(
        isLoading: _saving,
        title:
            '${context.l10n.editScript} · ${widget.title}${_dirty ? ' *' : ''}',
        backAction: _close,
        actions: [
          flapp.DashboardIconButton(
            key: const ValueKey('script-editor-search'),
            tooltip: context.l10n.search,
            glyph: flapp.AppGlyphs.search,
            onPressed: _loading || _saving ? null : _editor.search,
          ),
          ui.PopupAnchor(
            key: const ValueKey('script-tools'),
            targetBuilder: (open) => IconButton(
              tooltip: context.l10n.more,
              onPressed: _loading ? null : open,
              style: ButtonStyle.from(
                minimumSize: const Size.square(40),
                fixedSize: const Size.square(40),
                tapTargetSize: TapTargetSize.shrinkWrap,
                shape: const CircleBorder(),
              ),
              icon: const ui.GlyphIcon(flapp.AppGlyphs.more, size: 20),
            ),
            popupBuilder: (_) => ui.PopupMenu(
              items: [
                ..._editor.menuItems(context, enabled: !_loading && !_saving),
                ui.PopupMenuItem(
                  glyph: flapp.AppGlyphs.info,
                  label: context.l10n.editorDevelopmentGuide,
                  section: const ui.PopupMenuSection(),
                  onPressed: () => showEditorDevelopmentGuide(
                    context,
                    kind: EditorGuideKind.contentSource,
                  ),
                ),
                ui.PopupMenuItem(
                  glyph: flapp.AppGlyphs.verified,
                  label: context.l10n.validateScript,
                  section: const ui.PopupMenuSection(),
                  onPressed: _loading ? null : _validate,
                ),
              ],
            ),
          ),
        ],
        trailingAction: IconButton(
          key: const ValueKey('script-save'),
          tooltip: context.l10n.save,
          onPressed: _loading || _saving || !_dirty ? null : _save,
          style: ButtonStyle.from(
            minimumSize: const Size.square(40),
            fixedSize: const Size.square(40),
            tapTargetSize: TapTargetSize.shrinkWrap,
            shape: const CircleBorder(),
          ),
          icon: const ui.GlyphIcon(flapp.AppGlyphs.check, size: 20),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  flapp.pageContentTopInset,
                  16,
                  8,
                ),
                child: ui.Card(
                  isError: true,
                  inert: true,
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(_error!),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: ui.ActivityIndicator.page())
                  : flapp.CommonCodeEditor(
                      key: const ValueKey('script-editor-content'),
                      controller: _editor,
                      language: flapp.CodeEditorLanguage.javaScript,
                      readOnly: _saving,
                      topInset: _error == null ? flapp.pageContentTopInset : 8,
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.sourceId}.js',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ui.AppTextStyle.caption1
                          .of(context)
                          .copyWith(
                            color: context.colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    context.l10n.editorStatus(
                      _editor.line,
                      _editor.column,
                      _editor.lineCount,
                    ),
                    style: ui.AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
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
