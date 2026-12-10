# Third-party notices

[中文](THIRD-PARTY-NOTICES.md)

FlSteamLua is a modified Flutter desktop project distributed under GNU GPL
version 3. Its UI and business implementation have distinct upstream sources.
The original authors retain ownership of their work. This project is not an
official release of either upstream project.

## FlClash UI

- Source: https://github.com/concord-net/FlClash
- Current FlClash reference: `deba70d80d2af509171f9c6465de9d14719f0399`, with Prism UI at `cae9a43572bddb9b20b9350ef7fde3f434a758c7`. Earlier Flapp adaptations retain `7fd417fb9a9a277c6a9339a8ac87f907df7c25f7` in their file notices.
- License: GNU GPL version 3; full text is in `LICENSE` and
  `assets/licenses/FlClash-GPL-3.0.txt`.
- Attribution: chen08209 and the FlClash contributors.
- Adapted material: upstream sidebar, cards, grouped rows, shape, surface,
  typography, popup and context menus, spring dialogs, liquid-glass rendering,
  custom container/page transition renderers, drag-back, theme cross-fade,
  theme preview, color palette, tools-page settings structure, theme view and
  font-selection sheet, status-message feedback manager, dialog facade and
  license browser.
  File mappings and SDK adaptations are recorded in `docs/UPSTREAMS.en.md`.
- Changes: the complete Prism UI package is vendored, with application extensions in Flapp and Steam data supplied by application services.
  The Clash engine and VPN/proxy business implementation are not included.
- Unmodified fonts: JetBrains Mono (SIL OFL 1.1) and Twemoji Mozilla
  (the upstream license describes Apache 2.0 code and CC BY 4.0 artwork).
  Full notices are retained under `assets/fonts` and available in-app.

## Fluent-Steam-Lua

- Source: https://github.com/huanyuejue/Fluent-Steam-Lua
- Baseline: local source at `aeec310a536506304bdd16420bbe1601595abad3`, together
  with the local functional changes explicitly used during the Dart rewrite.
- Copyright (c) 2024 SteamLuaManager.
- License: zlib; the unaltered notice is included in
  `assets/licenses/Fluent-Steam-Lua-zlib.txt`.
- Usage: functional reference and any adapted source material for the Steam
  library, Lua, achievements, manifests, cloud-save and utility workflows.
- This is a modified Dart implementation; the original WPF application is not
  included or represented as the work of the new project.

## SteamAchievementManager

- Source: https://github.com/gibbed/SteamAchievementManager
- Copyright (c) 2024 Rick (rick 'at' gibbed 'dot' us).
- License: zlib; full text is in
  `assets/licenses/SteamAchievementManager-zlib.txt`.
- Usage: reference for native Steam achievement interfaces. The SAM GUI and
  its C# runtime are not included in the Flutter UI.

## SteamKit2

- Source: https://github.com/SteamRE/SteamKit
- License: GNU Lesser General Public License version 2.1; upstream text is
  retained in `assets/licenses/SteamKit2-LGPL-2.1.txt`.
- Usage: reference for the Dart Steam protocol implementation. SteamKit2 is
  not shipped as a .NET executable or assembly. See the protocol implementation
  source and upstream record for the actual adapted protocol material.

## miniz

- Source: https://github.com/richgel999/miniz
- Version: 3.1.0, copied from CloudRedirect's vendored sources.
- Copyright 2013-2014 RAD Game Tools and Valve Software; copyright 2010-2014
  Rich Geldreich and Tenacious Software LLC; copyright 2016 Martin Raiber.
- License: MIT; the full notice is retained in
  `native/cloud760_tool/third_party/miniz/LICENSE` and installed at
  `data/licenses/cloud760_tool/miniz/LICENSE`.
- Usage: in-memory decompression of Steam Cloud's ZIP transport wrapper in
  the bundled `cloud760_tool.exe`.

## 7-Zip

- Source and releases: https://www.7-zip.org/download.html
- Version: 26.06, official Windows x64 `7z.exe` and `7z.dll`, unmodified.
- Copyright (C) 1999-2026 Igor Pavlov.
- Licenses: GNU LGPL version 2.1 or later, with the BSD notices and unRAR
  decompression restriction listed in the original `License.txt`.
