# FlClash Upstream Components

Current reference: `concord-net/FlClash` commit
`deba70d80d2af509171f9c6465de9d14719f0399`, with shared components in
`plugins/prism_ui` at `cae9a43572bddb9b20b9350ef7fde3f434a758c7`.
Original ports below refer to FlClash commit
`7fd417fb9a9a277c6a9339a8ac87f907df7c25f7`; FlClash source paths are under
that checkout's `lib/` unless otherwise noted. Current project owners are
`packages/prism_ui/lib/`, `packages/flapp_ui/lib/`, and application feature
files under `lib/`.

The vendored Prism `common_button.dart` clears the pressed controller state when
an action becomes disabled, before updating its child `PressSurface`. This follows
Flutter's `ButtonStyleButton` lifecycle and prevents a fading press from notifying
and dirtying its parent during that parent's rebuild.

Quick start and core initialization reuse `views/tools.dart` grouped rows and
`views/resources.dart` batch/per-item actions. The upstream has no Steam setup
wizard, so four business steps compose `CommonScaffold`,
`DecorationListItem`, `CommonScrollBar` and `TonalButton`. Language comes first;
previous/next actions remain in the app bar, with the existing brand and
four distinct setup illustrations. `QuickStartIllustration` composes the local
`MiniScreen`/`MiniSplitScreen`, `ShapeBadge`, `AppShape` and shared glyphs as an
appearance canvas, cloud-to-library download, component tiles and source cards.
Its 900 ms staggered entrance follows upstream `ui/null_status.dart` and reuses
`FadeScaleEnterTransition`/`FadeSlideEnterTransition` from `ui/fade_box.dart`.
After entry, the requested gentle drift continues inside the fixed art canvas;
reduced motion renders the final pose directly. The labeled progress lines stay at the bottom;
completed steps use Prism's press interaction, following the step navigation
pattern in FlClash `lib/widgets/record_table.dart`, to return to that step.
Step changes use `PageTransitionSwitcher` with `SharedXContentTransition`, a
page-local adapter of the shared horizontal slide and fade. It omits the opaque
route backdrop so returning to a previous step does not blank the page. Forward
and reverse transitions retain overlapping content and reduced-motion support. Content rows use natural
height. `KernelSetupPanel` is shared by the guide and the initialization side
sheet, with `SelectionCheck` and `CommonCircleLoading` driven by installation
state. The sheet uses `showModalSideSheet` and `SideSheetScaffold` from
`ui/side_sheet.dart`, following upstream `ui/sheet.dart`. Kernel and cloud
caption statuses open it in every state and keep their hover status details;
management links close the sheet and use the owning
page navigator. Existing kernel entries continue to open `KernelSettingsPage`.

The retained shell pages keep an opaque `SurfaceLevel.page` background outside
their animated content, with a per-page clip. Horizontal entry offsets cannot
expose the sidebar backdrop or paint into an adjacent retained page.

CloudRedirect settings follow `KernelSettingsPage`'s overview, management,
installation/runtime and maintenance grouping, with separate synchronization
and family setting groups. Explanations reuse `CommonTooltip` info targets from
`SteamStoreIntegrationPage`; tap and hover reveal the details without expanding
rows. The redirection row and synchronization group are present during loading,
using the shared switch dimensions and `SkeletonPill` for the pending control.
Long explanations wrap within a 360-pixel tooltip. Both kernel and plugin pages
also reuse `CommonScaffold.actionGroups` from the cloud-save browser for common
toolbar shortcuts, retaining their original body actions and callbacks.

Family-sharing loading follows `views/access.dart` at the pinned source:
`Center(child: CommonCircleLoading.page())` releases the page constraints so the
indicator uses the shared page loading illustration's natural size. Lua and
family-sharing switches keep the shared
`CommonSwitch`; their pages hold the requested value during a save and restore
the confirmed value on failure. Family-sharing changes are written in order
because the kernel stores the enabled flag and AppID list as one configuration.
Cloud plugin actions reuse the service's completed refresh before rereading the
page details.

Cloud storage management follows `views/profiles/profiles.dart`: clicking a row
selects the synchronization target, while `ContextMenuRegion` and the shared
popup menu expose editing and connection tests. Existing grouped
`DecorationListItem` rows retain their selected surface. Target switching uses
`AppDialogs.confirm`, adapted from upstream `common/dialog.dart`. Storage forms
only edit configuration; explicit read/write tests act on saved profiles.

`CommonScaffold` and `SideSheetScaffold` both reuse the migrated
`FloatingHeader` from upstream `ui/sheet_header.dart` for their toolbar scrim.
Side sheets compose the existing `FadeEdge` at the bottom of the body; scrolling
lists keep toolbar and bottom clearance in their content padding so rows pass
through the fades. Sheets with fixed footer actions set `fadeBottom: false`
and apply the same bottom fade only to their scrolling region. Image previews
keep their canvas and thumbnail controls outside this list treatment.

Shared images follow FlClash `widgets/icon.dart`'s provider reuse and bounded
decoding pattern. `AppImage` uses Flutter `FileImage` for cached covers and
`ResizeImage` for layout/DPR-based decode sizes in 32-pixel steps. A thin cover
adapter preserves the source aspect ratio because upstream's icon fit policy
does not cover cropped game artwork; full-size preview decoding remains explicit.
Application visibility follows FlClash `manager/app_manager.dart`'s
`AppStateManager`, treating inactive desktop windows as visible. On Windows,
the local `window_manager` adapter owns visibility through native show/hide and
minimize/restore events: a minimized view can still report Flutter `inactive`.
Once the desktop adapter is active, engine lifecycle events do not overwrite
its visibility state. Theme snapshots use the application's delayed
background-idle signal, preserving resources during brief hides. After 15
seconds hidden they release without requiring a background paint and rebuild
on the next foreground frame. Glass capture resources follow Prism UI's host
and pane disposal lifecycle.

## Current component ownership

The former `lib/ui` directory is removed. Generic capabilities use Prism
directly; Flapp contains application presentation extensions and missing
capabilities. These are current package-relative paths, not a list of files
copied from the former directory.

