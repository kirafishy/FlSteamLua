# Data Management

The Settings page opens a shared data-management page that reports the size and
file count of each application-owned directory:

- `cache`: cover images, key-subscription metadata and other disposable files.
- `backups`: Lua, cloud-save, kernel and other recoverable backups.
- `downloads`: downloaded trainers, online fixes, updates and generated files.
- `logs`: diagnostic and runtime logs.
- `data`: application state, including content-source configuration and the LAN
  transfer engine state.

The page provides one base path for application-owned files, including the
directories above and root-level tool packages. Changing it starts a migration
task. Existing files are copied before the new path is committed; cancellation
or a failed copy leaves the original data in place. Runtime services are paused
for the move and resumed against the selected path.
The migration runs as an exclusive task so new downloads and other tasks cannot
write into the old directory during the copy.

The location is stored under `storageBasePath` in `settings.json`. That settings
file stays in the default application directory so the next launch can locate
the selected base path. Per-directory overrides are no longer read or written.
`AppPaths` resolves application-relative paths against the single base path.
Lua, Steam installations, game directories and external CloudRedirect settings
remain managed by their own features.

The application-directory entry and each storage-category button open their
current directories. The former separate application-folders tool is now part
of this page.

Clearing the cache removes the configured cache directory, key-cache memory,
Flutter's image cache and LAN transfer chunk caches. Backups, downloads,
settings and save data are retained.

## Game patch storage

Download inventory, downloaded content and installed recovery data are stored
separately:

| Location | Contents and lifetime |
| --- | --- |
| `data/patch-downloads.json` | Source, stable resource ID, content-version ID, optional game binding, SHA-256, size, instructions, password and managed relative archive path. |
| `downloads/patches/archives/` | Immutable content-addressed packages and configuration scripts. Identical content can share one file; removing its last inventory reference deletes that download. |
| `<game>/.flsteamlua-patches.json` | Installed resources, game Builds, layer order, file identities and digests, and relative original-backup/deployment-snapshot references. |
| `<game>/<relative-file>.bak` | First original bytes shared by installed layers. Existing backups are retained; the final successful restore consumes the corresponding backup. |
| `backups/patches/<game-directory-id>/originals/` | Original snapshots already referenced by published v4 installation records. These recorded paths remain readable for restore; new installations do not place originals here. |
| `backups/patches/<game-directory-id>/deployments/` | Checksummed copies of the bytes actually deployed by each installation. Uninstall replays these snapshots rather than extracting a downloaded archive. |
| `backups/patches/<game-directory-id>/transactions/` | Undo bytes and journals used for explicit recovery or pending committed cleanup. |

Importing a local file copies it into managed downloads before registration.
The inventory does not retain the original absolute import path: its normalized,
case-insensitive value contributes only to a hashed resource identity. Moving
that original file does not break the managed package. Importing a changed file
from the same original path creates a new content version of that resource;
importing a same-named file from another path creates a separate resource.

The local patch page accepts multiple files from the import picker or a desktop
drop. It imports them in order and binds them to the game's page when a game is
selected. A covered library page stops accepting drops while the patch page is
open. Importing registers the packages; installation remains a separate action.

An installed package containing `OnlineFix.ini` exposes a configuration action,
including packages imported locally. Its grouped editor preserves other INI
fields and comments. The language override has an independent switch: disabling
it comments the selected value, and enabling it restores that value. The language
menu includes `schinese` and `tchinese`, with manual code entry also available.

OnlineFix imports retain their source URL, original instructions and the source's
archive password in inventory metadata. This metadata is ordinary JSON, not a
credential vault. New OnlineFix downloads are pending explicit game binding.
Unsupported package formats remain manageable downloads; a successful download
does not establish that a package can be installed.

Archive paths resolve through the current downloads location. Deployment
snapshots, transaction journals and original snapshots from existing v4 records
resolve through the current backups location, so moving those storage categories
preserves their relative references. New original backups stay beside their game
files as `<file>.bak`; installing or repairing another layer does not overwrite
them. Packages containing `.bak` destinations are rejected during preparation.
Deleting a download through the patch page does not remove installed snapshots
or original backups. If an original backup is missing, uninstall preserves only
that current file and continues restoring other originals and removing unchanged
patch additions. The result reports an incomplete restore. That file's restore
action is unavailable until an original is available; configuration editing and
reapplying deployed bytes remain independent. Altered restore sources and broken
transaction recovery data are still reported before the affected writes.

Local imports and downloaded online patches use the same installer. Removing a
layer replays the remaining owner's deployed snapshot; removing the final layer
restores its adjacent original and consumes that `.bak`, or removes an unchanged
patch-added file. External edits and files from a changed game Build remain
preserved, together with any original backup that could not be restored safely.
Existing v4 records restore only the exact original snapshot they already name;
the installer neither scans for unrelated backups nor migrates old installations.

Recovery is an explicit game operation, not a side effect of reading the installed
list. Keep failed recovery journals and backups until recovery succeeds. A
successful manifest replacement commits an operation; a later cleanup failure
retains committed game state and leaves work for the next recovery pass.

## Offline patch packages, configuration, and backups

Official Goldberg and Steamless release packages are downloaded independently.
They are installed in `data/offline-patch/tools/goldberg/` and
`data/offline-patch/tools/steamless/`, with version records in
`installed-goldberg.json` and `installed-steamless.json` under the same data root.
Changing a package version replaces only its tool directory, without a tool
backup. `data/offline-patch/deployment.json` stores the deployment defaults
separately: build, language, account name, Steam64, and optional Steam save path.
The deployment form fills available basic information from the selected game
and local account before the user applies it.

