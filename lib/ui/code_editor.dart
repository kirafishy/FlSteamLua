// Adapted from FlClash lib/pages/editor.dart (EditorView, _CodeEditor, FindPanel)
// at 7fd417fb9a9a277c6a9339a8ac87f907df7c25f7.
// Uses the compatible, pre-Rust code_forge 9.10.0 editor package (MIT).
// SPDX-License-Identifier: GPL-3.0-only
import 'package:code_forge/code_forge.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/languages/plaintext.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

import 'button.dart';
import 'context.dart';
import 'elastic_press.dart';
import 'goo.dart';
import 'icons/icons.dart';
import 'localization.dart';
import 'metrics.dart';
import 'popup.dart';
import 'search_field.dart';
import 'surface.dart';
import 'typography.dart';

enum CodeEditorLanguage { lua, javaScript, json, ini, plainText }

/// Owns document, selection, history, find and view settings for one editor.
class CodeEditorController extends ChangeNotifier {
  CodeEditorController() {
    _find = FindController(_code);
    _code.addListener(notifyListeners);
    _undo.addListener(notifyListeners);
    _find.addListener(notifyListeners);
  }

  final _code = CodeForgeController()..tabSize = 2;
  final _undo = UndoRedoController();
  late final FindController _find;
  bool _lineWrap = false;
  double _fontSize = 14;

  String get text => _code.text;
  TextSelection get selection => _code.selection;
  int get lineCount => _code.lineCount;
  int get line => _code.getLineAtOffset(selection.extentOffset) + 1;
  int get column =>
      selection.extentOffset - _code.getLineStartOffset(line - 1) + 1;

  set text(String value) {
    _code.text = value;
    _code.selection = const TextSelection.collapsed(offset: 0);
    _undo.clear();
  }

  set selection(TextSelection value) => _code.selection = value;

  void replaceRange(int start, int end, String replacement) =>
      _code.replaceRange(start, end, replacement);

  void requestFocus() => _code.focusNode?.requestFocus();

  void search({bool replace = false}) {
    _find.isReplaceMode = replace;
    _find.isActive = true;
    _find.findInputFocusNode.requestFocus();
  }

  List<CommonPopupMenuItem> menuItems(
    BuildContext context, {
    required bool enabled,
  }) {
    final l10n = context.l10n;
    return [
      CommonPopupMenuItem(
        glyph: AppGlyphs.undo,
        label: l10n.undo,
        onPressed: enabled && _undo.canUndo ? _undo.undo : null,
      ),
      CommonPopupMenuItem(
        glyph: AppGlyphs.redo,
        label: l10n.editorRedo,
        onPressed: enabled && _undo.canRedo ? _undo.redo : null,
      ),
      CommonPopupMenuItem(
        glyph: AppGlyphs.textSize,
        label: l10n.editorFontSize,
        subItems: [
          for (final (size, label) in [
            (14.0, l10n.standard),
            (16.0, l10n.editorFontLarge),
            (18.0, l10n.editorFontExtraLarge),
          ])
            CommonPopupMenuItem(
              label: label,
              checked: _fontSize == size,
              onPressed: () {
                _fontSize = size;
                notifyListeners();
              },
            ),
        ],
      ),
      CommonPopupMenuItem(
        glyph: AppGlyphs.wrap,
        label: l10n.editorLineWrap,
        checked: _lineWrap,
        onPressed: () {
          _lineWrap = !_lineWrap;
          notifyListeners();
        },
      ),
    ];
  }

  @override
  void dispose() {
    _code.removeListener(notifyListeners);
    _undo.removeListener(notifyListeners);
    _find.removeListener(notifyListeners);
    _find.dispose();
    _find.findInputFocusNode.dispose();
    _find.replaceInputFocusNode.dispose();
    _code.dispose();
    _undo.dispose();
    super.dispose();
  }
}

/// The full-height editor body. Its first line clears the floating toolbar;
/// code scrolls under that toolbar just like FlClash's EditorView.
class CommonCodeEditor extends StatefulWidget {
  const CommonCodeEditor({
    super.key,
    required this.controller,
    required this.language,
    this.readOnly = false,
    this.topInset = pageToolbarHeight,
  });