- Prism UI owns generic motion, controls, layout and theme components, including
  `packages/prism_ui/lib/activate_box.dart`, `animated_entries.dart`,
  `animated_visibility.dart`, `button.dart`, `caret_popup.dart`, `chip.dart`,
  `disabled_mask.dart`, `effect.dart`, `foot_bar.dart`, `form_sheet.dart`,
  `keyed_animated_list.dart`, `line_chart.dart`, `list_row.dart`, `loading.dart`,
  `measure.dart`, `pop_scope.dart`, `scroll.dart`, `scroll_behavior.dart`,
  `selection_mark.dart`, `sortable.dart`, `table_layout.dart`, `text.dart`,
  `theme.dart`, and `sheet_header.dart`.
- Flapp UI owns application extensions and adapters, including
  `packages/flapp_ui/lib/form_page.dart`, `form_row.dart`, `list_item.dart`,
  `record.dart`, `record_table.dart`, `scaffold.dart`, `side_sheet.dart`,
  `sidebar.dart`, `toolbar_search.dart`, and `theme_preview.dart`.
  Its `ShapeBadge` exposes four named silhouettes: the twelve-sided cookie
  comes from Prism; the cookie, flower and puffy variants use Flapp's
  `material_new_shapes` dependency because Prism does not provide them.
- Application-only presentation and business adapters remain in
  `lib/app/presentation/` and `lib/features/`. Existing Prism capabilities are
  imported directly by these callers; they do not pass through Flapp wrappers.

## Integrated

- `CommonScaffold` toolbar actions use `TonalButtonGroup`.
  Scrollable page bodies keep a full-page viewport beneath its gradient header;
  the initial content inset belongs in list padding or slivers.
- `CommonDialogAction` keeps alert actions inside the shared FlClash dialog
  styling instead of rebuilding Material buttons in business pages.
- `FadeEdge` masks scrolling content at fixed header and footer boundaries.
- `AppImage` centralizes network/file image caching, placeholders and full-size
  preview sheets.
- `FormPage` uses `FloatingHeader` and `CommonCircleLoading`.
- `NullStatusSwitcher` uses `CommonCircleLoading.page`.
- `CollapsibleSection` keeps FlClash's `SizeTransition` below the fixed header,
  so height, clipping and entry motion follow the same controller. Its box
  adapter retains all entries during folding; the inner `AnimatedSize` handles
  asynchronous content changes without delaying the fold.
- `NullStatus` uses `scrollable: false` when embedded in a list or sliver. Its
  content then grows within the page's scroll view; minimum-height constraints
  preserve empty-state spacing without adding a nested viewport.
- `FormRowTextField` explicitly suppresses input and parent-row focus outlines.
- `ThemePreview` uses the shared `SelectionCheck`.
- `FormRow` labels use `TooltipLabel`.
- `FlappMarkdown` renders the `markdown` package's GitHub-flavored syntax tree
  through Prism typography, selection, checkboxes and surfaces. Release notes,
  development guides and CodeForge documentation share this renderer, including
  headings, emphasis, lists, tables, links, images and fenced source blocks.
  Link launching and image URI policies remain with the document owner. The
  fixed Prism reference has no Markdown renderer, so this capability belongs
  to Flapp. CodeForge receives its surfaces, actions, semantic glyphs, Markdown
  and alpha-capable color picker through `FlappCodeForgePresentation`.

## Shared component update

The current Prism UI reference supplies `ListRow`'s render layout for grouped
rows. Long trailing values share the available width with the title instead of
consuming its space; the title may contain a `LayoutBuilder`, while trailing
content is measured by its intrinsic width. Directionality places the slots in
RTL order, and dry layout and baseline measurements follow the actual row
layout. `DecorationListItem` keeps FlSteamLua's `CommonCard`, selection,
disabled mask, focus-ring option and separators around this layout. The adapter
also retains the application's desktop row metrics and Prism button themes.

`ListHeader` accepts a caption below its title, section-sized actions and an
`atTop` option. Its actions center against the title and caption together, and
the spacing accounts for their height. `generateSection` forwards those
options while keeping the existing `trailing` and footer parameters. Actions
use the application's existing `List<Widget>` interface and tonal controls in
place of Prism UI's `IconButtonData` model. The shared color extension adds
`onSuccess` and `onWarning`, and `AppTextStyle.emphasis` gives an inline span
the emphasized weight while inheriting its surrounding size and color.

Menus build region actions only when opened. Items can show a secondary detail
after their label or keep the menu open while independent choices toggle;
covered menu levels release focus. The existing `leading` widget and nine-row
library menu cap remain available. Sized segmented controls use each label's
width, or equal shares when stretched, with RTL placement and reduced-motion
transitions. The search field keeps its clear action and submission callbacks
while using the shared toolbar height and limiting entered queries to 256
characters. Switches use gesture feedback without a Material ink layer, and
scrollbar hints use the upstream pill and tabular-number styling while keeping
the local desktop content lane.

`SheetCoverSnapshot` connects the sheet-cover animation to `SnapshotWidget`
in shared page transitions. A page beneath a moving sheet can draw from a
snapshot when glass is disabled; with glass enabled it remains live so panes
continue sampling the backdrop. The controller returns to live drawing when
the sheet settles. This consumes the shared cover tracking instead of leaving
it as an unused route API, and retains FlSteamLua's horizontal page transition
and drag-back behavior. Paged forms keep the application's nested navigator,
result passing and dismissal callbacks.

`CommonCircleLoading` uses Prism UI's solid arc at ordinary control sizes. Its
page constructor uses the shared relay of shapes, sized from the empty-state
illustration, and `ActivityPresence` passes the switcher's exit animation into
those shapes. `LoadingBar` grows below the toolbar and retracts without changing
the body's layout. `NullStatusSwitcher` shows an arriving page's first loading
state for at least 400 ms, waits for route motion to settle before revealing
content, and uses the upstream surface veil for that reveal. Later refreshes
continue to follow the caller's `isLoading` state. Custom loading content,
Steam/Lua illustrations, search status, labels and actions stay in the existing
business adapters.

## Game library table

The library's table view composes the existing `RecordTableFrame`,
`RecordTableRow`, `RecordCellText` and `TableColumn`, adapted from FlClash
`lib/widgets/record_table.dart` and `lib/ui/table_layout.dart`. The current
record presentation is in `packages/flapp_ui/lib/record_table.dart`; generic
column layout is in `packages/prism_ui/lib/table_layout.dart`. It follows the
application logs page's fixed header and `ListView.builder` pattern so only
visible game rows are built. Selection uses Prism's checkbox; game actions and
context menus retain the library's existing handlers. At the shared table's
compact breakpoint, the existing game list rows also show the table's Lua
status/path or Steam playtime.

