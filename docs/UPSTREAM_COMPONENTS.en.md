# Upstream UI components and local adaptations

[中文](UPSTREAM_COMPONENTS.md)

This document records fixed UI source baselines, application extensions and necessary local differences for maintenance and upstream synchronization. See [UI architecture](UI_ARCHITECTURE.en.md) for package responsibilities and [upstream sources](UPSTREAMS.en.md) for other sources and licenses.

## Fixed source baselines

| Source | Revision | Purpose |
| --- | --- | --- |
| [concord-net/FlClash](https://github.com/concord-net/FlClash) | `deba70d80d2af509171f9c6465de9d14719f0399` | Desktop page and component composition reference. |
| FlClash `plugins/prism_ui` | `cae9a43572bddb9b20b9350ef7fde3f434a758c7` | Complete generic component source vendored in `packages/prism_ui`. |
| Earlier FlClash presentation adaptations | `7fd417fb9a9a277c6a9339a8ac87f907df7c25f7` | Source of some Flapp forms, records, glyphs, feedback and theme extensions; file headers retain their provenance. |

Prism and files adapted from FlClash retain their GPL-3.0 copyright and SPDX notices. The pinned baseline and individual file notices establish provenance; a historical migration checklist does not describe the current implementation.

## Application extension mapping

| Capability | Local location | Source or reason for extension |
| --- | --- | --- |
| Toolbars, search, forms and side-sheet composition | `packages/flapp_ui/lib/scaffold.dart`, `toolbar_search.dart`, `form_page.dart`, `form_row.dart`, `side_sheet.dart` | FlClash scaffold, search and form patterns with application labels, action groups and navigation interfaces. |
| Records and tables | `record.dart`, `record_table.dart` | FlClash record presentation with business providers removed, accepting game or log data. |
| Dashboard, theme preview and transition | `dashboard_card.dart`, `theme_preview.dart`, `theme_transition.dart` | FlClash dashboard, MiniScreen and theme transition adapted to desktop windows and application lifecycle. |
| Code editing and documents | `code_editor.dart`, `code_forge_presentation.dart`, `markdown.dart` | FlClash EditorView and official CodeForge; Prism has no Markdown renderer or complete editor-host presentation. |
| Fixed-surface action buttons | `action_button.dart` | Prism buttons and surfaces composed for slots that cannot accommodate elastic painting. |
| Status, images, progress and business selectors | Corresponding Flapp extensions, `lib/app/presentation` and `lib/features` | Shared controls receive business data; application services retain Steam, save and transfer operations. |

CodeForge uses the official `9.10.0` Dart implementation. Original MIT notices and resources remain in `third_party/code_forge`. See its [local patches](../third_party/code_forge/PATCHES.md) for editor-host, context-menu, focus and presentation adaptations. The FlClash fork's Rust runtime is not included.

## Local Prism differences

The following necessary differences are relative to the pinned Prism baseline. Paths are under `packages/prism_ui`:

| File or group | Difference and reason |
| --- | --- |
| `lib/app.dart` | Adds `themeTransitionBuilder` for the application's desktop lifecycle-aware transition while retaining Prism's default. |
| `lib/collapsible_section.dart` | Optional title counts and label styles for different business groups. |
| `lib/context_menu.dart`, `lib/popup.dart` | Propagate visible-item limits and update popup positioning dimensions during submenu expansion for long game menus and screen edges. |
| `lib/scroll.dart` | Reserves a stable desktop scrollbar content lane; explicit wrappers own their controller and avoid duplicate automatic bars. |
| `lib/dialog.dart`, `lib/form_sheet.dart`, `lib/side_sheet.dart` | Shared sheet scrollbar metrics; dialogs preserve content padding and reduced-motion behavior. |
| `lib/navigation_bar.dart`, `lib/sidebar.dart` | Selection surfaces, footer and reduced-motion options for desktop sidebar composition. |
| `lib/motion.dart`, `lib/page_transition.dart` | SpringCurve initial velocity and CardPageTransition for retained navigation stacks. |
| `lib/navigator.dart`, `lib/paged_sheet.dart` | Covered-page snapshots and card, fade or no-motion nested sheet routes. |
| `lib/null_status.dart` | Custom search-empty presentation and embedding empty states in existing scroll regions without another viewport. |
| `lib/text_field.dart` | Platform-specific cursor opacity animation instead of mobile behavior on desktop. |
| `lib/common_button.dart` | Clears the pressed state before a disabled button's child synchronizes, avoiding repeated notifications during build. |
| `lib/liquid_glass.dart` | Shared shader loading after the first raster frame, retaining Prism frost presentation while pending. |
| `shaders/liquid_glass.frag` | Merged GLES frost sampling loops with preserved sampling points and weights; explicit mip-0 captured backgrounds reduce compilation and repeated sampling work. |
| `lib/press_sparkle.dart` | Keeps positional uniform packing with a local acknowledgment of the new Flutter SDK deprecation. |

`liquid_glass_capture.dart` and `goo.dart` use the pinned upstream implementation. Windows semantics-ID mapping belongs to the application desktop boundary, described in [UI architecture](UI_ARCHITECTURE.en.md).

## Maintenance

The local reference checkout lives at `references/FlClash` under Git's common directory, resolved consistently for ordinary checkouts and worktrees:

```powershell
$referenceRoot = Join-Path (git rev-parse --path-format=absolute --git-common-dir).Trim() 'references/FlClash'
$prismReference = Join-Path $referenceRoot 'plugins/prism_ui'
```

When synchronizing upstream, compare the pinned revision and local differences, retain interfaces the application still needs, and preserve original licenses. Update this table and corresponding file notices when the source baseline changes. Business-page behavior remains in its relevant usage guide.
