# Windows development and debugging

[中文](DEBUGGING.md)

This guide covers the Windows development environment, debugging entry point and common checks for FlSteamLua. Run commands from the repository root.

## Environment

The project uses a complete official Flutter SDK pinned to the same revision as the [Windows release workflow](../.github/workflows/release.yml):

| Component | Version or requirement |
| --- | --- |
| Flutter | `3.51.0-1.0.pre-702` |
| Framework commit | `340a150332b6239c4f92e815913ec5248fc5aa49` |
| Dart | `3.15.0-235.0.dev` |
| Operating system | Windows 10/11 x64 |
| Native toolchain | Visual Studio 2022 Desktop development with C++, Windows SDK and CMake |
| LAN engine | Go 1.25 |

Clone the official SDK, check out the pinned commit and create a `.flutter-sdk` junction. Replace the example SDK path with your local location:

```powershell
$flutterSdk = 'D:\SDK\flutter'
git clone -c core.longpaths=true https://github.com/flutter/flutter.git $flutterSdk
git -C $flutterSdk checkout --detach 340a150332b6239c4f92e815913ec5248fc5aa49
New-Item -ItemType Junction -Path '.flutter-sdk' -Target $flutterSdk | Out-Null
.\.flutter-sdk\bin\flutter.bat pub get
```

Project scripts and VS Code use this junction. They do not require changing the global Flutter installation, PATH or another project's SDK. The Windows runner uses this SDK's default rendering backend.

## Starting and reloading

```powershell
./scripts/debug-windows.ps1
```

The script runs `lib/main.dart` as a Windows Debug application and prints its Dart Tooling Daemon (DTD) address. Keep the terminal open; press `r` for hot reload, `R` for hot restart and `q` to exit. The application is single-instance, so close an existing Release instance normally before starting Debug.

With the Dart/Flutter extensions installed in VS Code, select `FlSteamLua Windows Debug` and press F5. Workspace settings and new integrated terminals use `.flutter-sdk`. Other Dart debugging clients can use the printed DTD URI; it expires when the debug process exits.

The debugging entry uses existing application configuration and data. Its script sets process-local TEMP, TMP and PATH, restoring them on exit. Debug temporary files are stored under `.temp/windows-debug`.

## Analysis, tests and builds

Analyze the application:

```powershell
.\.flutter-sdk\bin\dart.bat analyze --fatal-infos
```

Analyze local UI packages from their own directories. Select tests for affected core logic and behavior; wording or simple style changes usually need no dedicated test. `scripts/test-flutter.ps1` accepts a UTF-8 manifest with one repository-relative test path per line, covering application, Prism and Flapp test directories:

```powershell
./scripts/test-flutter.ps1 -ManifestPath .temp/selected-tests.txt
```

Create the manifest first and list the existing tests you need. Use `-FullTests` when a complete regression run is required. Package tests run in their owning package; application analysis does not establish analysis of dependency implementations.

Build the Windows installer, portable package and source archive through:

```powershell
./scripts/build-release.ps1
```

See the [release guide](RELEASING.en.md) for Inno Setup, version conventions and artifacts. Use [optional visual validation](VISUAL_VALIDATION.en.md) when rendering, animation or native interaction needs observation. Debug, Release and visual-scenario builds share Windows output directories and must run serially.