## Not Ported

- Business widgets under FlClash `lib/widgets` remain business-specific.
- Snap and standalone sheet routing remain outside this project's current
  navigator and shell ownership. Paged forms adapt the shared routing to the
  existing form-sheet navigator.
- `navigation_dock.dart` and `sidebar.dart` remain represented by the
  existing FlSteamLua shell and its already-adapted elastic interaction code.
- `qr_code.dart` is deferred because it adds a rendering dependency without a
  current product surface.
- `super_reorderable_list.dart` is deferred because it depends on
  `super_sliver_list`, which this project does not use.
# Lua directory ordering

`LuaDirectoriesPage` adapts `ReorderableProfilesSheet` from FlClash
`7fd417fb9a9a277c6a9339a8ac87f907df7c25f7`, using `DecorationListItem`,
Prism's `ItemPositionProvider` and `SortHandle` from
`packages/prism_ui/lib/sortable.dart`, Flutter's
`ReorderableDelayedDragStartListener`, and `commonProxyDecorator` from
`packages/prism_ui/lib/effect.dart`. The upstream source for the handle is
FlClash `lib/ui/sortable.dart`; this project has no separate
`lib/ui/sort_handle.dart`. Keyboard lift and arrow-key ordering remain part of
Prism's shared sortable control.
The page shows the fixed directory first and editable custom paths below it.
Sorting opens `showModalSideSheet` with `SideSheetScaffold`, a close action and
a save action; cancelling leaves the page and stored order untouched. The first
custom path is the default write target; without custom paths, the fixed
directory is used. Add/remove transitions use the existing `AnimatedEntries`.

## Patch executable selection and file management

Patch installation adapts FlClash `features/form/selection_sheet.dart` and
`ui/list.dart` through the existing `SideSheetScaffold`, `DecorationListItem`,
and `CommonCheckBox`. Only executable files are individually selectable in
the installation preview; other file types use operation-count summaries.
The installed-file sheet reuses app-bar search, `CommonScrollBar`, lazy list
rows, `TonalButtonGroup`, and `AppDialogs` for restore/reapply confirmation.
File states and deployment choices are business data adapters; no new shared
visual component or independent modal styling was introduced.

## LAN optional files

The LAN transfer file picker adapts FlClash `features/form/selection_sheet.dart`
and `ui/list.dart` at the reference commit. It composes the existing
`SideSheetScaffold`, app-bar search, `CommonScrollBar`, `ItemPositionProvider`,
and `ListItem.toggle`. The business adapter stores a set of selected file IDs;
Flutter's `ListView.builder` keeps only visible rows mounted when a game has
thousands of optional files. A separate shared visual component was not needed.

## Sidebar animation and page retention

The shell now follows FlClash `pages/home.dart` (`PageView` plus retained nested
navigators) and the original `ui/keep_scope.dart`. It no longer substitutes an
Offstage stack that lays out every visited page during sidebar resizing.
`_PageSizeHold` adapts `ui/keyboard_inset_hold.dart`'s inactive-page hold to desktop
window size changes. Application theme construction uses the input-keyed cache
from `manager/theme_manager.dart`; `main.dart` supplies the resolved theme to
`PrismApp` and retains the shared theme transition.

## Storage overview and row alignment

`DataManagementPage` retains `CommonCard`, `generateSection` and
`DecorationListItem`. Its storage painter fills the card's available content
width. Each row reserves the same `kMinInteractiveDimension` action slot, as in
FlClash `ui/sortable.dart`'s `DetailButton`, so numeric values align even when a
directory has no management menu. No additional presentation component is needed.

## Loading and failure layout (2026-11-06)

Page operations use the existing `CommonScaffold.isLoading` overlay and
`CommonProgressBar`, following FlClash's separate body/header presentation.
The Lua/JS editors, preferences, achievements, account manager, ticket/Goldberg
tools, extraction and library pages no longer insert temporary
progress rows into their content. Task cards retain their measured progress.

`generateSection` continues to receive rows only, as upstream `ui/list.dart`
expects. Update, Steam-path and background-task failures sit outside those row
groups with 12 logical pixels of separation. Passive error cards use
`CommonCard.inert` from upstream `ui/card.dart` so messages retain readable colors.
Kernel repository metadata has a stable row, and warnings follow the existing
sections rather than being inserted before the controls during a refresh.

## Quick start (2026-11-06)

The first-run guide uses a dedicated responsive introduction layout authorized
for this flow: a short introduction beside the configuration on wide windows,
one column on compact windows, and a fixed navigation footer. Step changes use
opacity/translation only and respect reduced motion. Language is the first
configuration control. `ThemeColorSwatches` is shared with the full theme page;
theme modes and sidebar styles use the existing segmented control.

Configuration links retain the existing Steam files, Lua directories, kernel,
content source and network pages. The initial route owns a nested Navigator
under the desktop caption so opening configuration keeps the guide and window
controls alive. Skip and finish persist one dismissal flag; Settings opens the
same guide as a normal secondary route. No configuration operation is treated
as proof that a game or core is running.

## LAN transfer activity card

`TransferPauseButton` follows FlClash's
`views/dashboard/widgets/current_outbound.dart` play/pause tween and reuses
`DashboardIconButton` through its icon slot. Its tween is keyed by the control,
so progress updates preserve the animation state and only a new pause/resume
target starts motion. The receiver's Steam-exit prompt and the sender's completed
handoff message use the existing `CommonNotice`, with no separate visual layer.

`TransferHero` reuses FlClash's `ui/line_chart.dart` and dashboard
`views/dashboard/widgets/traffic.dart` sampling pattern, with `CommonCard`,
`DashboardIconButton`, `AppGlyphs`, theme surfaces and `CommonProgressBar`.
FlClash has no combined bar-and-line chart; the shared `LineChart` accepts an
optional bar series while retaining its original line renderer. The card plots
the native network and disk samples on one scale. `CommonProgressBar` accepts an
optional theme color so network and installation use their matching series.
The media/metrics arrangement adapts the requested Steam card layout; its
transfer/installation values and actions remain business data adapters.


## Cloud browser, storage profiles and backups (2026-11-05)