  final CodeEditorController controller;
  final CodeEditorLanguage language;
  final bool readOnly;
  final double topInset;

  @override
  State<CommonCodeEditor> createState() => _CommonCodeEditorState();
}

class _CommonCodeEditorState extends State<CommonCodeEditor> {
  double _verticalOffset = 0;
  double _horizontalOffset = 0;
  ColorScheme? _colorScheme;
  Map<String, TextStyle> _editorTheme = const {};
  CodeSelectionStyle? _selectionStyle;
  GutterStyle? _gutterStyle;

  void _updateStyles(BuildContext context) {
    final scheme = context.colorScheme;
    if (_colorScheme == scheme) return;
    _colorScheme = scheme;
    final palette = scheme.brightness == Brightness.dark
        ? atomOneDarkTheme
        : atomOneLightTheme;
    _editorTheme = {
      ...palette,
      'attr': palette['name']!,
      'property': palette['name']!,
      'title.function': palette['title']!,
      'title.class': palette['title.class_']!,
      'title.class.inherited': palette['title.class_']!,
      'variable.language': palette['built_in']!,
      'root': TextStyle(
        color: scheme.onSurface,
        backgroundColor: scheme.surface,
      ),
    };
    _selectionStyle = CodeSelectionStyle(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: .3),
      cursorBubbleColor: scheme.primary,
    );
    _gutterStyle = GutterStyle(
      backgroundColor: scheme.surface,
      activeLineNumberColor: scheme.primary,
      inactiveLineNumberColor: scheme.onSurfaceVariant,
      lineNumberStyle: AppTextStyle.caption1
          .of(context)
          .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }

