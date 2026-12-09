# Architecture

FlSteamLua targets Windows 10/11 x64. Flutter owns presentation; Dart owns
application services, filesystem changes, protocol handling and tasks. The
original WPF application is a separate source reference, not a runtime dependency.

## Application lifetime

`AppServices` constructs the shared services. Riverpod exposes that instance at
the root. `SettingsStore` serializes JSON writes, while `AppPaths` resolves the
application's new local data directory and per-category storage overrides.
Credentials and secret caches cross a Windows DPAPI boundary before being
persisted. See `DATA_MANAGEMENT.md`.

`TaskCenter` retains progress, cancellation requests, results and errors across
navigation. Shutdown requests cancellation before joining background work and
closing the native achievement worker. Preferences own timers and filesystem
watchers; they stop before service disposal.

## Business operations and confirmation

A target is the user's latest accepted choice. A confirmed value is the last
successful commit or system read. An operation records waiting, running, success
or failure between those two states. `AsyncSetting` owns that state for an
editable value; a failed earlier request cannot replace a later target.
`SettingsController` shares these states across preference and appearance pages.
The app previews appearance targets immediately, while background services keep
reading confirmed `SettingsStore` values.

Feature services declare read/write resources at their public execution entry.
`ResourceCoordinator` acquires the complete set together, queues conflicts in
acceptance order, and lets independent work proceed. File resources include
their directory hierarchy and normalize Windows path spelling; logical scopes
identify a kernel's Lua AppID or a cloud storage/account/game independently of
the current file name. A nested call may reuse the resources already declared.
Listeners run outside those held resources so a notification starts a new
operation instead of inheriting permission to bypass the queue.

| Owner | Protected resources and confirmation |
| --- | --- |
| `LibraryService` | Per-kernel AppID and actual enabled/disabled Lua paths; public edits, imports and manifest pinning share these claims. |
| `KernelService.familySharing` | One controller per kernel root; each patch reads the latest family configuration and commits through the actual TOML path. |
| `SettingsController` / `SettingsStore` | Targets are independent per setting; the shared JSON file commits serially, merging current disk values before replacing it. |
| `CloudService` | Storage identity, account, AppID and actual local directories; profile changes exclude operations using that profile. |
| `DataManagementService` | Application-wide permission during storage copying and commit, after background work and accepted family/settings writes drain. |

`KernelConfig.edit` serializes the complete read/modify/replace transaction by
actual file path across every config instance. Its temporary file and TOML
validation are inside that transaction. `TaskCenter` continues to own progress,
cancellation, results and errors; resource decisions belong to the feature
service. Lightweight settings do not need a task record. Route changes, editors,
confirmation sheets and package download preparation do not hold commit locks.

Controllers live with their services. Closing a page removes its subscription;
accepted work keeps its business lifetime. Shutdown requests task/network
cancellation where supported, waits for pending commits and rollback, then
disposes services. Storage migration drains accepted work before moving and
queued operations recheck captured paths before touching disk.

`AppServices` also owns `PatchLibrary`, `PatchingService`,
`OfflinePatchService`, and `GoldbergGameInfoService`. Patch pages observe these
shared instances rather than creating download clients or installers. Leaving
a page does not cancel its download; explicit task cancellation and application
shutdown use `TaskCenter`.
Shutdown waits for tasks before service disposal closes the owned HTTP clients.

`DownloadManager` owns HTTP transfer mechanics for user-visible downloads:
cancellation, redirects, byte limits, progress, resumable partial files, atomic
promotion and completion paths. Feature services provide destinations,
verification, extraction or installation steps. `TaskProgress.outputPath` lets
the shared task panel open a completed download's file or directory.

Each sidebar destination has its own Navigator, retained in a PageView with
FlClash's AutomaticKeepAliveClientMixin-based KeepScope. Hidden pages keep their
state without participating in sidebar-width layout. Their MediaQuery size stays
at the last visible size until reactivated; TickerMode and ExcludeFocus stop their
animations and focus participation. Secondary pages stay inside that navigation
stack, leaving the global task entry available.

App themes are cached by appearance inputs, matching FlClash's theme manager.
Saving unrelated settings such as sidebar expansion does not recreate ThemeData
or trigger a full-window theme snapshot. Prism keeps `ThemeCrossFade` as its
default; the application supplies Flapp's lifecycle-aware, reduced-motion
transition through `PrismApp.themeTransitionBuilder`. Sidebar avatar lookup is
prepared outside animation frame builders.