Cloud pages compose the existing CommonScaffold, DecorationListItem,
AnimatedEntries, SegmentedControl, NullStatus and SideSheetScaffold. Storage
editing follows FlClash `views/profiles/edit.dart` through local FormPage/FormRow;
advanced settings reuse CollapsibleSection. Storage sorting adapts FlClash
`ReorderableProfilesSheet` and the migrated Lua directory sorting sheet, retaining
SortHandle and commonProxyDecorator. Draft close confirmation uses CommonPopScope.

FlClash has no save-repository, backup-identity or Steam-stop business workflow.
CloudFilesSheet, CloudBackupsSheet and confirmCloudOperation are small data/action
adapters over shared side-sheet and row components. They add no independent
surfaces, animations, controls or modal implementations. One operation sheet
contains account, destination, backup and Steam-stop information. No rendered
visual parity is claimed; this round used interaction tests and a release build.


The cloud overview's storage status row provides a shared GlyphIcon leading slot
and includes the last inventory-check time. Plugin management belongs in the
app bar. `CommonScaffold.actionGroups` composes the existing `TonalButtonGroup`
with the eight-pixel separation used by FlClash `pages/editor.dart`; the cloud
browser separates management, account/backup and plugin/refresh actions. Search
remains in the final group and retains the shared toolbar search animation.
Save rows reuse the library's cached `GameCoverImage` in a rounded 72-by-48 slot.
Account filtering uses DashboardIconButton.selected in the toolbar and the
existing account side sheet; it no longer renders an ungrouped rectangular row
between the location segments and the animated game list.

Cloud account filtering reuses SteamAvatar and LibraryService.avatarPath from
the existing sidebar/account manager. DashboardIconButton accepts an optional
icon widget and size while retaining its original button surface and animation.
Avatar paths are resolved when the account list changes, not on each filter or
page rebuild; all-account mode keeps the shared account glyph.


## Steam client versions (2026-11-06)

The tool index adds a maintenance row; SteamVersionsPage reuses CommonScaffold,
AnimatedEntries, DecorationListItem, SegmentedControl, MetaChip and NullStatus.
History and Wayback settings use showFormSheet/FormPage/FormRow; package details,
backups and install confirmation use the shared side-sheet frame. This adapts
FlClash `views/profiles/profiles.dart` browsing and `views/profiles/edit.dart` form
patterns; no new presentation layer was copied or independently recreated.

The version browser now places its header and list in a single CustomScrollView.
The existing NullStatus uses scrollable:false inside SliverFillRemaining instead
of a fixed-height nested viewport. Historical rows exist on the initial offline
load, while details fetch only the selected manifest. Steam update switches were
removed from both this page and installation confirmation; the settings page
continues to own them.

Version actions use `DecorationListItem.enabled` to compose the existing
`DisabledMask` inside the shared card's rounded clipping. Read-only rows retain
their normal appearance, while unavailable actions are dimmed without changing
their layout. Operation results use shared feedback instead of inline cards.
Interrupted Steam downloads opt into task retry; the task panel reuses the
compact `TonalButton` and resumes the original download task.


## Author support (2026-11-06)

About links adapt FlClash `views/about.dart` through existing ListItem and
generateSection. Dashboard and library reuse DashboardIconButton. The support
and feedback workflows use showModalSideSheet/SideSheetScaffold, TonalButton
and SegmentedControl. FlClash has no bundled payment-code business workflow,
so support_sheet.dart only adapts the supplied local images and QQ group number;
it adds no independent presentation layer. The coffee glyph extends the shared
AppGlyphs system using its existing path primitives.

## Title menus and key subscriptions (2026-11-07)

`CommonScaffold.titleMenuItems` is restored from FlClash
`ui/scaffold.dart::_buildTitle`, including its title-side chevron and popup
placement. The library uses it for the Lua/Steam scope switch instead of a
toolbar selector. Content-source cards retain `ContextMenuRegion` as their only
per-item menu and use shared `DashboardIconButton` toolbar actions.

Key subscriptions add a user-authored JavaScript resolver following the existing
QuickJS manifest runner contract. Updates invoke `async function download(ctx)`
before downloading key files. The built-in SteamToolbox source supplies an
editable script for its changing addresses; URL parsing lives in that script,
not in Dart. Existing persisted SteamToolbox profiles are upgraded in place.

The desktop caption retains FlClash's drag region and window controls.
`WindowHeader.leading` hosts two shared glyphs for the kernel and cloud plugin;
the application adapter reads local status asynchronously and listens for service
changes. Each glyph independently uses red for missing, yellow for disabled or
unavailable, and green for enabled. Details appear only in separate tooltips.

## Steam compatibility

Steam compatibility management uses one grouped-row entry and page through
`CommonScaffold`, `generateSection` and `DecorationListItem`. Data-source editing
uses the existing `showFormSheet` / `FormPage` / `FormRow` composition from the
FlClash profile-edit pattern. Download previews, results and local generation
retain the shared side-sheet framework; source editing commits only on Save.

## Game patches and offline patching

V38 installation configuration uses `SideSheetScaffold`, `SideSheetHeaderButton`,
`FormRowSelect`, and `FormRowTextField`. The patch-specific adapter discovers
`configs.user.ini` and `configs.app.ini` from the installed file inventory and
groups their existing INI fields. Its header can write the current Steam account,
while installation confirmation uses `CommonCheckBox` to opt into the same action.
These operations use the managed patch transaction and snapshots; FlClash does
not provide a V38 file model or patch transaction adapter.

Installed online patches expose the same configuration side sheet when their
managed file list contains `OnlineFix.ini`, including nested paths. The OnlineFix
adapter groups the INI's existing fields and uses the same configuration snapshots
and transactions as V38. Both sheets compose `FormRowTextField` and
`CommonPopupBox` / `CommonPopupMenu` for editable language codes with common
presets. OnlineFix has a separate language override switch. Turning it off comments
`Main.Language` while preserving the selected language; turning it on activates
that value again. Unchanged fields and comments are
preserved, and closing the sheet does not save drafts.
OnlineFix and V38 fields containing `true` or `false` use `FormRow` /
`CommonSwitch`. V38 also recognizes the `0`/`1` flags for DLC unlocking, Steam
Input, cloud saves, and cloud directory creation from the Goldberg adapter.
Other numeric values and text remain editable fields. Switching updates only the
draft until Save and preserves the original boolean encoding through the same
INI-preserving transaction.
Both headers have a language button before Save that toggles localized labels
for known fields and sections using the app locale. It reuses
`SideSheetHeaderButton`'s selected state; unmapped names remain verbatim, and only
display labels change.

