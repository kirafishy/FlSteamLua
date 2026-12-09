# CodeForge 9.10.0

Source: https://pub.dev/packages/code_forge/versions/9.10.0

The package's `lib`, `assets`, `pubspec.yaml`, `README.md`, and MIT `LICENSE`
were copied from the official 9.10.0 archive. The original asset files are
retained for source provenance; unused icon fonts are no longer bundled by
the local package manifest.

Local patches:

- `CodeForgeController.onFocusReceived()` returns `false`, matching the
  `TextInputClient` default in the application's Flutter SDK. Implementing
  `DeltaTextInputClient` requires this explicitly on that SDK.
- `CodeForge` starts its code-caret animation only while its code focus node
  has focus, and stops it on focus loss. The focus listener is removed when
  the editor is disposed. This keeps idle editors from scheduling frames
  without placing the separate search fields and press animations under an
  editor-wide disabled `TickerMode`.
- `CodeForge.contextMenuBuilder` receives global selection-menu anchors and
  Flutter `ContextMenuButtonItem` actions for cut, copy, paste, and select all.
  The editor manages the injected menu with `ContextMenuController`, clears
  its menu position on dismissal, and removes it when the editor closes. The
  Flapp editor supplies Prism's `TextSelectionMenu` so code and ordinary text
  fields use the same localized pointer and touch menus.
- `CodeForge.presentation` is a required, non-null `CodeForgePresentation`
  adapter for popup surfaces, actions, Markdown, color selection, and semantic
  glyphs. Every editor construction must supply the host adapter; CodeForge
  provides no fallback presentation.
  Flapp supplies the adapter using Prism components and the application's
  shared editor presentation. CodeForge keeps its editing, selection, LSP,
  and text-rendering responsibilities without importing Material or Cupertino.
- LSP completions expose `CompletionItemType` and `completionItemColors`
  instead of constructed `Icon` widgets. Action and diagnostic glyphs use
  `CodeForgeGlyph`; completion glyphs use their semantic LSP type. The host
  adapter renders both through the shared glyph system. Folding indicators
  accept optional `IconData` and use painted chevrons when no icon is supplied.
- Markdown and color selection use the host presentation callbacks. The
  `markdown_widget` and `flutter_colorpicker` dependencies, the former
  `CustomIcons` implementation, font-loading calls, and unused `flutter/fonts`
  declarations have been removed. The original font files remain under
  `assets/icons`.

The package keeps its original version and license. It is excluded from the
application's first-party lint scope, while application tests and release
builds continue to compile and exercise the editor.