On first entry, `quickStartDismissed=false` routes to `QuickStartWindow` before
the application shell. Its nested navigator holds the guide and existing setup
pages beneath one desktop caption. Skip or finish persists the flag and mounts
the shell; closing without either action leaves the guide pending. Settings can
open `QuickStartPage` later without replacing the shell or its navigation state.
Language and appearance choices use the same settings keys as normal settings.

## Game identity

`GameEntry.appId` is the catalogue key. Steam installation and Lua records merge
into one entry, but `ownership`, `isInstalled` and `hasLua` remain independent.
The catalogue does not infer ownership from files or a successful import.
Selection belongs to pages; pending business edits belong to shared controllers,
not `GameEntry`.

Lua writes and file notifications reconcile the affected AppIDs without scanning
Steam libraries. The same directory-priority and enabled-file rules serve both
the full scan and local reconciliation. Unchanged Lua state keeps the existing
entry and does not notify the page. Removing the last Lua removes a Lua-only
entry, while a Steam-manifest entry keeps its installation and user metadata.
`LibraryService` parses and combines Lua events by AppID, including both paths
of a rename. Successful writes and external events enter the same reconciliation
queue; events arriving during a read leave the resource dirty for another pass.
Full and partial catalogue reads share result sequencing. Preferences own watcher
lifecycle and automatic refresh policy; manual, periodic and Steam-manifest or
library-directory refreshes retain the full catalogue scan.

Playtime and last-played timestamps come from the selected Steam account's
`userdata/<accountId>/config/localconfig.vdf`. Account selection follows
`loginusers.vdf`'s MostRecent, AutoLogin and login timestamp. Missing values remain
unknown. The application does not accumulate session time, write last-played
timestamps, or merge its former local counters into Steam history. Process
observation updates running state only. A library refresh rereads Steam history;
the detail and library views share its minutes/hours formatter.

Windows process observation matches complete executable paths discovered from
the installation or configured trainer bindings. `TrainerLifecycle` translates
observed game transitions into one trainer start/stop operation. Native process
stops verify the image path through the same process handle before termination.

## External boundaries

- Steam CM/authentication/PICS/depot protocols: Dart wire codecs and service APIs.
- Achievements and tickets: an isolated `steam_worker.exe` per AppID, named-pipe
  messages and the thin C ABI `steam_bridge.dll`.
- Manifest scripts: QuickJS isolate with Promise-based HTTP; network and file
  writes remain in the Dart host.
- Cloud storage: Dart provider implementations; Windows WinHTTP handles explicit
  NTLM/Negotiate credentials in an isolate. CloudRedirect remains a native DLL.
- LAN transfer: a standalone Go engine owns discovery, mutual TLS, manifest
  plans, chunk scheduling, resume state, staging and installation. Dart only
  invokes the engine through JSON-RPC and renders sessions. See
  `LAN_TRANSFER.md`.
- Game patches: `PatchLibrary` owns package acquisition and inventory;
  `PatchingService` owns game-bound plans, deployment snapshots, transactions
  and restoration. Downloaded archives and installed files have separate
  lifetimes, as described under Game patches below.
- Mutating file operations: previews/backups and temporary paths protect imports,
  patches, kernel switches, cloud restores and save-directory changes.

The test suite injects HTTP clients, native adapters and temporary paths at these
boundaries. Native loopback/DPAPI tests exercise local Windows ABI behavior;
they do not stand in for real account or remote-provider acceptance tests.

## Content sources and import

Lua directories have one source of truth: `[lua].paths` in the Steam root's
`opensteamtool.toml`. Settings owns their ordered editor; element zero is the
default destination for new imports and LAN receives. The fixed directory is
shown above custom paths and used when the custom list is empty. Existing Lua files keep
their paths when edited. `LuaDirectories` also includes the core's permanent
`config/lua` load directory, and scans direct files plus the client's `Disable`
folder rather than treating arbitrary nested folders as core-loaded scripts.
Saving or reordering paths does not move existing files. No legacy single-path
application setting overrides the core configuration.

`ContentSourceRegistry` exposes script and subscription implementations through
explicit Lua, manifest-ID and manifest-file capabilities. Each import plan
selects its own sources. Subscriptions have no global active state; cached
keys and app metadata are isolated by source ID.