`GamePatchesPage` combines acquisition and local management in one resource
browser. It follows FlClash `views/resources.dart` and
`views/profiles/profiles.dart` through the existing `CommonScaffold`, app-bar
search, `SegmentedControl`, `DecorationListItem`, `ItemPositionProvider`,
`CommonScrollBar` and `NullStatus` components. `KeyedAnimatedList` closes gaps
when local inventory records are removed. Catalogue/OnlineFix selection and
related tools use shared toolbar popup components; OnlineFix keeps its existing
content cards, side-sheet details and `PageProgressCapsule` pagination. The
Tools entry retains the grouped `views/tools.dart` pattern.

Package options use `showFormSheet`, `FormPage` and `FormRow`, following
`views/profiles/edit.dart`. `patch_operation_sheet.dart` supplies patch-specific
target, Build, mapping and file-change data to `showModalSideSheet` and
`SideSheetScaffold`. Install and uninstall use the same shared frame for their
different change lists. Package details, game binding and Spacewar setup
also compose the existing side-sheet and row components.
FlClash does not have a game-patch transaction or layered-restoration workflow;
these adapters provide business data and actions without adding another modal
or presentation layer.

`OfflinePatchPage` replaces the standalone Goldberg deployment page. It adapts
the grouped operations from FlClash `views/tools.dart` and shared form rows for
the deployment state. Available game/account/language values fill the basic
form automatically. `CommonScaffold` owns the toolbar, and `NullStatus` offers
installation when Goldberg is absent. Independent Goldberg and Steamless
release histories use `showModalSideSheet`, `SideSheetScaffold`, shared rows,
and `ReleaseNotes`, following the kernel package selector. Steamless is an
explicit optional operation; task output uses the existing task panel.
FlClash has no game deployment or backup model, so Dart business services handle
DLL/loader installation, configuration generation, and adjacent `.bak` recovery
while the page retains the shared presentation.

`GoldbergGameSettingsPage` is the full-page editor for installed game files. It
follows FlClash `pages/editor.dart` (`EditorPage`/`EditorView`) and
`features/form/map_edit_view.dart` / `list_editor_page.dart`, reusing
`CommonScaffold`, app-bar search, `CommonCodeEditor`, `SegmentedControl`, grouped
rows, and shared entry forms. Wide-window categories use `SidebarNavigationList`,
extracted from the main shell's sidebar presentation: the same gray selected
surface, primary-colored short indicator, hover/focus response, animated glyphs,
and 320 ms indicator movement. Categories describe game features rather than
files. Disabled categories retain gray labels and explanatory tooltips; they do
not accept selection or keyboard activation. Narrow windows use a horizontal
category strip with the same full-round `CommonCard` buttons, selected fill,
padding and spacing as the log page filters. The shared document
selector displays a business name; menu subtitles retain the underlying path.
Save and Cancel stay in the app bar. The host can embed this editor directly in
the offline page's route and supply toolbar actions and a back callback. Actions
that replace the editor share its dirty-draft confirmation. Installed metadata
supplies the actual configuration locations; an app-bar popup selects between
their parent profiles when there is more than one. Each edits its own
`steam_settings` files. Leaving or changing location asks before discarding a
dirty draft. The business name remains a separate `Text` beside the popup arrow,
outside the popup's source-opacity subtree. Each vertical pane uses its own
`CommonScrollBar` around `FadeEdge(side: both, extent: 16)`, with 16-pixel
vertical padding inside the scroll view; the fixed editor controls stay outside
the fade.
Document and visual/raw mode changes use the existing `FadeThroughBox` body
transition, while the fixed editor controls retain their position.

While game configuration is being generated, this editor reuses the local
`FileDropOverlay` surface with `CommonCircleLoading` and localized status and
exit text. Closing the progress sheet leaves this page mask visible; leaving
the editor or its active shell tab cancels generation before results are staged.

The small `InfoTooltip` control is extracted from CloudRedirect's `_info`
presentation. The document selector and known INI fields expose their localized
explanations through this shared hover/tap control. A separate format-and-editing
action opens the shared side-sheet frame with file syntax and examples on demand.
The help model derives descriptions from the package examples and README; viewing
help or example text does not modify the draft.

The upstream map/list pages use Riverpod and do not provide Goldberg's JSON/TXT
codecs. `CommonJsonEditor` in `packages/flapp_ui/lib/json_editor.dart` is a
controlled tree adapter over Flapp's `CollapsibleSection` and `FormRow`,
Prism's `Switch` and `showFormSheet`; it edits nested objects, arrays, strings,
numbers, booleans, and null values through typed controls. The
feature-level `GoldbergTextEditor` in `lib/features/patching/goldberg_text_editor.dart`
uses the same list and form components for leaderboard fields, clan fields,
key/value mappings, and plain lines. Its codecs preserve comments and untouched
entries. INI editing uses the package-derived field schema and a small entry form
for dynamic DLC, path, cloud directory, or custom keys. The page owns scrolling,
the shared draft, validation, and persistence rather than introducing a second
presentation system.
Standalone add actions and setting rows use `generateGroup` to provide the
shared first/last corner positions. JSON container actions form separate
groups, contiguous scalar rows form complete groups, and nested containers keep
their headers outside those groups with the whole container indented. These
compositions retain the shared component defaults.

Visual and raw modes edit the same document draft. Local Steam accounts,
the current game's AppID, the deployment defaults, and the game's Steam
manifest language have explicit shortcuts; none writes to disk before Save.
Language shortcuts appear only in the same `FormRowSelect` menu, with the
source label and the actual language code as its subtitle.
Package examples supply field metadata and defaults separately from file content.
Saving writes only dirty files at the selected location and does not copy the
example directory or synchronize other locations.
The installed game's build selects the single-player preset restrictions.
Disabled field help remains readable, and the same capability model checks raw
and dynamic entry changes at Save. These are FlSteamLua mode restrictions rather
than a general claim about networking support in upstream regular binaries.

## Cloud storage and maintenance

CloudRedirect plugin failures and repository validation use the shared
`showAppError` / `StatusManager` feedback queue, adapted from FlClash
`manager/status_manager.dart`. Error details open through `AppDialogs`; the
plugin page and its repository form do not retain inline error banners.

