# UI Architecture

FlSteamLua uses the complete vendored Prism UI package and a separate package for application extensions. Application pages choose the package that owns the capability: an existing Prism control is imported and used directly; a capability Prism does not provide can come from Flapp UI.

```mermaid
flowchart LR
  Application[Application pages and workflows] --> Prism[packages/prism_ui]
  Application --> Flapp[packages/flapp_ui]
  Flapp --> Prism
```

The diagram describes allowed dependencies. It does not require a Prism control to pass through Flapp.

## Package ownership

| Location | Owns | Does not own |
| --- | --- | --- |
| `packages/prism_ui` | The complete pinned generic presentation library, its controls, layout, motion, theme, typography, shapes, surfaces, and package resources. | Steam services, application feature state, or a second application-specific design system. |
| `packages/flapp_ui` | Missing presentation capabilities and real application extensions that compose Prism; narrow internal SDK adapters when necessary. | Forwarding Prism's public interface, copying Prism controls under old names, or importing the root application. |
| Application `lib/` | Feature data, services, persistence, localization messages, operation ownership, navigation intent, and composition of the required UI. | Private replacements for shared controls or direct Material/Cupertino presentation. |

The public entries are `package:prism_ui/prism_ui.dart` and `package:flapp_ui/flapp_ui.dart`. Flapp exports its own extensions only. A page imports both when it needs both, or only Prism when the existing generic capability is sufficient.

## Selecting a capability

1. Search and read the pinned Prism source. Use its existing control directly when it meets the requirement.
2. Look for an existing Flapp extension for an application-specific need.
3. If there is a real gap, add the smallest extension with typed inputs and callbacks. Compose Prism controls before writing a renderer or introducing another implementation.
4. Keep a necessary Material implementation private to that extension. Do not re-export Material, provide renamed SDK aliases, or wrap Prism merely to preserve an old application call site.

A source migration adapts callers to the owning implementation. Moving the former `lib/ui` directory into Flapp unchanged would retain parallel controls and fails this package contract.

## Theme, assets, and text

- Prism is the single definition of `AppTextStyle`, `AppCorner`, `AppRadius`, `AppShape`, and `SurfaceLevel`. Application extensions and pages reuse them; they do not copy their constants or create competing types with the same names.
- Generic typography, continuous corners, surface hierarchy, motion, focus behavior, and reduced-motion handling stay with the owning shared implementation. A business page supplies content and actions.
- Application glyphs, illustrations, covers, and specialized views belong with the package or feature that actually owns their presentation. An input carries domain data and the required labels rather than reaching into application services.
- `lib/l10n/app_en.arb` and `app_zh.arb` remain the application message sources. A Flapp extension receives the necessary typed labels and callbacks; it does not depend on generated application `AppLocalizations` or inspect the application's locale itself.
- Prism's generic labels follow Prism's localization interface. Source packages retain their declared resources and license notices.

## State, operations, and routes

UI packages render explicit state and invoke callbacks. The application services own filesystem, network, persistence, native bridge, process, and Steam operations. An async control's minimum display time or transition hold is presentation state and cannot overwrite a real success, failure, or cancellation.

Pages open routes on the Navigator associated with their source context. Application-wide entries such as a tray action can use the root Navigator deliberately. A form or side sheet uses the owning shared route's geometry, dismissal, focus, and scrim behavior; a caller does not create another modal framework.

These responsibilities preserve the library's Lua/Steam tabs, Lua and save management, and source-specific configuration without binding generic controls to those features.

## Upstream provenance and maintenance

FlClash's source reference is `deba70d80d2af509171f9c6465de9d14719f0399`, which pins Prism UI to `cae9a43572bddb9b20b9350ef7fde3f434a758c7`. `packages/prism_ui` vendors that complete package rather than a selection of copied controls. Local patches must preserve source notices and explain their necessity.

The local reference checkout is under Git's common directory, so linked worktrees resolve it as follows:

```powershell
$referenceRoot = Join-Path (git rev-parse --path-format=absolute --git-common-dir).Trim() 'references/FlClash'
$prismReference = Join-Path $referenceRoot 'plugins/prism_ui'
```

Source provenance and adaptation records are maintained in [UPSTREAMS](UPSTREAMS.md) and [UPSTREAM_COMPONENTS](UPSTREAM_COMPONENTS.md). Updates compare with the fixed revision before choosing a new baseline.

## Verification

Analyze application and affected package code with fatal infos, run the tests reached by changed behavior, and check application consumers of shared package changes. An application analysis alone does not traverse and verify every path dependency implementation.

Generic Prism behavior is tested under `packages/prism_ui/test/`; application
presentation extensions are tested under `packages/flapp_ui/test/`. These tests
use package-local hosts and typed localization fixtures, without importing the
application. Feature and application composition tests stay under the matching
directory in root `test/`. `scripts/test-flutter.ps1` runs each selected scope in
its owning package; `-FullTests` includes all three scopes.

Layout, style, motion, and interaction changes also require the affected [Windows visual-validation scenarios](VISUAL_VALIDATION.md), opening the captured result, and checking any real interaction a callback fixture cannot establish. Source parity and a passing build do not establish rendered parity. Keep validation proportional and report unverified behavior explicitly.