The import form locks manifests to the selected Lua source when it also provides
manifest IDs or files. Otherwise, only manifest-only sources are selectable.
Scripts returning separate Lua and manifest archives can tag each artifact with
`capability: "lua"` or `capability: "manifestFiles"`. The resolver preserves that
scope through nested archives; a manifest archive's bundled Lua cannot replace
the requested Lua. Untagged complete archives remain valid, while multiple
unscoped Lua configurations for one game are rejected as ambiguous.

`ContentResolver` prepares and validates source artifacts, merges manifest pins
and constructs final Lua without executing it. `ContentImportService` previews
targets, backs up and stages changes, commits the bundle, rolls back failures
and reconciles the affected AppID for pure Lua bundles. Bundles containing
manifest files retain the full library scan. Local drag-and-drop uses the same path with one
transaction per detected game. Manifest request monitoring remains an optional
log-based supplement rather than download-failure recovery.

Manifest monitoring and the core's loopback Lua bridge use the same request-code
resolver. Code-capable JS sources receive the requested AppID, DepotID and exact
decimal GID. Custom HTTP and script proxy modes require the application to remain
running; the core can fall back to its built-in providers when the bridge fails.
The metadata channel editor writes the core's `[remote].url_template` as well as
the client download preferences. `KernelConfig` edits individual TOML expressions
using a parser, retaining other keys, comments and line endings.

Cloud save rows distinguish the folder-provider repository, the native cache at
`Steam/cloud_redirect/storage`, and remote repository objects. Row backups and
deletions carry account and location scope. Direct exports preserve CloudRedirect
objects; native cache files are not directly uploaded as a remote repository.
The plugin inside Steam owns automatic game synchronization. Explicit single-game
pulls invoke its exported CLI in `cloud_sync_worker.exe`; Flutter never loads the
hook DLL into its own process. `CloudWorker` owns capability probes, native CLI
commands and 760 operations, including their startup, cancellation and shutdown.
Results use dedicated files so Steam runtime output cannot corrupt the JSON
channel. Plugin install/update and
configuration enable/disable are separate actions; configuration state is never
presented as proof of a successful native load or synchronization. Achievement
and playtime sync are separately configured and ordinary storage changes preserve
their existing values.

Cloud storage profiles have stable IDs and independent DPAPI credential files in
`%APPDATA%/CloudRedirect/profiles`. The active native target and the target being
browsed are separate. Activation writes native `provider`, `token_path`,
`token_paths` and (for folder storage) `sync_path`; an existing native configuration
is retained as a profile when the user switches away from it. Configuration
snapshots precede activation. OAuth authorization and read/write probes operate
on form drafts, and saving a new profile does not activate it.

The browser groups by account and AppID. Initial refresh lists only account/game
directories; recursive file inventory is loaded in a detail sheet. Status reads
do not replace save lists, and failed remote refreshes preserve the last results.
The page uses configuration/restart/core-file states without claiming a verified
runtime hook. Repository manifest comparison is distinct from sync confirmation.

Backup manifests bind remote/folder operations to a profile, provider and target
fingerprint, record account/location scope and SHA-256 file checksums, and retain
notes, pinned state, reason and verification time. Restore validates the entire
backup before writing, snapshots existing destinations, stages local directories,
and rolls back partially applied targets on failure. Remote rollback can itself
fail when the provider is unavailable; the complete local snapshot remains for
recovery. S3 deletion enumerates keys rather than treating DELETE as a prefix
operation. Retention is an explicit, previewed per-game count/size cleanup that
excludes pinned backups. Successful local restores remove transient adjacent
rollback directories; pre-restore copies remain in managed backup history.

The native pull worker rejects a running Steam process. The client snapshots the
local game cache, requires the CLI's success/drained receipt, checks persisted
change numbers and verifies downloaded files against remote manifest SHA-1/size.
A failed or cancelled pull restores the cache snapshot. This confirms core/cache
synchronization, not game-level save loading. Workers pass the service's explicit
configuration directory through `CLOUDREDIRECT_CONFIG_DIR`; without an override,
the DLL CLI uses the Windows roaming configuration path. Pulls are restricted to
the active native storage profile.

