# UI Work

Read [architecture](architecture.md) and [UI_ARCHITECTURE](../../docs/UI_ARCHITECTURE.md) before changing package responsibilities. Read [hot reload](flutter-hot-reload.md) when debugging or runtime verification is needed.

## Choose the existing implementation

1. Identify the page type below and inspect nearby callers.
2. Search `packages/prism_ui` for its page frame, row, button, sheet, input, status, or editor capability. Search `packages/flapp_ui` for an actual application extension.
3. Read the upstream implementation and dependencies through the reference path in [workspace](workspace.md). Do not infer behavior from a component name or screenshot.
4. State which source component or page pattern is being used. If Prism lacks the capability, explain the smallest required extension before adding it to Flapp.
5. Compose business data and actions through that interface, then select focused checks under [testing](testing.md). Inspect the rendered page only when requested or needed under [visual validation](flutter-visual-validation.md).

Application files under `lib/` use Flutter's foundation/widgets/rendering/services libraries and the two UI packages as needed. They do not import Material/Cupertino, receive those libraries through a re-export, or build private copies of shared presentation. A Prism capability is used directly, without a Flapp forwarding wrapper.

## Page types

| Type | Presentation |
| --- | --- |
| Tool index | Multi-section grouped rows matching FlClash `ToolsView`; no category-chip navigation paired with an unrelated card grid. |
| Resource browser | Toolbar search, Prism segmented or tonal mode controls, grouped rows or content cards, shared empty state, and side-sheet details. |
| Library | Lua and Steam tabs in that order, with existing imports, drag/drop, context actions, save management, and game actions. |
| Form | Shared form sheet/page, inline trailing row fields, grouped sections, and cancel/save actions. Multiple values do not go in stacked filled fields in an alert. |
| Detail | A detail page for depth or a modal side sheet for transient information. Media details can retain their cover presentation. |
| Editor | Full-height viewport, one toolbar, explicit edit action, and shared confirmations. Clicking a source still opens its configuration. |
| Logs/runtime output | Shared scaffold search/actions, scroll bar, empty/loading switcher, log/status presentation, and follow-end behavior. |
| Settings | Grouped setting rows for settings. Do not apply this frame to every browser, tool, media, or management page. |
| Status/diagnostics | Grouped status rows, semantic chips, and concise actions; no decorative metrics or non-actionable dashboard panels. |

## Page frame, lists, and routes

- Use the shared page scaffold unless the upstream route or sheet owns its frame. The toolbar floats over the body with its gradient scrim; initial content starts below the toolbar inset through content padding or slivers.
- Put search in the app bar unless the source pattern docks it. Put mode and list-layout controls in the toolbar or shared segmented control.
- Do not add another page-title heading, introductory paragraph, or marketing copy below the app bar.
- Compose lists from the shared card, grouped-row/section, scrolling, spacing, and animated-entry capabilities. Removing an item closes the gap through the shared animation.
- Use shared empty/loading/error states instead of centered raw text or raw progress widgets. Single pending values may use `SkeletonPill`; page arrival follows the shared loading switcher rather than a private placeholder screen.
- Start the page's initial data request when it mounts. Navigate immediately and let shared loading/motion components coordinate the reveal; only repeating refresh work or offscreen prebuilding should wait for motion to settle.
- Open routes on the Navigator belonging to their source context. Use the root Navigator only for a real global entry such as a tray action, deep link, or application-wide gate.
- Sheet geometry belongs to the shared route. Do not resize one form or side sheet with fixed content dimensions. Its content has one primary scroll region when the available space requires scrolling.
- Modals retain the shared scrim and dismissal behavior, including when nested. Do not add a one-off overlay, input, popup, picker, feedback layer, or native OS dialog for in-app presentation. System file/folder selection remains a platform operation.

## Shared styling and controls

- Use Prism's `AppTextStyle` for sizes and weights, and its `AppCorner`, `AppRadius`, and `AppShape` for continuous corners. Do not repeat their values at call sites. Derive nested geometry from a named inset; name a truly component-specific value locally rather than expanding the global scale.
- Use `SurfaceLevel` for surface fills and shared semantic color roles for status. Preserve the component's default selected surface and selection marker rather than inventing a color system for one page.
- Use shared glyphs and `GlyphIcon`/the appropriate animated glyph. Do not introduce a Material icon where a shared glyph exists. An icon-only action has a localized accessible label/tooltip that follows its current state.
- Use Prism's controls, menus, dialogs, forms, sheets, and status components directly. Use a Flapp extension only for a real missing capability. Existing business adapters keep their typed data and callbacks, not copied visuals.
- Elastic buttons need room for their full pressed, dragged and stretched paint bounds. Check the containing slot, neighboring controls and every ancestor clip; the resting hit target alone does not establish enough space. When the page cannot provide that room, use Flapp's `ActionButton` for the affected action and opt into `ActionButtonGroup` through `AppScaffold.actionGroupBuilder` for its constrained toolbar group. Preserve callbacks, disabled states, labels and tooltips. Keep Prism's button source and other pages' elastic effects unchanged. This is a layout rule; replacing an elastic button does not establish that a native crash has been fixed.
- Measure logical layout dimensions consistently as dp; distinguish physical pixels for raster captures and Win32 metrics.
- Toolbar actions, capsule controls, and the first body content position follow their shared component sizing contract as one composition. Do not independently override button and capsule heights at page call sites; review the action hit target, visible capsule height, and body inset together. Use an affected visual scenario only when [visual validation](flutter-visual-validation.md) is needed.
- Read `MediaQuery` by the aspect needed rather than making an entire page rebuild for unrelated insets. Preserve reduced-motion behavior and focus, keyboard, and selection semantics from the source component.

## Asynchronous interaction

- Keep authoritative domain state, display-only duration/transition holds, repeated-tap policy, and cleanup separate.
- Show real errors without an artificial success/progress hold. Clear busy markers in `finally`; cancel owned timers, subscriptions, and animations on disposal.
- A failed write restores the last confirmed value according to the existing workflow. Ordered writes must not race merely because a control has an animation.
- Initial page loading may use the shared full-page loading state. When refreshing a list that already has confirmed results, keep those results visible, show refresh activity separately, replace them only after success, and retain them while reporting a failure. Never clear a populated list just to indicate that refresh is pending.
- Do not infer success from an animation completing. Tests, when warranted by [testing](testing.md), protect important success, failure, or disposal behavior through the public interface.

All visible text follows [generated code and localization](generated-code.md). Actual rendering and interaction checks follow [visual validation](flutter-visual-validation.md) only when requested or needed; ordinary UI edits do not automatically require them. Source inspection alone does not establish rendered FlClash parity.