  @override
  Widget build(BuildContext context) {
    _updateStyles(context);
    return LayoutBuilder(
      builder: (context, constraints) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final document = widget.controller;
          final find = document._find;
          document._code.readOnly = widget.readOnly;
          final behavior = ScrollConfiguration.of(context);
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                  document.search,
              if (!widget.readOnly)
                const SingleActivator(
                  LogicalKeyboardKey.keyH,
                  control: true,
                ): () =>
                    document.search(replace: true),
            },
            child: ScrollConfiguration(
              behavior: behavior.copyWith(
                dragDevices: {...behavior.dragDevices}
                  ..remove(PointerDeviceKind.mouse),
                scrollbars: false,
              ),
              // 9.x captures the palette/read-only state and installs a focus
              // listener on mount. Keep that node with its editor lifecycle.
              child: _EditorFocus(
                key: ValueKey((widget.language, _colorScheme, widget.readOnly)),
                verticalOffset: _verticalOffset,
                horizontalOffset: _horizontalOffset,
                onScroll: (vertical, horizontal) {
                  _verticalOffset = vertical;
                  _horizontalOffset = horizontal;
                },
                builder: (focusNode, vertical, horizontal) => CodeForge(
                  controller: document._code,
                  findController: find,
                  undoController: document._undo,
                  focusNode: focusNode,
                  verticalScrollController: vertical,
                  horizontalScrollController: horizontal,
                  readOnly: widget.readOnly,
                  language: switch (widget.language) {
                    CodeEditorLanguage.lua => langLua,
                    CodeEditorLanguage.javaScript => langJavascript,
                    CodeEditorLanguage.json => langJson,
                    CodeEditorLanguage.ini => langIni,
                    CodeEditorLanguage.plainText => langPlaintext,
                  },
                  editorTheme: _editorTheme,
                  selectionStyle: _selectionStyle,
                  gutterStyle: _gutterStyle,
                  textStyle: TextStyle(
                    fontSize: document._fontSize,
                    fontFamily: 'JetBrainsMono',
                    fontFamilyFallback: const ['Twemoji', 'Microsoft YaHei UI'],
                  ),
                  tabSize: 2,
                  useSpaceAsTab: true,
                  lineWrap: document._lineWrap,
                  enableSuggestions: false,
                  enableKeyboardSuggestions: false,
                  innerPadding: EdgeInsets.only(
                    top: find.isActive ? 8 : widget.topInset,
                    right: 20,
                    bottom: 16 + context.bottomInset,
                  ),
                  finderBuilder: (context, controller) => _FindPanel(
                    controller: controller,
                    readOnly: widget.readOnly,
                    topInset: widget.topInset,
                    narrow:
                        constraints.maxWidth - _findPanelPadding.horizontal <
                        MediaQuery.textScalerOf(
                          context,
                        ).scale(_findInlineMinWidth),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EditorFocus extends StatefulWidget {
  const _EditorFocus({
    super.key,
    required this.verticalOffset,
    required this.horizontalOffset,
    required this.onScroll,
    required this.builder,
  });

  final double verticalOffset;
  final double horizontalOffset;
  final void Function(double vertical, double horizontal) onScroll;
  final Widget Function(
    FocusNode focusNode,
    ScrollController vertical,
    ScrollController horizontal,
  )
  builder;

  @override
  State<_EditorFocus> createState() => _EditorFocusState();
}

class _EditorFocusState extends State<_EditorFocus> {
  final _focus = FocusNode();
  late final _vertical = ScrollController(
    initialScrollOffset: widget.verticalOffset,
  )..addListener(_scrolled);
  late final _horizontal = ScrollController(
    initialScrollOffset: widget.horizontalOffset,
  )..addListener(_scrolled);

  void _scrolled() => widget.onScroll(
    _vertical.hasClients ? _vertical.offset : widget.verticalOffset,
    _horizontal.hasClients ? _horizontal.offset : widget.horizontalOffset,
  );

  @override
  void dispose() {
    _focus.dispose();
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(_focus, _vertical, _horizontal);
}

const _findButtonSize = TonalButtonSize.bar;
const double _findRowGap = 8;
const double _findInlineMinWidth = 440;
const _findPanelPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 8);

class _FindPanel extends StatelessWidget implements PreferredSizeWidget {
  const _FindPanel({
    required this.controller,
    required this.readOnly,
    required this.topInset,
    required this.narrow,
  });

  final FindController controller;
  final bool readOnly;
  final double topInset;
  final bool narrow;

  bool get _showReplace => controller.isReplaceMode && !readOnly;

  @override
  Size get preferredSize {
    final rows = (_showReplace ? 2 : 1) + (narrow ? 1 : 0);
    return Size(
      double.infinity,
      topInset +
          rows * _findButtonSize.button +
          (rows - 1) * _findRowGap +
          _findPanelPadding.vertical,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hasMatches = controller.matchCount > 0;
    final findInput = ElasticPress(
      child: GooPane(
        child: SearchField(
          key: const ValueKey('code-editor-find'),
          height: _findButtonSize.button,
          controller: controller.findInputController,
          focusNode: controller.findInputFocusNode,
          hintText: l10n.search,
          onSubmitted: () {
            controller.next();
            controller.findInputFocusNode.requestFocus();
          },
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (controller.findInputController.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 4),
                  child: Text(
                    hasMatches
                        ? '${controller.currentMatchIndex + 1}/${controller.matchCount}'
                        : l10n.none,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                ),
              _FindOptionToggle(
                glyph: AppGlyphs.matchCase,
                tooltip: l10n.editorMatchCase,
                selected: controller.caseSensitive,
                onPressed: controller.toggleCaseSensitive,
              ),
              const SizedBox(width: 2),
              _FindOptionToggle(
                glyph: AppGlyphs.regex,
                tooltip: l10n.editorRegex,
                selected: controller.isRegex,
                onPressed: controller.toggleRegex,
              ),
            ],
          ),
        ),
      ),
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TonalButtonGroup(
          size: _findButtonSize,
          children: [
            IconButton(
              tooltip: l10n.editorPreviousMatch,
              onPressed: hasMatches ? controller.previous : null,
              icon: const GlyphIcon(AppGlyphs.chevronUp),
            ),
            IconButton(
              tooltip: l10n.editorNextMatch,
              onPressed: hasMatches ? controller.next : null,
              icon: const GlyphIcon(AppGlyphs.chevronDown),
            ),
          ],
        ),
        if (!readOnly) ...[
          const SizedBox(width: _findRowGap),
          _FindButton(
            glyph: AppGlyphs.swap,
            tooltip: l10n.editorReplace,
            selected: _showReplace,
            onPressed: controller.toggleReplaceMode,
          ),
        ],
        const SizedBox(width: _findRowGap),
        _FindButton(
          glyph: AppGlyphs.close,
          tooltip: l10n.close,
          onPressed: () => controller.isActive = false,
        ),
      ],
    );
    final replaceInput = ElasticPress(
      child: GooPane(
        child: SearchField(
          key: const ValueKey('code-editor-replace'),
          height: _findButtonSize.button,
          glyph: AppGlyphs.swap,
          hintText: l10n.editorReplace,
          controller: controller.replaceInputController,
          focusNode: controller.replaceInputFocusNode,
          onSubmitted: () {
            if (hasMatches) controller.replace();
            controller.replaceInputFocusNode.requestFocus();
          },
        ),
      ),
    );
    final replaceActions = TonalButtonGroup(
      size: _findButtonSize,
      children: [
        FilledButton(
          onPressed: hasMatches ? controller.replace : null,
          child: Text(l10n.editorReplace),
        ),
        FilledButton(
          key: const ValueKey('code-editor-replace-all'),
          onPressed: hasMatches ? controller.replaceAll : null,
          child: Text(l10n.editorReplaceAll),
        ),
      ],
    );
    return Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => controller.isActive = false,
        ),
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              controller.isActive = false,
          const SingleActivator(LogicalKeyboardKey.enter, shift: true):
              controller.previous,
        },
        child: Container(
          key: const ValueKey('code-editor-find-panel'),
          margin: EdgeInsets.only(top: topInset),
          padding: _findPanelPadding,
          color: context.surfaceLevel.colorOf(context.colorScheme),
          child: GooSurface(
            color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (narrow) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: _findRowGap,
                    children: [
                      findInput,
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: controls,
                      ),
                      if (_showReplace)
                        Row(
                          spacing: _findRowGap,
                          children: [
                            Expanded(child: replaceInput),
                            replaceActions,
                          ],
                        ),
                    ],
                  );
                }
                return Table(
                  columnWidths: const {
                    0: FlexColumnWidth(),
                    1: IntrinsicColumnWidth(),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    TableRow(
                      children: [
                        findInput,
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: _findRowGap,
                          ),
                          child: controls,
                        ),
                      ],
                    ),
                    if (_showReplace)
                      TableRow(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: _findRowGap),
                            child: replaceInput,
                          ),
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: _findRowGap,
                              top: _findRowGap,
                            ),
                            child: Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: replaceActions,
                            ),
                          ),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _FindButton extends StatelessWidget {
  const _FindButton({
    required this.glyph,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
  });

  final Glyph glyph;
  final String tooltip;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => TonalButtonTheme(
    size: _findButtonSize,
    child: ElasticPress(
      child: IconButton(
        tooltip: tooltip,
        isSelected: selected,
        onPressed: onPressed,
        style: selected
            ? IconButton.styleFrom(
                backgroundColor: context.colorScheme.primary,
                foregroundColor: context.colorScheme.onPrimary,
              ).merge(focusRingStyle(context.colorScheme, standsOff: true))
            : null,
        icon: GlyphIcon(glyph),
      ),
    ),
  );
}

// FlClash's inline find options share the input's GooPane. They do not create
// separate tonal panes inside it.
class _FindOptionToggle extends StatelessWidget {
  const _FindOptionToggle({
    required this.glyph,
    required this.tooltip,
    required this.selected,
    required this.onPressed,
  });

  final Glyph glyph;
  final String tooltip;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return ElasticPress(
      child: IconButton(
        tooltip: tooltip,
        isSelected: selected,
        onPressed: onPressed,
        style: ElasticPress.buttonStyle
            .merge(
              IconButton.styleFrom(
                backgroundColor: selected ? colorScheme.primary : null,
                foregroundColor: selected
                    ? colorScheme.onPrimary
                    : colorScheme.onSurfaceVariant,
                fixedSize: Size.square(TonalButtonSize.compact.button),
                minimumSize: Size.square(TonalButtonSize.compact.button),
                padding: EdgeInsets.zero,
                iconSize: TonalButtonSize.compact.icon,
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            )
            .merge(focusRingStyle(colorScheme, standsOff: selected)),
        icon: AnimatedGlyph(glyph: glyph, filled: selected),
      ),
    );
  }
}