The built-in `cloud760_tool.exe` is compiled independently from
`native/cloud760_tool`; its MIT notice is carried in the installation. 760 calls
follow Flutter → worker → helper. The worker starts the application-owned helper
in a kill-on-close Windows Job, without loading a plugin. Plugin API/CLI calls
remain a separate client-to-plugin path; the plugin never launches the helper.
The helper binds and verifies AppID 760 before acquiring RemoteStorage. It uses
the running, signed-in Steam session; ordinary single-game pulls retain the
requirement to close Steam.

Standalone 760 management is available independently of the plugin. The
`provider-info steam760` CLI controls the native synchronization storage option.
Probes run in short-lived workers after deployment, path changes or file changes.
Losing support cancels native plugin session operations; standalone management
continues. The configured provider remains unchanged until the user switches it.
Updates are blocked when an active `steam760` provider would lose support.
The helper verifies cloud deletions against the server inventory. Achievement
and playtime synchronization remain part of the plugin's metadata provider.

Achievement synchronization uses the plugin's common statistics layer. The
`achievement_sync_mode` setting selects the format for future uploads: account
JSON or per-game `stats.bin` containing statistics, achievement unlocks and any
definitions available on the source device. The account JSON records each game's
uploaded format; downloads follow that record independently of the local upload
setting. After a game's binary upload succeeds, its JSON record switches to
binary and removes its inline statistics and achievements, preserving playtime.
Games outside that upload remain unchanged. Both formats merge unlocked
achievements; playtime retains its per-device merge rules. The common layer
chooses logical metadata paths, while each provider owns the physical layout.
Neither mode introduces a plugin-to-client or plugin-to-helper dependency.

Plugin updates use the selected GitHub or Gitee repository, preserving the
upstream default and a shortcut to the local Gitee fork. Release metadata, DLL
and checksum must belong to the selected source. Cache identity includes source,
tag and digest, and installed provenance includes the source, tag, path and
SHA256. The host keeps the DLL's independent updater disabled. See
[cloud saves](CLOUD_SAVES.md) for deployment and operation details.

UI strings live in ARB resources and use generated `AppLocalizations` members.
The generated supported locale list drives the application and language picker.

## Game patches

`GamePatchNavigationPage` is the patch entry from Tools and game details.
`GamePatchDownloadPage` switches between the game patch catalogue and OnlineFix;
the dedicated OnlineFix action opens that source directly. Local management groups
installed patches, downloaded packages and configuration scripts. Game selection
and search belong to the toolbar. The offline patch entry opens independently of
the installed Steam library. It provides a deployment form before installation
and a full-page editor for the installed game's actual configuration. Tool
release selection uses right-side sheets. Secondary menus retain
ticket credentials and Spacewar setup.
Patch uninstall warnings and the Lua
library context menu share `requestGameFileValidation`, which confirms the action
and calls `LibraryService.validateGameFiles` to request Steam's own validation.

The inventory distinguishes source (`catalog`, `onlineFix`, `local`), patch
purpose, stable `resourceId` and content-version ID. The content version includes
the archive's SHA-256; the resource ID does not. New content for the same resource
can update one installation, while a repeat installation of the same content and
mapping is a no-op. Catalogue resource identities include AppID, purpose and
suffix, so separate catalogue Builds remain separate resources. Local imports
derive their resource identity from a hash of the normalized, case-insensitive
absolute source path. Only the hash is stored: identical filenames in different
directories are separate resources, and reimporting changed content from the
same path retains its resource identity.

Each acquisition receives into an isolated temporary directory before publishing
an immutable, content-addressed archive. Inventory read/modify/write and archive
promotion are serialized across service instances without serializing network
transfers. Local imports copy the file into managed storage. OnlineFix records
retain the source link, instructions and archive password. Downloads from a
selected game bind to that game; general browsing leaves them unbound until the
user selects an installation target. The source's article title is not an AppID.
VBS/VNS remain configuration scripts and are not installed or run automatically.
Failed inventory registration retains the received file and supports retry with
the original metadata.

Game-specific OnlineFix searches resolve the canonical SteamCMD game name,
remove punctuation and normalize whitespace before searching. Successful
searches stop further case variants. The toolbar displays the resolved query;
late lookups do not replace manual edits. Download and install uses the existing
installation preview with the selected game, destination and executable choices.
Details first visit the game's upload directory with the site Referer to obtain
the guest cookie. Directory browsing and downloads retain that session and use
the parent or current directory Referer. Each file offers explicit download-only
and download-and-install actions.

