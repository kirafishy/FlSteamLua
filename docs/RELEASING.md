# Releasing

## Version contract

`pubspec.yaml`, the default `appVersion` in `lib/core/app_release.dart`,
`CHANGELOG.md` and the annotated Git tag must use the same
version:

- `pubspec.yaml`: `version: 0.2.0+2`
- `CHANGELOG.md`: `## [0.2.0] - YYYY-MM-DD`
- Git tag: `v0.2.0`

The build passes `APP_VERSION` into Flutter. The client checks the fixed Gitee
repository `LoyDgIk/FlSteamLua` by default. Settings → About allows switching
to `loydgik001/FlSteamLua` on GitHub. Repository owners and paths are not
user-configurable for application updates. Kernel repositories are configured
separately.

## Release-note scope

Verify the preceding published stable tag and compare its tree with the final
release tree. Write the net user-visible changes, following
[the release-note rules](../.agent/rules/release-notes.md). A feature introduced after that tag is one addition, including all of its
development-stage fixes and refinements; only defects in previously shipped
behavior belong under Fixed. Keep Chinese and English notes equivalent and use
the same version section from `CHANGELOG.md` for the bundled notes and both
release destinations.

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

The GitHub project repository is `https://github.com/loydgik001/FlSteamLua`.
Keep Gitee release pushes directed to the `gitee` remote; GitHub updates can be
pushed explicitly to a separate `github` remote.

## Local verification

```powershell
./scripts/get-release-notes.ps1 -Version 0.2.0
./scripts/build-release.ps1
```

`dist` receives the installer, portable ZIP, corresponding source ZIP and
SHA-256 sidecars.

Release builds run the high-signal file list in `scripts/release-tests.txt`
through `scripts/test-flutter.ps1`. Application tests run from the repository
root; Prism and Flapp tests run from their own packages, with their package
dependencies and analysis checked first. The manifest uses repository-relative
test paths for all three scopes.

Run `./scripts/test-flutter.ps1` for the scoped Flutter checks without packaging,
or `./scripts/test-flutter.ps1 -FullTests` for all application and UI package
tests. `./scripts/build-release.ps1 -FullTests` uses the same complete scope
during packaging.

### Set the test scope for every release

Before creating each release tag, rebuild `scripts/release-tests.txt` for that
release. Compare the release changes with the preceding published stable tag,
then include only the tests that cover changed behavior and the contracts those
changes can affect. Keep the release-version/changelog test because it checks
the version being tagged. Remove files that were included only for an earlier
release; do not append to or carry forward a growing historical test list.

Review the resulting list with the release diff before tagging. The same list is
used by the local release build and the GitHub release workflow, so the tag
records that release's test scope. Broaden the list only when the current diff
has a concrete impact on those additional areas. For a deliberately full local
regression run, use `-FullTests` separately; it does not redefine the scoped
tests for the release tag.

## One-command Gitee release

Use PowerShell 7 with Flutter, Dart, Go, Git, Visual Studio C++ and Inno Setup
available, as required by `build-release.ps1`.

Set up API authentication once. Create a repository-level token at
[Gitee personal tokens](https://gitee.com/profile/personal_access_tokens), select
only this repository and the `projects` scope, then run:

```powershell
pwsh -File ./scripts/set-gitee-token.ps1
```

The prompt hides the token. The script checks repository write access and saves
it with Windows DPAPI under
`%LOCALAPPDATA%/FlSteamLua/publishing/LoyDgIk-FlSteamLua.credential.xml`.
It is outside the checkout and can only be decrypted by this Windows user on
this machine. Re-run setup to replace an expired or revoked token.
`GITEE_ACCESS_TOKEN` can also be supplied by the calling environment and takes
precedence over the saved credential.

Update the version and changelog, review the working tree, then publish:

```powershell
pwsh -File ./scripts/release-gitee.ps1 -Commit
```

`-Commit` includes all current tracked and untracked, non-ignored changes in the
release commit. Omit it if the changes have already been committed. Use
`-CommitMessage '...'` for a custom message. The version is read from
`pubspec.yaml`; an optional `-Version` must match it.

The command checks authentication and the Gitee branch, runs the existing local
build/checks, verifies all three packages and their SHA-256 sidecars, commits
when requested, atomically pushes the current branch and annotated tag, and
publishes the changelog and six attachments through the API. No browser or
Gitee Go pipeline is used for subsequent releases.

If an upload is interrupted, resume the same release without rebuilding:

```powershell
pwsh -File ./scripts/release-gitee.ps1 -SkipBuild
```

Resume verifies the local checksums and that the corresponding source archive
matches the checkout. Existing tags must point to the current commit. Uploaded
files are retained; missing attachments are uploaded. A conflicting size or
checksum stops publication instead of replacing an existing release artifact.
`-SkipChecks` is for a build whose required checks have already passed locally;
the default runs the release checks.

## Individual steps

Commit the version and changelog changes and push the branch to Gitee, then run:

```powershell
./scripts/tag-release.ps1 -Version 0.2.0
./scripts/get-release-notes.ps1 -Version 0.2.0 -OutputPath dist/release-notes.md
./scripts/publish-gitee-release.ps1 -Tag v0.2.0 -NotesPath dist/release-notes.md -Files 'dist/FlSteamLua-0.2.0-*'
```

The tag script refuses a dirty tree, a mismatched version, an existing tag or a
missing changelog section. It creates the annotated tag and pushes it to
`gitee` by default; non-Gitee push destinations are rejected.

The publisher uses the same saved credential or `GITEE_ACCESS_TOKEN` as the
one-command entry point. Git SSH authentication and the API token serve
different purposes.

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