Game-specific Goldberg files live in the deployed `steam_settings` directories
beside the corresponding Steam API DLLs or Steam client loader. The game-local
`.flsteamlua-offline-patch.json` records those actual locations together with
build/version, executable/launcher paths, deployed files, and binary digests.
The editor defaults to the game-root profile and lists the recorded DLL/loader
parents as other configuration locations. Each location is saved independently.
Saving one profile does not copy its
configuration into other DLL directories.

Feature categories and document selectors use business names; menu subtitles
retain file paths. Localized document/field information and a format-and-editing
side sheet expose syntax and examples on demand. Viewing help does not change
the draft or copy examples into the game. `GoldbergGameSettingsService` keeps
original text, editable text, and package template text separately. Opening the
editor creates no missing files. Visual and raw editing update one in-memory
draft, and Save validates and writes only changed files at the selected location.
Cancel, return, changing location, and host actions that replace the editor
confirm unsaved changes first. The editors preserve unedited INI comments/keys,
JSON value types and unknown properties, and untouched TXT entries.

Generate collects definitions through the application's read-only Steam CM
schema, inventory-digest, AppInfo, and PublishedFile APIs, with official Steam
HTTP downloads for definition archives, controller VDFs, and images. When the
online schema is unavailable, it may read
`<Steam>/appcache/stats/UserGameStatsSchema_<appid>.bin`, checking its AppID.
This shared schema cache contains definitions; user statistics, unlock state,
and owned inventory are not exported. Each information category reports its own
complete, partial, unavailable, or empty result, including cached-schema use.
Obtaining every category is not guaranteed.

Generation also reads the matching installed game's manifest for its build and
explicitly mounted branch. Known installation directories supply application
paths; only related DLCs with their own verified installation are added. Account
and language values come from the current draft and available local choices.
Interface versions are extracted only from original Steam API `.bak` files next
to the selected configuration parent. The deployed emulator DLL is never used as
the game's interface source. These reads create no files or backups.

Generation progress and its result stay with the in-memory task entry until
completed tasks are cleared or the application exits. Closing the report sheet
does not stop generation. Clicking that task reopens the same progress or result;
clicking the editor's Generate action during a running request also reopens it.
Reopening a report does not fetch or merge again.

Generated documents merge into the currently selected location's in-memory
profile. Existing values, comments, and unsaved edits take precedence; missing
definitions are added. Controller action-set files remain draft documents, and
referenced achievement-image bytes remain in `pendingAssets`. Cancelling before
the result is staged leaves the draft unchanged. Only explicit Save writes these
documents and images, using the same adjacent `.bak` transaction as other game
configuration edits. The game manifest tracks paths and original-existence
flags, not document or image contents, so Restore can recover replaced files
and remove tracked additions without copying settings to other locations.

The game's recorded build selects `GoldbergCapabilities`. FlSteamLua's regular
single-player preset disables LAN/overlay categories and related fields while
retaining existing unsupported values. The same check rejects restricted-value
changes through raw editing, dynamic entry creation, or storage Save before any
dirty file is written. It does not describe every upstream regular binary's
capabilities; compatibility choices such as `offline` remain editable.

Account, AppID, and language shortcuts stage changes until Save. Account names
and Steam64 values come from Steam's `loginusers.vdf`, and the selected game
provides its AppID. Language choices use deployment defaults or the game's
`appmanifest_<appid>.acf`, preferring `UserConfig.language` to
`MountedConfig.language`. Language-source shortcuts appear in the existing
selection menu with their actual language codes.

The shared account selector receives each account's actual cached PNG/JPEG path
from `<Steam>/config/avatarcache/`. An absent cache retains the shared missing-image
fallback. Selecting an avatar for Goldberg only stages that image in the current
profile; it changes neither the configured identity nor the enable-avatar switch.
Saving writes the selected image as `account_avatar.png` or `account_avatar.jpg`
under that profile's `steam_settings`, and backs up/removes competing formats so
an older PNG cannot hide a newly selected JPEG. The same `.bak` restore recovers
replaced avatars or removes an avatar added by this operation.

`OfflinePatchBackupStore` uses adjacent `<original>.bak` files. The first change
to an existing managed file creates its backup if none exists; redeployment
preserves that first backup. The manifest records managed paths, whether each
file existed originally, created directories, and deployment metadata. It stores
no original bytes. Transaction rollback uses temporary in-memory before-images;
successful Restore copies back `.bak` originals, removes tracked additions and
empty created directories, then removes the consumed backups and manifest.
Existing Steam API backups and applicable EXE backups can also be discovered
for restoration. Unrelated `.bak` files are not a general recursive restore list.

Steamless options are stored separately in `data/offline-patch/steamless.json`.
Opening or cancelling the options side sheet changes no saved preference or game
file. Confirming starts the manual task with the chosen five CLI options; the
default retains `.bind`. The official standalone CLI processes a temporary copy; a valid
`<input>.unpacked.exe` is applied through the same backup transaction. Goldberg
deployment and Steamless therefore share the game Restore action and preserve
the original EXE in its first adjacent `.bak`. These backups remain separate
from FlSteamLua's managed online-patch snapshots and backup storage category.