`PatchTarget` fixes the AppID, installation directory and installed Build for a
plan. The page discards stale game-load results and disables installation without
a usable target. `prepareArchive` preserves complete package paths; an optional
explicit `archiveRoot` maps a selected package directory to the game root.
OnlineFix installation matches existing DLL/EXE paths to one shared package
mapping, locating existing game subdirectories and removing packaging wrappers.
Ambiguous or unmatched packages remain downloaded without changing the game. Known
target-Build mismatches are rejected. Unknown compatibility is shown in the
confirmation flow. The same immutable plan supplies both the preview and
execution; execution rechecks the Build, manifest, source archive and affected
file or snapshot digests before writing.

`.flsteamlua-patches.json` in the game root records the AppID, game Builds,
installation order, resource IDs and deployed file digests. New original-file
backups use adjacent `<file>.bak` paths, unique by Windows case-insensitive file
identity. An existing `.bak` supplies the first original and is never replaced
by another layer. Packages cannot write `.bak` destinations. Published v4 records
without the adjacent-backup flag continue reading their exact recorded original
snapshot for restore, without scanning or migrating installations. Each installation stores
its own deployed bytes as checksummed snapshots. Updating a resource includes
files removed by the newer version. Uninstalling a layer restores the latest
remaining owner from its snapshot, or restores the original file when no layer
remains. Successful final restore consumes its adjacent `.bak`; a backup remains
when external edits or a game Build change prevent safe restoration. It does not
reopen a downloaded archive or require its password. Local imports and downloaded
online patches share this installer and backup convention.

Operations and explicit `recover` share process-wide ownership of the normalized
game directory. Installation-list reads are read-only; they never recover an
active transaction. Pages invoke recovery when loading a game, and a recovery
failure blocks further mutations until it can be retried. Before changing game
files, a transaction persists its undo journal and deployed snapshots. Creating
an adjacent original backup and consuming one after restore are included in the
same undo journal as game writes. Reliable manifest replacement is the commit point. Failure or
cancellation before that point rolls back; cleanup failure afterwards reports
pending cleanup without undoing a committed installation.

Uninstall preserves files whose current digest differs from the installed
content, and files whose original backups are missing. A missing original does
not block restoring other files or removing unchanged patch additions. A changed game Build prevents old original bytes from replacing newer
game files; patch-added files are removed only while they still match the patch.
Results distinguish restored, removed, replayed and preserved files and retain
the Build-change signal even when nothing was restored. Steam file verification
is a separate follow-up for official files that cannot be restored safely.

The installable formats are ZIP, including password-protected ZIP, TAR, TAR.GZ,
TGZ, RAR and 7z. RAR and 7z use the bundled 7-Zip decoder, including encrypted
archives. The listing is validated before extraction into a temporary directory.
Multi-volume archives and executable installers are not offered
for direct installation. They may still be downloaded or imported and opened in
their containing directory. Retained format suffixes preserve multi-volume
identity after content-addressed renaming.

Offline patch deployment is implemented in Dart by `OfflinePatchService`.
Goldberg and Steamless are independent downloads from their upstream GitHub
release histories; neither tool is bundled. Packages are installed under
`data/offline-patch/tools/<tool>/`, with separate installation records. Replacing
a package overwrites that tool installation without retaining a tool backup.
Deployment choices in `data/offline-patch/deployment.json` are separate from the
replaceable packages.

`OfflinePatchConfig` holds the selected `regular`, `experimental`, or
`steamClient` build, account, language, and save-path choices. The deployment
form fills available game/account/language information automatically and permits
editing before application. The service validates PE architectures, installs
the selected Steam API DLLs or the Steam client loader, extracts Steam interface
names from the original DLLs, and writes the basic game configuration. It records
the deployed build/version, executable/launcher, binary digests, and actual
`steam_settings` locations as `OfflineGameInstallation` metadata. Progress and
output belong to `TaskCenter`.

The `regular` deployment is FlSteamLua's single-player preset. This is a product
mode restriction, not a claim that all upstream regular Goldberg binaries lack
LAN support. `GoldbergCapabilities` follows the game's installed build metadata:
the single-player preset keeps LAN and overlay categories visible but disabled
and locks the associated INI fields. Compatibility fields such as `offline`
remain editable. Raw text, dynamic entries, and storage Save use the same
capability checks; unchanged pre-existing restricted values are preserved.

