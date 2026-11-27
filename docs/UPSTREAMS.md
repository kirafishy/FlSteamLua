# Upstream sources and UI adaptations

## UI reference

FlClash: https://github.com/chen08209/FlClash

Pinned source: `7fd417fb9a9a277c6a9339a8ac87f907df7c25f7` (`main`),
inspected on 2026-11-01. The upstream package reports `0.9.2+2026102401`.
Use this fixed commit when comparing changes; do not silently replace the
reference with the current moving branch.

The reference checkout is kept in `.git/references/FlClash`. The UI now ports
actual upstream presentation implementations instead of matching timings alone.

| Local presentation | Upstream source | Adaptation |
| --- | --- | --- |
| Sidebar | `lib/ui/sidebar.dart` | Original layout, indicators and expansion; Steam destinations and footer inputs replace application providers. |
| Theme, shape, surfaces and typography | `lib/ui/shape.dart`, `surface.dart`, `color.dart`, `typography.dart`, `font.dart` | Original presentation composition bound to this project's Flutter SDK. |
| Cards and grouped lists | `lib/ui/card.dart`, `list.dart`, list selection and separator parts | Original surface levels, selection and grouped row geometry. |
| Dialogs and menus | `lib/ui/dialog.dart`, `popup.dart`, `context_menu.dart`, `elastic_press.dart` | Original spring route, press response, popup and context-menu implementations. |
| Feedback and modal facade | `lib/manager/status_manager.dart`, `lib/common/dialog.dart`, `lib/ui/input.dart` | Original queued status messages, swipe dismissal, spring dialogs and field dialog, exposed through one application facade. |
| Liquid glass | `lib/ui/liquid_glass.dart`, capture helpers and shader | Original rendering and shader, wired through `LiquidGlassScope` and `LiquidGlassHost`. |
| Container and page transitions | `lib/ui/open_container.dart`, `page_transition.dart`, `drag_back.dart`, `deferred_push.dart` | Actual custom container renderer and shared page-motion implementation; local wrapper APIs preserve current callers. |
| Theme changes | `lib/ui/theme_cross_fade.dart` | Original frame capture and cross-fade behavior with explicit reduced-motion input. |
| Theme settings | `lib/views/theme.dart`, `lib/views/theme_preview.dart`, `lib/widgets/palette.dart`, `lib/views/font_family.dart` | Theme groups, live miniature preview, color palette, font picker and tool-style settings sections are ported to `SettingsStore`. |

Upstream `material_ui` 1.5.0 requires a newer Flutter/Dart SDK than this
project's Flutter 3.44.4 / Dart 3.12.2. Presentation imports bind to Flutter
Material while retaining the upstream implementations. Proxy/VPN business
providers and backend code are not included.

`JetBrainsMono-Regular.ttf` and `Twemoji.Mozilla.ttf` are copied without
modification. Their original licenses are retained in
`assets/fonts/JetBrainsMono-OFL.txt` and
`assets/fonts/Twemoji-Mozilla-LICENSE.md`, and registered in the application
license page. The glass shader is registered as
`assets/fonts/liquid_glass.frag`.

## Functional reference

Fluent-Steam-Lua: https://github.com/huanyuejue/Fluent-Steam-Lua

Local baseline: `aeec310a536506304bdd16420bbe1601595abad3` (2026-11-01).
The baseline working copy contained local functional modifications. Rewriting
these behaviors must not reset or overwrite that original working copy.
The new application targets Windows 10/11 x64 and implements its business
logic in Dart. The WPF/XAML UI is not the visual reference.

The original zlib notice remains in `assets/licenses/Fluent-Steam-Lua-zlib.txt`.
For any subsequently imported upstream source, record its source commit and
preserve its specific notices before distributing the result.

## OpenSteamTool source roles

- `OpenSteam001/OpenSteamTool` is the original official repository. It is no
  longer maintained.
- `huanyuejue/OpenSteamTool` is a community fork and the client's default kernel
  release source, not the original official OpenSteamTool repository.
- [Gitee: LoyDgIk/OpenSteamTool](https://gitee.com/LoyDgIk/OpenSteamTool) is the FlSteamLua maintained kernel fork and the
  alternative kernel release source. It tracks the maintained community
  fork and carries only project-specific kernel changes.

The client keeps the selected source explicit. Existing settings remain
unchanged when the default moves; only a new or missing repository setting uses
`huanyuejue/OpenSteamTool`.

## Native and protocol references

Steam compatibility generation adapts the PE indexes, string anchors and
call-relation rules in [steam-monitor](https://github.com/huanyuejue/steam-monitor/tree/286a417a223574899bdc43d609e6d78521528d4d),
specifically `tools/resolve_patterns.py`, `tools/resolve_ipc.py` and the PE reader
in `tools/migrate_patterns.py`. The Dart implementation runs in an isolate and
requires no Python installation. It generates signatures from the current DLL
after resolving each target, rather than scanning signatures from a past build.

Two adaptations differ from that pinned generator: `DepotLicenseGate` uses the
unique entry-byte rule documented in its `docs/pipeline.md`, with a `.pdata`
entry check, rather than the Capstone-based call-graph rule. IPC locates the
same RTTI/vtable slots, then reads the two verified four-byte append constants
from each wrapper instead of using the upstream stable/beta constant tables.
Unsupported or ambiguous code is rejected. Existing `FindOrCreateKey` and
`ReadAsBinary` consumer names share their corresponding `KeyValues_` results.

- SteamAchievementManager supplies the native achievement interface reference;
  its zlib text is preserved separately.
- SteamKit2 supplies protocol references under LGPL 2.1. The retained license
  text was retrieved from `https://raw.githubusercontent.com/SteamRE/SteamKit/master/LICENSE`.
  Record exact protocol source revisions next to any copied definitions.
- Steamless unpackers are CC BY-NC-ND 4.0 and are excluded from this port.
  Do not inherit the old blanket description of the entire cracking tool tree
  as MIT when documenting dependencies.

## Updating references

Review functional and UI upstream changes independently. Compare against the
recorded commit, adapt only the needed behavior, retain notices and update
this record when the actual reference changes. Primary navigation stays
`面板主页 / 库 / 商店 / 成就 / 云存档`; secondary utilities live in game actions,
the tools entry or settings.


## Steam client version reference (2026-11-06)

User-provided SteamVault 1.0.0 distribution: `D:/tool/steam update`.
Inspected its UTF-8 manual and embedded package/URL/command metadata without
executing the program. The distribution contains a PyInstaller executable and
runtime, not an ordinary source checkout. FlSteamLua implements the documented
behaviors in Dart and does not copy the program or bundled Steam executables.
Primary package-format evidence was fetched from Valve's official
`https://media.steampowered.com/client/steam_client_win64` and `steam_client_win32`.
Fixed manifest fixtures are under `test/steam_versions/fixtures`.
The downloaded official bootstrap ZIP was inspected (not executed); its content
hash matched the manifest and it contained `steam.exe`.

The 59-entry seed catalogue extracts only factual build/snapshot metadata from
SteamVault's embedded catalogue. 38 manifest requests were confirmed against
Wayback during this session; other requests encountered transient connection
failures. Entries are validated against the actual manifest on selection; seed
membership is not evidence that every historical binary remains downloadable.
Two original entries were excluded after replay returned a different build; the
client rejects any later manifest that differs from the selected architecture or
build. The runtime default archive address is web.archive.org, with an editable custom
base and no built-in mirror or automatic archive host fallback.