Cloud save, 760, local cleanup and migration pages compose the existing
FlClash `views/resources.dart` and `views/profiles/profiles.dart` resource-browser
patterns through `CommonScaffold`, app-bar search, title menus,
`SegmentedControl`, `DecorationListItem`, `CommonScrollBar` and `NullStatus`.
Repository and provider configuration reuse `showFormSheet`, `FormPage` and
`FormRow`, following the profile-edit form. Google Drive's provider-only upload
buffer adapts the slider composition in `views/theme.dart` using the shared
`SliderDefaultsM3` port from `ui/theme.dart`; family settings directly reuse
`generateSection` and `FormRowSwitch` on the plugin page. File details, cleanup previews,
diagnostics and confirmations use `showModalSideSheet` and `SideSheetScaffold`.
The plugin's local-cache reset adds one `DecorationListItem` with a shared
`TonalButton`; its exact-directory preview uses the same confirmation side sheet
and task feedback. Its deletion scope follows the pinned CloudRedirect
`SettingsPage.xaml.cs` reset handler rather than introducing another settings UI.
Cloud-specific code supplies storage identities, file lists, task results and
actions to these shared components. SteamTools contamination repair uses the
original CloudRedirect scan/search/clean workflow with game groups. Covers reuse
`NetworkCoverImage`; expandable file rows use `DecorationListItem` and
`AnimatedEntries`, keeping the shared row surface and unfold motion. The page
does not expose a whole-game delete mode. FlClash has no Steam 760, contamination repair
or cloud-storage migration business model, so these adapters add those operations
without a separate presentation layer.

The 760 inventory also adapts this expandable game-group composition from
CloudRedirect's pinned `CleanupPage.xaml.cs`: a cover/name/count summary and
collapsed file rows. It uses the same shared row, cover and unfolding components,
with `CommonCheckBox` for group/file selection. `DashboardIconButton` owns the
app-bar select-all action, and the shared two-line title displays selection
counts. Files outside `st/<AppID>/` remain in a separate expandable group.
The account row aligns its identifier and last-refresh timestamp in left/right
columns. The quota section reuses `StorageUsageBar`, extracted unchanged from the
data-management page's capacity-bar painter, for used and remaining capacity.

The independent cloud statistics page follows `AchievementsPage`'s game browser
and achievement/statistic detail segments. The library's existing `GameCard`
and cover renderer live in `features/library/game_card.dart` and are reused by
both library and cloud statistics. Statistics add only read-only cloud data,
account grouping and filters; `CommonScaffold`, `CommonScrollBar`, `NullStatus`,
`SegmentedControl` and `DecorationListItem` retain their shared presentation.
The cloud-save app bar owns its direct entry; migration remains in the
maintenance menu.

The dedicated migration page adapts CloudRedirect's pinned
`ui/Pages/MigrationPage.xaml` source/target, game inventory, progress and result
phases. Source and destination use standalone `CommonCard` selectors that open
`showModalSideSheet` with `SideSheetScaffold` and grouped `DecorationListItem`
options. The current selection uses `SelectionCheck`; the opposite endpoint is
disabled. Cards stay in the page when the selector opens. Games reuse
`GameCoverImage`, `CommonCard`, `ListItem` and
`CommonCheckBox`. Selection reuses the Lua library's toolbar composition: a
selection-count title, select-all/clear actions and a separate themed check in
`CommonScaffold.trailingAction`. `CommonProgressBar`, task notifications and `TonalButton`
provide progress and actions. The exact file/overwrite preview uses
`SideSheetScaffold`. These are business adapters over existing components;
the page has no settings-form rows or multi-tool mode menu.

Application, kernel, and cloud-plugin updates share `UpdateReleaseSheet`, a
business adapter over `SideSheetScaffold`, `SideSheetHeaderButton`,
`CommonScrollBar`, `MetaChip`/`TonalChip`, and `ReleaseNotes`. The adapter adds
installed/latest version information and a download action to the existing
release-note presentation; FlClash has no model for these three install targets.
Callers own version checks and installation tasks, including reinstalling a
current kernel or plugin, without copying the shared side-sheet presentation.

Kernel backup management keeps `SideSheetScaffold` and uses its shared header
buttons with `CommonPopupBox` for retention choices. `AnimatedEntries` owns the
grouped rows and removal transitions, `MetaChip` marks protected recovery
snapshots, and `AppDialogs` confirms pruning or deletion. Retention and recovery
rules stay in `KernelService`.

Operation recovery uses the same grouped tool rows and side-sheet framework.
The data-management toolbar opens a grouped recovery index; domain histories
compose `SideSheetScaffold`, `DecorationListItem`, `CommonScrollBar`, and
`NullStatus`. File recovery and kernel recovery show explicit destinations and
affected paths before the shared confirmation flow. Cloud recovery reuses
`confirmCloudOperation` and the existing task/mutation runner. These adapters
add filesystem and remote-storage recovery rules without a separate visual layer.

Achievement editing keeps `CommonScaffold` title menus for online/offline modes,
`DashboardIconButton` account selection, grouped `DecorationListItem` rows and
`FormPage`/`FormRow` time editing. `AchievementIcon` connects visible rows to the
existing `CoverCache` and `AppImage`; it does not preload the achievement catalogue.
The desktop Steam indicator shares the caption's existing status-button layout.
`SteamLogo` renders the supplied single-path SVG through `GlyphPath`, since the
upstream glyph set does not contain this exact Steam artwork.

Shortcut icon repair and custom Steam status extend the existing `ToolsView`
grouped-row pattern. The icon scanner uses `CommonScaffold` toolbar actions,
`NullStatusSwitcher`, `DecorationListItem` and shared selection controls; repair
work runs through `TaskCenter`. Custom status uses `showFormSheet`, `FormPage`
and inline `FormRow` fields. Connection, broadcasting and draft persistence are
separate user actions; closing the form leaves an active status running until
it is stopped or the application exits.

Content-source authorization composes `showFormSheet`, `FormPage`, `FormRow`,
`DecorationListItem`, `NullStatus` and shared feedback. Source scripts supply
verification links and messages through one authorization interface. The QR
view comes from FlClash `lib/ui/qr_code.dart` at
`7fd417fb9a9a277c6a9339a8ac87f907df7c25f7`, with the constructor adapted to
QR 3.x for the app's Dart SDK. The adapter is needed because FlClash has no
content-source authorization protocol.

Browser-based content-source authorization uses the same `FormPage`, status
row and shared feedback as code-based authorization. It adapts the cloud OAuth
form's browser launch, waiting and cancellation lifecycle. A script supplies
the authorization link and callback protocol; the shared form renders the
matching interaction without a source-specific page.