`GoldbergGameSettingsService` reads and saves the game's actual `steam_settings`
files. The editor starts at the game's root and keeps the installed DLL/loader
parents available in the configuration-location selector. Each location has its
own profile; Save writes only dirty documents there. Raw text, original text,
and package example text remain separate so loading never deploys examples.
`GoldbergSettingsSchema` supplies package-derived INI metadata and JSON/TXT codecs.
`GoldbergGameSettingsPage` shares one draft between visual and raw modes, with
app-bar Save/Cancel, search, categories, file selection, and optional host tools.
Its host can embed the editor in the same route; returning, changing location,
or a host action that discards the editor confirms unsaved edits first.

The editor's explicit Generate action calls `GoldbergGameInfoService` through
`TaskCenter`. It uses the application's own Steam CM transport for AppInfo,
read-only statistics schema, inventory-definition digest, and PublishedFile
details. Official Steam HTTP endpoints supply inventory definitions, controller
VDFs, and achievement images. If the schema request fails, the collector may
read Steam's shared game-schema cache. It does not export player statistics,
achievement unlocks, or owned inventory. Application, DLC, achievements,
statistics, inventory, controllers, and images receive independent availability
reports; complete retrieval is not guaranteed.

The host supplies the selected configuration parent, game root, known installed
games, and the draft's account/language to `GoldbergLocalContext`. A read-only
adapter checks the matching Steam manifest for the installed build and explicitly
mounted branch, fills application paths only for verified installations, and
extracts interface versions from the original adjacent API DLL `.bak` files.
These local facts join the generated draft and receive their own availability
rows. Installed build metadata takes precedence over newer online branch data;
the latter's timestamp is omitted when it refers to a different build.

`GoldbergGenerationSession` stays attached to its task entry. The editor's
AppBar reopens an active session, while either task panel can reopen a running,
finished, failed, or cancelled report using the same future. Dismissing the sheet
does not cancel the task or stage the result twice. The running sheet uses shared
animated progress components, with stage ranges and completed-item counts.

`stageGeneratedInfo` merges available definitions into the selected location's
current draft, with existing values and unsaved edits taking precedence. The
controller codec produces action-set documents; referenced images remain in
`pendingAssets`. Generation writes no game files. Explicit Save writes dirty
documents and pending assets through the game's `.bak` transaction; its manifest
tracks managed paths and metadata rather than storing generated file contents.

The editor composes FlClash editor and map/list patterns. `CommonJsonEditor`
provides typed recursive JSON editing; `GoldbergTextEditor` maps leaderboard,
clan, key/value, and line formats onto shared rows and entry forms. INI forms
support explicit dynamic entries. Account, AppID, and language shortcuts stage
edits until Save. `LibraryService` reads the selected game's Steam manifest
language locally, preferring `UserConfig` to `MountedConfig`.

Local account records include the existing PNG/JPEG avatar path from Steam's
`config/avatarcache`, so the shared account selector displays the same cached
image as the account footer without requiring each caller to resolve it again.
The avatar action beside Goldberg's enable-avatar switch uses that selector.
Choosing an account stages only its image in the current profile; identity and
the enable switch remain independent. Save writes `account_avatar.png` or
`account_avatar.jpg` using the image format, removes competing avatar formats
through the same `.bak` transaction, and preserves the first original for restore.

`OfflinePatchBackupStore` preserves an existing file's first original in the
adjacent `<file>.bak` and retains that backup across redeployment. Its game-local
manifest tracks managed paths, original-existence flags, created directories,
and installation metadata; it does not store original file bytes. Restore
recovers originals and removes tracked additions. The managed package installer
uses the same adjacent-original convention, while retaining its own deployment
and recovery snapshots for layered patch operations.

Steamless is an explicit optional operation on the chosen game EXE, implemented
by `SteamlessService` invoking the independently installed `Steamless.CLI.exe`.
An options side sheet precedes execution. It edits a draft of the five official
CLI switches: keep `.bind`, keep DOS stub, realign sections, recalculate checksum,
and experimental features. Cancel leaves the saved preferences and game intact;
confirm persists the preferences and starts the task. It runs `--quiet` plus the
selected switches against a staged copy, validates `<input>.unpacked.exe`, and
replaces the game EXE through the same `.bak` transaction. It is not an automatic
deployment step and uses the same game Restore action as Goldberg deployment.

## Ticket credentials

Ticket application preserves the cached SteamID by default. The confirmation
side sheet shows the active Steam account, ticket owner, and cached authorization
identity separately. A mismatch between the last two produces a persistent
warning; a different active account never blocks import. Only the explicit
identity switch writes SteamID. Feedback confirms a verified credential write,
not game authorization.

