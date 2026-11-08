# Releasing

## Version contract

`pubspec.yaml`, `CHANGELOG.md` and the annotated Git tag must use the same
version:

- `pubspec.yaml`: `version: 0.2.0+2`
- `CHANGELOG.md`: `## [0.2.0] - YYYY-MM-DD`
- Git tag: `v0.2.0`

The build passes `APP_VERSION` into Flutter. The client uses the fixed
`LoyDgIk/FlSteamLua` repository on Gitee by default. Settings → About allows
switching to GitHub. Repository owners and paths are not user-configurable for
application updates. Kernel repositories are configured separately.

## Git remote

Development and release pushes go to Gitee:

```powershell
git remote add gitee git@gitee.com:LoyDgIk/FlSteamLua.git
git config remote.pushDefault gitee
git push -u gitee master
```

An existing GitHub remote may remain for fetching. To send an explicit
`git push origin` to Gitee as well, set its push URL:

```powershell
git remote set-url --push origin git@gitee.com:LoyDgIk/FlSteamLua.git
```

## Local verification

```powershell
./scripts/get-release-notes.ps1 -Version 0.2.0
./scripts/build-release.ps1
```

`dist` receives the installer, portable ZIP, corresponding source ZIP and
SHA-256 sidecars.

Release builds run the high-signal file list in `scripts/release-tests.txt`
instead of the complete UI-heavy suite. Presentation-only tests are kept out of
the release path; run `./scripts/build-release.ps1 -FullTests` when a complete
local regression run is required.

## Tag and publish

Commit the version and changelog changes and push the branch to Gitee, then run:

```powershell
./scripts/tag-release.ps1 -Version 0.2.0
./scripts/get-release-notes.ps1 -Version 0.2.0 -OutputPath dist/release-notes.md
./scripts/publish-gitee-release.ps1 -Tag v0.2.0 -NotesPath dist/release-notes.md -Files 'dist/FlSteamLua-0.2.0-*'
```

The tag script refuses a dirty tree, a mismatched version, an existing tag or a
missing changelog section. It creates the annotated tag and pushes it to
`gitee` by default; non-Gitee push destinations are rejected.

The publisher requires PowerShell 7 and a `GITEE_ACCESS_TOKEN` environment
variable with repository access. Keep the token outside source files and Git
configuration. Git authentication and this API token serve different purposes.

The publisher checks that the tag exists on Gitee, creates its release and
uploads attachments. Running it again uploads missing attachments without
deleting existing files. It uses the [official release and attachment API](https://gitee.com/api/v5/swagger).

Pushing to Gitee does not run `.github/workflows/release.yml`; use the local build
and publisher above. The existing GitHub workflow applies only to GitHub pushes.

## Client behavior

Gitee checks request the release list in descending order and skip prereleases.
GitHub checks use the latest stable release endpoint. Gitee's generated source
archives are excluded from installable assets. Downloads prefer the Windows x64
setup executable, then the portable ZIP, and require a SHA-256 digest from asset
metadata or the matching `.sha256` attachment.

Gitee requests use the original API and download URLs even when a GitHub mirror
is selected. A failed request does not silently change the selected platform.