API-key content sources use this same authorization form with the shared
`FormRowSecretTextField` and a link to the source website. The source script
owns key validation and expiry handling.

Shared Steam account selection in `features/library/steam_account_picker.dart`
adapts FlClash `features/form/selection_sheet.dart` using `SideSheetScaffold`,
`DecorationListItem`, `SelectionCheck`, `CommonScrollBar`, and `SteamAvatar`.
It supplies the Steam identity and optional all-accounts choice needed by
achievement editing and cloud browsers; callers retain selection semantics.

`features/library/local_game_picker.dart` composes `FormRowTextField` with
`DashboardIconButton`, following `FormRowSecretTextField`'s inline action
pattern. It opens the existing `game_picker_sheet.dart`, using toolbar search
and grouped rows. This business adapter supplies the Lua/installed-game union
and AppID filling while preserving manual text entry. `LocalGameCatalog`
exposes the current library above application navigators, including forms and
nested side sheets, without binding the common field to application services.

Library ticket cleanup uses the same ticket confirmation side-sheet pattern.
`ticket_clear_sheet.dart` lists the selected game's registry values and Lua
statements through grouped `DecorationListItem` rows; the shared header action
confirms cleanup. The operation reuses credential backup and restoration, and
the success message links to the existing authorization recovery page.

The Steam dashboard adapts FlClash `views/dashboard/layout.dart`,
`widgets/current_outbound.dart`, `widgets/connection_stats.dart`,
`widgets/profiles.dart` and `widgets/network_takeover.dart` at the pinned commit.
`DashboardDensityScope` uses the page's available size; `DashboardCard`,
`DashboardSwitchRow`, `DashboardBlock` and `TonalButton` retain shared surfaces
and interactions. Overview, client controls, activity and tools form separate
rows, whose heights follow their content. This business adapter is necessary
because game launch, Lua sources and save management have different content
from network traffic. Steam path management is part of the client control;
cloud saves use the plugin's enable/disable actions through the existing cloud
confirmation and mutation workflow. Recent games exclude the visible main game,
and tasks and tools stack beside that list without stretching its shorter cards.
Tools use natural button rows
instead of a clipped fixed-aspect grid. Panel removal retains the existing
shared motion primitives and closes its row's gap.

The unified runtime log page adapts FlClash `views/dns_queries.dart` and
`widgets/record_table.dart` at the pinned commit. `RecordTableFrame` keeps the
fixed sortable header, resizable columns, striped rows and compact list layout;
it removes the upstream provider dependency while retaining the shared table
primitives. Application, kernel and cloud-plugin records supply the business
columns. Toolbar search, follow-end scrolling, empty states, feedback and record
details reuse the existing common components. Source and level filters use
`TonalButton` below the toolbar, separated by a short divider. Options that do
not fit move into the AppBar's `CommonPopupMenu`, following FlClash
`_foldBarActions` and `_OverflowMenuButton`. The page supplies the width-based
selection because the local scaffold exposes widget actions. Clearing the view
retains source files and continues reading subsequent records.

The manifest monitor's download selector follows FlClash
`views/proxies/group_tabs.dart`: a `TonalButton` opens a checked
`CommonPopupMenu` from the status card's trailing controls. The record count
sits in the activity-log header beside the clear action. The menu offers the
current request-code/CDN route and enabled
manifest-file sources. Source configuration opens the existing
`ContentSourcesPage`; the monitor retains its runtime-output page frame.

The Lua, content-source JavaScript and subscription URL script editors share
`packages/flapp_ui/lib/code_editor.dart`, adapted from the complete
`EditorView`, `_CodeEditor` and `FindPanel` in FlClash `lib/pages/editor.dart`
at the pinned commit. The shared full-height body uses
the same CodeForge editor family, Atom One syntax palettes, line-number gutter,
toolbar clearance, search/replace fields and tonal controls. File operations,
Lua analysis, templates and script validation remain business adapters.

FlClash's local CodeForge 10.14.0 fork requires Dart 3.13.2, Flutter 3.47.2 and
its `rust_api` runtime. Flutter 3.50.2 / Dart 3.14.2 meets those SDK minimums;
the application keeps the official Dart-backed `code_forge` 9.10.0 package
because adopting the fork's Rust runtime is outside this SDK upgrade. Its
official package README documents the rope/RenderBox editor and controller
interfaces used here. `third_party/code_forge/PATCHES.md` records the local
patches: the required `TextInputClient.onFocusReceived` method uses Flutter's
default `false` behavior, and caret blinking starts and stops with the code
input's focus. Icon fonts share one loading future across editor instances.
The vendored package retains its original
assets, manifest and MIT license, copyright 2025 Athul A S; Flutter bundles its
LICENSE through standard license collection. It stays outside the application's
first-party lint scope and is compiled by tests and builds. The presentation
adaptation retains FlClash's
GPL-3.0 source notice. Native-only editor features and Clash-specific schema
completion are not introduced. Each underlying editor instance owns its focus
node. Focus controls only the code caret; the search and replace controls keep
their `ElasticPress` drag and spring motion when the code input loses focus.
The adapter does not gate the whole editor subtree with a focus-dependent
`TickerMode`.

All three editor pages follow FlClash `EditorView`'s unconditional pop
interception: a clean document still disables route drag-back, so horizontal
mouse selection cannot slide the page. The back action keeps the existing
save-state check and explicitly permits the final pop.

Popup submenu layout follows the existing unfold spring as well as its painted
surface. The child content is still laid out at full height; only the space
reported to the popup positioner grows and shrinks. This lets a menu near the
screen bottom move gradually as a submenu opens and return smoothly when it
closes, while menus with enough space keep their pinned corner.

The Spacewar setup sheet reuses FlClash `ToolsView`'s `ListItem.options`
language selector. `PopupValueText` renders its final text directly when motion
is disabled, avoiding the zero-duration `AnimatedSize` layout error during a
language change; the ordinary value transition is unchanged.

Library game menus use a nine-row visibility cap through `CommonPopupMenu`.
`ContextMenuRegion` forwards that optional cap so card buttons, right-click
menus and list rows share the same height, within the screen's available space.