Every application stores the previous AppTicket, ETicket, SteamID and their
absence states in a DPAPI-encrypted snapshot under `backups/tickets`. Lua files
containing matching stand-alone `setAppTicket`/`setETicket` statements are included
in that encrypted snapshot before those statements are removed. The preview
shows function names and line numbers without exposing ticket payloads. When Lua
cleanup is necessary and Steam is running, the same confirmation authorizes
closing Steam before cleanup and credential writes, preventing hot reload from
reinstating old tickets. Comments, strings, unrelated games, BOM and line endings
are preserved.

A failed write restores all values and Lua files changed by that transaction.
The restore action applies both tickets and SteamID together, including deletion
of originally absent values, and restores associated Lua only when its contents
still match the recorded before/after snapshot. Restoring creates a new encrypted
snapshot of the current set so it is reversible too.

## LAN transfer

`lan_transfer_engine.exe` owns discovery, trusted-device identity, manifest
parsing, chunk bitmaps, transfer scheduling and installation. Flutter keeps only
the existing session/peer presentation models and launches the engine over
inherited stdio. Official chunks use depot-manifest SHA-1 and are written
directly into same-volume staging files; existing installed chunks seed the
missing-block bitmap for delta transfers. No Steam process or Steam LAN protocol
is used.


## Steam client versions

`SteamVersionService` owns the version catalogue, package inventory, resumable
HTTP downloads and installation snapshots. Its tool page follows the existing
resource-browser pattern, with architecture filtering, searchable build IDs,
version details, history/settings forms and a single install confirmation.
Steam update controls remain exclusively in the existing settings page. Version
installation and restoration preserve Steam.cfg and never change those settings.

Official manifests come from `https://media.steampowered.com/client`. The parser
retains both parent packages and nested conditional branches, prefers the `.vz`
variant, and includes the verified bootstrap ZIP for executable extraction.
Package paths, length, SHA-256 and PE architecture are checked at input boundaries.
The tool does not distribute SteamVault's executable or bundled Steam binaries.

Wayback defaults to `https://web.archive.org`. The user can set a custom HTTPS
base for CDX history, manifest replay and historical package replay. There is
one configured archive endpoint; an archive error is surfaced without changing
hosts. Package downloads try Valve's CDN and then the configured archive for
historical objects no longer on the CDN.

`assets/steam_versions/catalog.json` seeds 59 known historical choices offline.
`data/steam-client-versions.json` merges seed metadata, parsed manifests, newly
discovered archive snapshots and snapshot-to-build mappings. Refresh version
library fetches the latest official manifests and both architectures' CDX indexes;
it never requires a new application release to discover new client versions.
Index entries without build metadata are labelled as dated snapshots until a
selected manifest supplies the real build number. Duplicate snapshots collapse
by architecture/build after resolution, and those mappings persist across runs.

`cache/steam-client-history/index` caches architecture/date query results for
24 hours; the primary refresh reuses this cache. The history form offers a force
index refresh. Opening a historical detail resolves only that selected manifest,
and successful manifest results are cached indefinitely. gzip archive payloads
are decoded before KeyValues validation. No startup network scan is needed to
show historical choices. The page uses one CustomScrollView; its empty/search
state fills the remaining sliver area with NullStatus.scrollable disabled.

Downloads retain partial files and validate resumed Content-Range responses.
Installation verifies every package, extracts steam.exe from its matching ZIP,
and runs Steam's updater against a loopback allowlist server in a temporary
client directory. The server aliases win32/win64 manifest requests for old-client
installation. The selected manifest plus the actual `.installed` file index,
indexed file sizes and bootstrap exit are checked before promotion. `.installed`
is a line-based file inventory, not KeyValues; it identifies which manifest is
active when multiple architectures remain in the package folder.

Only staged client files and obsolete paths named by the old installed inventory
are changed. Games, userdata, config/Lua, ssfn files, registry.vdf and known core/
cloud plugin paths are excluded. Before promotion, the snapshot stores old bytes,
checksums and absent-file states. Failed promotion rolls back the whole set;
manual restore first snapshots the current state. A stopped-Steam check is
repeated after staging and after backup. Native bootstrap execution and actual
upgrade/downgrade behavior are not established by the injected fixture tests.
