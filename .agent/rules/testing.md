# Testing and Completion

## Commands and scope

- Run `dart analyze --fatal-infos` after code changes. Do not weaken it to `--no-fatal-infos`, suppress new diagnostics globally, or exclude first-party application/extension code to make it pass.
- Run `dart format --output=none --set-exit-if-changed` on the changed first-party Dart files. Format only the affected scope; avoid unrelated vendor formatting.
- Flutter code uses `flutter test`. Select the changed file's mirrored tests, feature tests, direct consumers, and relevant shared-component tests. A shared package change reaches its application consumers; choose those intentionally.
- Resolve dependencies with `flutter pub get` in the affected package/application when dependency manifests or the lock file changed. Dependency resolution is not a replacement for analysis or tests.
- Package code is analyzed and tested in its own package context as well as through affected application consumers. Do not assume root analysis traverses path dependency implementations.
- Existing toolchains and repository scripts determine build commands. Read their README/configuration rather than inventing a tool or disabling native hooks.

| Changed area | Affected checks |
| --- | --- |
| `lib/`, application `test/` | Fatal-info analysis, changed-file formatting, targeted application Flutter tests. |
| `packages/prism_ui` | Package analysis/tests reached by the patch, source/provenance comparison, and targeted application consumers/visual scenarios. |
| `packages/flapp_ui` | Package analysis and targeted Flutter tests, plus application consumers of the changed extension. |
| `lib/l10n/*.arb`, `l10n.yaml` | `flutter gen-l10n`, localization tests, analysis, and the affected visible messages. |
| `native/lan_transfer_engine` | Tests of the affected Go packages and Dart protocol/client consumers when the interface changes. |
| `native/steam_bridge`, `native/cloud760_tool`, `native/store_native_host` | The affected native build and existing bridge/protocol/worker checks; Dart consumers when their contract changes. |
| `windows/` or desktop integration | The relevant Windows build and targeted lifecycle/interaction checks. |
| `scripts/` or packaging configuration | Existing affected script tests and the corresponding build/package result. |
| CI workflow | Local checks for the invoked scripts; only the actual CI run establishes workflow success. |
| Documentation only | Review links, paths, commands, and consistency; no unrelated application test/build requirement. |

Keep checks proportional. Do not repeatedly run full suites or screenshot scenarios after unchanged code. Broaden a run only for shared impact, an unresolved failure, an explicit release requirement, or a concrete uncovered risk. Reuse a valid earlier result until a relevant edit invalidates it.

## Test behavior

- Test observable behavior through the interface callers use, including the relevant async failure and disposal path. Avoid tests that merely repeat implementation text or lock a private decomposition.
- Reuse existing typed fakes and fixtures. Host tests do not start a real Steam session, game, worker with user data, or change system settings.
- Dispose owned containers/controllers/streams, cancel timers, restore global overrides, and remove task files in teardown/finally. A resource passed into a widget remains the caller's unless its interface says otherwise.
- Await the actual operation or state transition. Use bounded explicit pumps for animation and timer boundaries, not arbitrary sleeps or `pumpAndSettle` on an endless animation.
- Pass platform decisions through an existing test interface when a host-independent case needs another platform's layout. A debug platform override does not replace real Windows registry, process, FFI, or OS-focus behavior.
- For cross-language protocol changes, verify both producer and consumer and update the corresponding protocol fixtures together.

## Rendered acceptance

- Before editing executable application/package UI code, follow [hot reload](flutter-hot-reload.md). Reload evidence is development feedback, not Release acceptance.
- For layout, style, animation, or interaction changes, use [visual validation](flutter-visual-validation.md) and [the Windows runner](../../docs/VISUAL_VALIDATION.md). Build Windows Release and inspect the actual page when feasible.
- Run only affected scenarios through `python scripts/validate-windows-ui.py --scenario <name>`. Default to the isolated offscreen process without mouse/keyboard injection or focus changes.
- Open generated screenshots. Inspect intermediate frames for motion, before/after positions for asynchronous layout, and pixels where clipping or edge color matters. Callback-driven scenarios do not establish real hover, drag, or OS focus behavior.
- Windows builds remain serial, including debug, package probes, scenarios, and production restoration. Confirm the runner restored the production `lib/main.dart` Release before completion. Captures, fixtures, logs, and receipts stay under `.temp/visual-validation/`.
- Use one isolated live Steam/game smoke only when necessary. Another live run needs a new concrete reason.
- Report command results and any skipped/failed check with its reason. Do not equate compilation, source inspection, or tests with rendered FlClash parity or unperformed real-machine acceptance.