- Usage: a separate command-line process for listing and extracting patch
  archives, including RAR and password-protected 7z archives.
- Original notices, the full LGPL 2.1 text, upstream readme and distribution
  source information are retained under `native/patch_archive/third_party/7zip`
  and installed alongside the tool at `data/tools/7zip`.

## CodeForge

- Source: https://pub.dev/packages/code_forge/versions/9.10.0
- Copyright (c) 2025 Athul A S.
- License: MIT; the full notice is retained in `third_party/code_forge/LICENSE`
  and included in Flutter's generated license registry.
- Usage: the shared Lua, content-source and subscription-script code editor.
- The vendored source, assets and package manifest are included in the source
  archive. Local SDK and focus-animation changes are recorded in
  `third_party/code_forge/PATCHES.md`.

## Markdown rendering

- Source: https://github.com/foresightmobile/flutter_markdown_plus and https://github.com/dart-lang/markdown
- Licenses: BSD 3-Clause. Package license texts are included in Flutter's generated license registry and the in-app license browser.
- Usage: GitHub-flavored Markdown rendering for application and kernel release notes.

## Go runtime

- Source: https://go.dev/
- Copyright (c) 2009 The Go Authors.
- License: BSD 3-Clause; the notice is included in
  `assets/licenses/Go-BSD-3-Clause.txt`.
- Usage: the standalone `lan_transfer_engine.exe` contains the Go runtime and
  standard library. FlSteamLua's Go transport implementation is original code
  and does not interoperate with Steam's private LAN content protocol.

## LZ4 for Go

- Source: https://github.com/pierrec/lz4
- Go module: `github.com/pierrec/lz4/v4`, version `v4.1.35`, pinned in
  `native/lan_transfer_engine/go.mod` and `go.sum`.
- Copyright (c) 2015, Pierre Curto.
- License: BSD 3-Clause; the unmodified notice is retained in
  `assets/licenses/LZ4-Go-BSD-3-Clause.txt` and the in-app license browser.
- Usage: optional independent-block compression and bounded decompression in
  `lan_transfer_engine.exe`. Encoded blocks are prepared before each recipient's
  separate TLS encryption. Zstandard is not a runtime dependency.

## CloudRedirect

- Source: https://github.com/huanyuejue/CloudRedirect (preserved upstream fork).
- Copyright (c) 2026 Selectively11.
- License: MIT; the full notice is retained in
  `assets/licenses/CloudRedirect-MIT.txt`.
- Usage: the native save-redirection DLL is downloaded from the selected plugin
  repository and SHA256-checked during installation or update. FlSteamLua ships
  its own `cloud760_tool.exe`; the original CloudRedirect frontend is not included.
- The helper, request parser, JSON implementation and cleanup regression were
  adapted from the local CloudRedirect extension based on upstream commit
  `d00e36704873ac580c18b326eadd5a3a35bacfc1`. Their MIT notice is retained in
  `native/cloud760_tool/LICENSE` and installed at
  `data/licenses/cloud760_tool/LICENSE`.
- Configuration, OAuth, deployment and backup management are implemented in
  Dart. The native DLL and adapted helper sources retain their MIT license.

## Inno Setup Chinese translation

- Source: https://github.com/jrsoftware/issrc
- File: `packaging/windows/ChineseSimplified.isl`
- Maintainer credited by the upstream file: Zhenghan Yang (Kira).
- Usage: Simplified Chinese installer messages compiled into the Windows setup
  executable.

## Excluded Steamless unpackers

The Steamless unpackers encountered in the functional upstream use
CC BY-NC-ND 4.0. They are not treated as MIT-licensed code and are not ported
or included in this GPL project. No Steamless binary is bundled.

## Flutter dependencies and external data

The Flutter framework, `animations` and other resolved packages retain their
individual licenses. Their notices are available through Flutter's generated
license registry and the application's open-source license page. New assets
must retain their own attribution; the project license does not relicense
external game covers, Steam artwork, or independently distributed native tools.

For GPL-covered modifications, redistribution must include the applicable
notices and provide the corresponding source as required by the license.
