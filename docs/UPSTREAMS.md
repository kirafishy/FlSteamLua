# Upstream sources and UI adaptations

## UI reference

FlClash: https://github.com/concord-net/FlClash

Pinned source: `deba70d80d2af509171f9c6465de9d14719f0399` (`main`),
updated on 2026-12-08. The upstream package reports `0.9.5+2026110401`
and requires Flutter 3.50.0 or later. Its shared components now live in the
`plugins/prism_ui` submodule, pinned to
`cae9a43572bddb9b20b9350ef7fde3f434a758c7` (version 0.1.3).
Use this fixed commit when comparing changes; do not silently replace the
reference with the current moving branch.

The reference checkout lives under Git's common directory at
`references/FlClash`. Resolve that common directory instead of assuming `.git`
is a directory: linked worktrees have a `.git` file.

```powershell
$referenceRoot = Join-Path (git rev-parse --path-format=absolute --git-common-dir).Trim() 'references/FlClash'
$prismReference = Join-Path $referenceRoot 'plugins/prism_ui'
```

`packages/prism_ui` vendors the complete Prism package at the fixed revision,
including its declared source, generated output, package resources, and source
notices. Existing Prism capabilities are used directly from application pages.
`packages/flapp_ui` holds only capabilities Prism lacks and real application
presentation extensions; it may compose Prism but does not forward its barrel,
duplicate its tokens, or retain a renamed copy of the former `lib/ui` library.

| Presentation responsibility | Source and ownership |
| --- | --- |
| Generic controls, theme, typography, shapes, surfaces, focus, and motion | Vendored `packages/prism_ui`, from the pinned `plugins/prism_ui` source. |
| Existing Prism capability used by a page | Direct application import from `package:prism_ui/prism_ui.dart`. |
| A missing capability or real application extension | `packages/flapp_ui`, with the smallest typed data, label, and callback contract. |
| Steam features, operations, settings, and application messages | Application code and ARB; UI packages do not import application services or generated localization. |

The project targets Flutter 3.50.2 / Dart 3.14.2. Application code does not
import Material/Cupertino or obtain them through a UI-package re-export. Flapp
may use Material privately for a capability Prism does not provide, after the
source has been checked. Shared token definitions come from Prism alone. See
[UI architecture](UI_ARCHITECTURE.md) for package responsibilities and
[component provenance](UPSTREAM_COMPONENTS.md) for source adaptations.

The Steam application retains its own feature workflows and navigation intent;
FlClash proxy/VPN providers and backend code are not included. Vendored files
retain their original source and license notices, and necessary local patches
are recorded with their reason.

`JetBrainsMono-Regular.ttf` and `Twemoji.Mozilla.ttf` are copied without
modification. Their original licenses are retained in
`assets/fonts/JetBrainsMono-OFL.txt` and
`assets/fonts/Twemoji-Mozilla-LICENSE.md`, and registered in the application
license page. Prism's declared shaders remain package resources; application
extensions use the package's rendering capabilities rather than carrying an
independent generic glass implementation.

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
- Steamless and its unpackers retain the upstream CC BY-NC-ND 4.0 license.
  Their source is excluded from this port; the optional standalone CLI integration
  is described below. Do not describe the entire older cracking-tool tree as MIT.

## Offline deployment and optional Steamless

`OfflinePatchService`, `OfflinePatchBackupStore`, and `GoldbergCapabilities`
implement FlSteamLua's deployment, configuration, and backup behavior in Dart.
There is no SteamAutoCrack runtime dependency, embedded processing-core bridge,
or upstream tool-config adapter in this workflow. Goldberg and Steamless are
independent external packages selected from the respective upstream repositories'
release histories and downloaded only when installed.

Goldberg package source: `Detanup01/gbe_fork`, the maintained fork of the original
Goldberg emulator. The local package reference inspected for this adapter is
`release-2026_09_27` / `emu-win-release-vs22.7z`. Deployment structure and settings
semantics follow its `README.release.md`, `experimental/README.experimental.md`,
`steamclient_experimental` loader files, and `steam_settings.EXAMPLE` templates.
The downloaded package supplies its binaries and examples; it is not bundled in
the application. The regular, experimental, and Steam client deployment choices
refer to those package layouts.

`GoldbergGameInfoService` collects definitions in Dart using the application's
own Steam CM implementation: AppInfo, read-only game statistics schema,
`Inventory.GetItemDefMeta#1`, and `PublishedFile.GetDetails#1`. Official Steam
HTTP endpoints provide inventory archives, published controller VDFs, and
achievement images. The collector may read the matching shared Steam schema
cache when an online schema is unavailable. The AppInfo and controller codecs
follow the data conversions inspected in
`SteamAutoCrack.Core/Utils/EMUGameInfo.cs` and the Goldberg release examples;
controller conversion preserves repeated KV1 keys and emits Goldberg action-set
text rather than raw VDF. This remains an application implementation, with no
SteamAutoCrack process dependency.

Generation reports each category independently and does not guarantee complete
retrieval. Results merge into the selected configuration draft with existing
values taking precedence; controller documents and image bytes stay in memory
until explicit Save includes them in the adjacent `.bak` transaction. The game
manifest records managed paths and metadata, not a copy of those contents.

SteamToolPlus (`Jingluohi/SteamToolPlus`) was inspected locally at
`47ae73a916cf5f4a51a72e7f7dd6363df81e8ac9` for its configuration organization and
deployment choices. Its regular/single-player versus LAN mode labels inform
FlSteamLua's product presets; they are not evidence that an upstream regular
Goldberg binary lacks LAN support. The installed game metadata controls the
editor's preset restrictions. The presentation remains the FlClash component
adaptation described above, and the deployment implementation is Dart.

Steamless package source: `atom0s/Steamless`. The inspected release package is
`Steamless.v3.1.0.5.zip`. The original CC BY-NC-ND 4.0 terms remain applicable to
Steamless; neither its source nor a modified unpacker is copied into FlSteamLua.
The user installs the unmodified upstream release separately. FlSteamLua invokes
its `Steamless.CLI.exe` as an independent process, with its own `Plugins`
directory, only for an explicit executable-unpack action. The CLI argument
contract was checked against the upstream `Steamless.CLI/Program.cs`: `--quiet`,
selected `--keepbind` / `--keepstub` / `--realign` / `--recalcchecksum` / `--exp`
switches, then the input path. The resulting `<input>.unpacked.exe` is checked before
replacement. This behavioral inspection does not import that source.

Goldberg deployment and optional Steamless replacement share FlSteamLua's
adjacent `.bak` backup store and Restore action. The manifest tracks managed
paths, original-existence flags, created directories, and deployment metadata;
it is not a second repository of original file bytes. Package replacement and
game restoration are separate operations.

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