`liquid_glass.dart`, `liquid_glass_capture.dart`, `goo.dart` and the bundled
glass shader retain the pinned Prism implementation. The shared loader waits
for the first window frame to rasterize before loading its program. Application
startup renders the shell or setup guide immediately; it does not hold a loading
page behind offscreen glass snapshots. Pending panes use Prism's existing
frost drawing until the shared program is available, with the same capture and
disposal ownership. The Windows runner shows the window after its first
rasterized frame, and desktop initialization does not show it early.

The GLES shader combines the base and parted-color frost samples into one
loop, preserving the upstream 16/32/64 tap counts, weights and sampling points.
Background contrast samples share one five-point loop, and the outline reads
the four neighboring profile samples within the Keys kernel's support.
Captured backdrops use linear sampling at mip 0, so GLES reads that level
explicitly rather than deriving a LOD inside the loops. Other rendering
backends retain the upstream sampling kernels. These local patches reduce
Windows first-use compilation work; the driver still compiles the runtime
pipeline on the raster thread. The startup and glass comparison scenarios in
[visual validation](VISUAL_VALIDATION.md) cover the shell's first frame and
the affected rendered surfaces.
The common page toolbar also passes the active glass scope to its tonal button
theme, matching FlClash's scaffold.

`CommonScrollBar` reserves a stable desktop content lane on the trailing side:
the existing 8px track margin, 10px maximum thumb width and a 6px content gap.
The lane is inside the scrollbar's frame and outside its viewport, so both
`BaseScrollBehavior`'s automatic bars and explicit wrappers protect row content.
Directionality places the lane beside the thumb in RTL layouts. Touch and
hidden automatic bars keep their existing full-width content.

An explicit wrapper without a controller owns a primary controller for its
list, including on desktop; it suppresses the automatic bar for that same
controller. Popup intrinsic-width measurements include the lane. Log table
headers reserve the same width as their scrolling rows. The earlier DLC and
Lua-analysis right-padding workarounds are removed so the lane is counted once.

Full-page resource lists keep horizontal content padding inside their scroll
view, as in FlClash `ResourcesView` and `ProfilesView`. Content-source density
changes and shortcut-icon list spacing therefore do not move the scrollbar
away from the page edge.

## Desktop theme preview and transition

The theme settings preview adapts FlClash's `MiniScreen` drawing and existing
preview choices to FlSteamLua's desktop shell: window caption, left navigation,
page toolbar, and simplified content blocks. Like the upstream sketch, the
preview uses dots and short lines instead of visible labels or detailed icons.
The upstream preview is phone-shaped, so the adapter keeps its color, surface
and navigation-animation inputs while drawing a 16:10 desktop window.

The window's theme shortcut reuses the pin button presentation through
`WindowHeaderButton`. `ThemeCrossFade` retains the upstream frame-capture layer
and adds an optional circular reveal from the pointer position. Keyboard
activation uses the button center; reduced motion switches immediately. Theme
changes elsewhere retain the existing fade.

## File conversion workspace

`conversion_page.dart` keeps the FlClash `ToolsView` grouped navigation and
composes the existing `CommonScaffold`, `CommonCard`, `TonalButton`,
`KeyedAnimatedList`, `CommonScrollBar` and `NullStatus` presentations. The pinned
upstream has no file conversion workspace, so a feature-level adapter supplies
one input queue, a compact output area and per-file results. File and folder
selection are actions on that queue, not separate page modes. KS decoding remains
in the bundled JavaScript source; the Dart adapter owns file selection and output.

## Family sharing management

The family sharing page reuses the Lua DLC management page's two-pane layout:
enabled games on the left and the full local library on the right. Both panes
use `CommonCard`, `GameCoverImage`, `KeyedAnimatedList`, `CommonScrollBar` and
`FadeEdge`; narrow windows stack the panes with the same breakpoint as DLC
management. `CommonScaffold` supplies one search and sort menu for both panes.
The application-bar information action explains the effects on presence and
online features. The switch, manual AppID input and feedback use shared controls.
FlClash has no Steam family sharing page, so the business adapter reads and
writes OpenSteamTool's `[family_share]` settings and requires kernel 1.5.8 or later.

## Library warning banner

`ToolbarNotice` adapts the shared FlClash spring, shape and notification timing
primitives for a wide horizontal banner. Its background expands from a persistent
toolbar button while the text keeps its final layout width and fades in after
the surface opens. Closing fades the text before returning the surface to the
button. The menu popup's vertical droplet morph remains specific to menus.

The banner uses `OverlayPortal` with one error-colored surface, no modal barrier,
and no reserved list space. Its button has its own toolbar group. It opens after
the button is first painted, closes after six seconds and reopens on click.
Details and retry wait for closing to finish; retry requests only failed game
metadata. The adapter is needed because the pinned upstream has no wide banner
that returns to an application-bar control.

## OnlineFix acquisition and installation

The patch browser reuses `CommonScaffold` and `AppBarSearchState`; details and
installation previews use `showModalSideSheet` and `SideSheetScaffold`. Download
actions use shared `TonalButton` controls that wrap below the file name. The toolbar adapter accepts an
asynchronously resolved game name while preserving manual edits on ordinary
parent rebuilds. This extends the pinned FlClash search state synchronization
without changing its layout or motion. Game binding, archive selection and
installation remain business logic in the patch feature.

OnlineFix666 reuses the same `OnlineFixListView` grouped rows, covers and page
capsule as Online-Fix.me. Its cloud-drive detail adapter composes
`SideSheetScaffold`, `DecorationListItem`, `TonalButton` and
`ExpandableTextCard`; the upstream has no cloud-drive acquisition workflow.
The adapter opens the source's public redirect links in the browser and keeps
access-code copying separate from archive download and installation.

## LAN multi-device sending

The LAN send sheet follows FlClash's `features/form/selection_sheet.dart` at
the pinned reference, composing `SideSheetScaffold`, `DecorationListItem`,
`SelectionCheck`, `CommonSwitch` and the existing attachment sheet. Device
selection is a set of certificate identities; content and attachment choices
are shared by the batch. The upstream has no Steam transfer batch workflow,
so the feature adapter supplies session membership and independent operations.

Batch details use `CommonScaffold`, grouped rows, `CommonProgressBar`,
`TonalButtonGroup` and the existing stable `TransferPauseButton`. Each device
opens the original single-session detail and `TransferHero`; the batch does not
copy its chart or control presentation. TaskCenter resolves a batch to this
same page and applies cancellation through the LAN service, which retains
per-device errors. Batch results derive from child sessions, including expected
members whose first event has not yet arrived.
